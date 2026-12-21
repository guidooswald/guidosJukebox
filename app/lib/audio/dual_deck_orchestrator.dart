import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/models/lyrics_data.dart';
import '../core/models/playback_state.dart';
import '../core/models/queue_entry.dart';
import '../core/models/track.dart';
import '../data/audio_file_validator.dart';
import '../data/jukebox_database.dart';
import '../domain/artwork_resolver.dart';
import '../domain/duplicate_finder.dart';
import '../domain/lyrics_resolver.dart';
import '../domain/queue_governance_engine.dart';
import 'blendover_curve.dart';
import 'soloud_audio_engine.dart';
import 'track_analyzer.dart';

/// Coordinates Deck A <-> Deck B playback, dynamic equal-power blendovers, queue governance, and lyrics sync.
class DualDeckOrchestrator extends ChangeNotifier {
  DualDeckOrchestrator({
    required this.database,
    required this.audioEngine,
    required this.queueEngine,
    required this.lyricsResolver,
    required this.artworkResolver,
    required this.trackAnalyzer,
  });

  final JukeboxDatabase database;
  final SoLoudAudioEngine audioEngine;
  final QueueGovernanceEngine queueEngine;
  final LyricsResolver lyricsResolver;
  final ArtworkResolver artworkResolver;
  final TrackAnalyzer trackAnalyzer;

  PlaybackSnapshot _snapshot = const PlaybackSnapshot();
  PlaybackSnapshot get snapshot => _snapshot;

  /// High-frequency notifiers decoupled from full shell rebuilds.
  final ValueNotifier<int> positionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<double> blendProgressNotifier = ValueNotifier<double>(0.0);
  final ValueNotifier<int> lyricsOffsetNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> libraryVersionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<String?> noticeNotifier = ValueNotifier<String?>(null);

  Timer? _tickTimer;
  bool _preloadingNext = false;
  DeckSlot? _preloadedSlot;
  Track? _preloadedTrack;
  int _preloadedDurationMs = 0;

  bool _transitionActive = false;
  DateTime? _transitionStartedAt;
  int _activeBlendDurationMs = 8000;
  int _outgoingEndedAtPosMs = 0;
  double _peakAdaptiveInGain = 0.0;
  double? _outgoingRefEnergy;
  DeckSlot _outgoingSlot = DeckSlot.deckA;
  DeckSlot _incomingSlot = DeckSlot.deckB;
  String? _currentRequestedByGuestId;
  String? _incomingRequestedBy;
  String? _incomingRequestedByGuestId;
  LyricsData? _incomingLyrics;
  Track? _autoDjPreviewTrack;
  int _analysisGen = 0;

  String? _hostPinCode;
  final StreamController<String> _events = StreamController<String>.broadcast();
  Stream<String> get serverEvents => _events.stream;

  Future<void> initialize() async {
    await audioEngine.init();
    _loadSettingsFromDb();
    audioEngine.setMasterVolume(_snapshot.volume);
    await audioEngine.setLoudnessEnhancerEnabled(
      _snapshot.loudnessEnhancerEnabled,
    );
    _tickTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => _onTick());
  }

  void _loadSettingsFromDb() {
    final vol = double.tryParse(database.getSetting('volume') ?? '');
    final blendSec = double.tryParse(database.getSetting('blend_sec') ?? '');
    final beatDet = database.getSetting('beat_detection');
    final eqSweep = database.getSetting('eq_sweep');
    final loudnessEnhancer = database.getSetting('loudness_enhancer');
    final autoDj = database.getSetting('auto_dj');
    final rawAutoDjGenre = database.getSetting('auto_dj_genre')?.trim();
    final autoDjGenre =
        (rawAutoDjGenre != null && rawAutoDjGenre.isNotEmpty)
            ? rawAutoDjGenre
            : null;
    final parsedCooldown =
        int.tryParse(database.getSetting('replay_cooldown_min') ?? '');
    final cooldownMinutes = (parsedCooldown ?? 120).clamp(0, 720);
    queueEngine.setCooldownDuration(Duration(minutes: cooldownMinutes));
    final recentCutoffMs = DateTime.now().millisecondsSinceEpoch -
        const Duration(hours: 12).inMilliseconds;
    queueEngine.seedRecentPlays(
      database.getRecentPlayTimestamps(sinceMs: recentCutoffMs),
    );
    final autoFilterDups = database.getSetting('auto_filter_duplicates');
    final onlineLyrics = database.getSetting('online_lyrics');
    final alwaysOnlineArt = database.getSetting('always_online_artwork');
    final strictCoverArt = database.getSetting('strict_cover_art');
    final showQrStage = database.getSetting('show_qr_stage');
    final guestUploads = database.getSetting('guest_uploads');
    final visSchemeId = database.getSetting('visualizer_color_scheme');
    final visScheme = VisualizerColorScheme.values.firstWhere(
      (s) => s.name == visSchemeId,
      orElse: () => VisualizerColorScheme.themeMatch,
    );
    final waveSchemeId = database.getSetting('waveform_color_scheme');
    final waveScheme = WaveformColorScheme.values.firstWhere(
      (s) => s.name == waveSchemeId,
      orElse: () => WaveformColorScheme.studioBand,
    );
    final pin = database.getSetting('host_pin');
    _hostPinCode = (pin != null && pin.isNotEmpty) ? pin : null;

    _snapshot = _snapshot.copyWith(
      volume: vol ?? 0.85,
      blendDurationSec: blendSec ?? 8.0,
      beatDetectionEnabled: beatDet != 'false',
      eqSweepEnabled: eqSweep != 'false',
      loudnessEnhancerEnabled: loudnessEnhancer == 'true',
      autoDjEnabled: autoDj != 'false',
      autoDjPreferredGenre: autoDjGenre,
      clearAutoDjPreferredGenre: autoDjGenre == null,
      autoFilterDuplicates: autoFilterDups == 'true',
      replayCooldownMinutes: cooldownMinutes,
      onlineLyricsEnabled: onlineLyrics != 'false',
      alwaysFetchOnlineArtwork: alwaysOnlineArt == 'true',
      strictCoverArtMatching: strictCoverArt != 'false',
      showQrInStageView: showQrStage != 'false',
      guestUploadsEnabled: guestUploads != 'false',
      activeColorScheme: visScheme,
      waveformColorScheme: waveScheme,
      hostPinEnabled: _hostPinCode != null,
      hostPinUnlocked: _hostPinCode == null,
    );
  }

  void _evictUnplayableTrack(Track track) {
    database.deleteTrack(track.id);
    final matchingIds = queueEngine.entries
        .where((e) => e.track.id == track.id)
        .map((e) => e.id)
        .toList();
    for (final entryId in matchingIds) {
      queueEngine.removeEntry(entryId);
    }
    if (_preloadedTrack?.id == track.id) {
      _clearPreload();
    }
    if (_autoDjPreviewTrack?.id == track.id) {
      _autoDjPreviewTrack = null;
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _syncNextTrackPreview(notify: false);
    libraryVersionNotifier.value++;
    noticeNotifier.value = 'Removed unplayable track "${track.title}"';
    notifyListeners();
    _events.add('queue_updated');
  }

  /// Renames a guest across all queued songs and active/incoming decks.
  int renameGuest({required String guestId, required String newName}) {
    final cleaned = newName.trim();
    if (cleaned.isEmpty || guestId.trim().isEmpty) return 0;
    final capped = cleaned.length > 24 ? cleaned.substring(0, 24) : cleaned;

    final updatedCount = queueEngine.renameGuest(
      guestId: guestId,
      newName: capped,
    );
    var changed = updatedCount > 0;

    if (_currentRequestedByGuestId == guestId &&
        _snapshot.currentRequestedBy != capped) {
      _snapshot = _snapshot.copyWith(currentRequestedBy: capped);
      changed = true;
    }
    if (_incomingRequestedByGuestId == guestId &&
        _incomingRequestedBy != capped) {
      _incomingRequestedBy = capped;
      changed = true;
    }
    if (changed) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      notifyListeners();
      _events.add('queue_updated');
    }
    return updatedCount;
  }

  /// Plays a specific track immediately (using smooth blendover if something is already playing).
  Future<void> playTrackNow(
    Track track, {
    String requestedBy = 'Kiosk',
    String? requestedByGuestId,
  }) async {
    if (!AudioFileValidator.isPlayableAudioFile(File(track.filePath))) {
      _evictUnplayableTrack(track);
      return;
    }
    track = database.getTrackById(track.id) ?? track;

    if (_snapshot.currentTrack != null &&
        (_snapshot.isPlaying || _transitionActive)) {
      await _blendIntoTrack(
        track,
        requestedBy: requestedBy,
        requestedByGuestId: requestedByGuestId,
        isManualSkip: true,
      );
      return;
    }

    const slot = DeckSlot.deckA;
    final int loadedMs;
    try {
      loadedMs = await audioEngine.loadDeck(slot, track.filePath);
    } catch (_) {
      _evictUnplayableTrack(track);
      return;
    }
    final effectiveDuration =
        loadedMs > 0 ? loadedMs : math.max(0, track.durationMs);
    final preGain = BlendoverCurve.linearPreGainFromDb(track.replayGainDb);

    await audioEngine.playDeck(
      slot,
      volume: preGain,
      startAtMs: track.fadeInCueMs,
    );

    queueEngine.markTrackPlayed(track.id);
    database.recordPlayHistory(trackId: track.id, guestName: requestedBy);
    _currentRequestedByGuestId = requestedByGuestId;
    if (_autoDjPreviewTrack?.id == track.id) {
      _autoDjPreviewTrack = null;
    }

    _snapshot = _snapshot.copyWith(
      activeDeck: slot,
      currentTrack: track,
      currentRequestedBy: requestedBy,
      positionMs: track.fadeInCueMs,
      durationMs: effectiveDuration,
      isPlaying: true,
      isBlending: false,
      blendProgress: 0.0,
      clearPreviousTrack: true,
      clearNextTrack: true,
      clearCurrentLyrics: true,
      clearIncomingLyrics: true,
      clearCurrentAnalysis: true,
      clearNextAnalysis: true,
      clearBlendoverPlan: true,
      queue: queueEngine.entries,
    );
    _clearPreload();
    _loadLyricsOffsetForTrack(track.id);
    positionNotifier.value = track.fadeInCueMs;
    blendProgressNotifier.value = 0.0;
    _syncNextTrackPreview(notify: false);
    _recomputeBlendoverPlan();
    notifyListeners();
    _events.add('track_changed');

    unawaited(
      _resolveAndAttachCurrentLyrics(
        track,
        actualDurationMs: effectiveDuration,
      ),
    );
    _prefetchUpcomingArtwork();
    unawaited(_ensureAnalysisForCurrentAndNext());
  }

  void _loadLyricsOffsetForTrack(String trackId) {
    final saved = int.tryParse(database.getSetting('lyrics_offset_$trackId') ?? '');
    lyricsOffsetNotifier.value = saved ?? 0;
  }

  void nudgeLyricsOffset(int deltaMs) {
    final track = _snapshot.currentTrack;
    if (track == null) return;
    final next = (lyricsOffsetNotifier.value + deltaMs).clamp(-15000, 15000);
    lyricsOffsetNotifier.value = next;
    database.setSetting('lyrics_offset_${track.id}', next.toString());
    _events.add('lyrics_sync');
  }

  void resetLyricsOffset() {
    final track = _snapshot.currentTrack;
    if (track == null) return;
    lyricsOffsetNotifier.value = 0;
    database.setSetting('lyrics_offset_${track.id}', '0');
    _events.add('lyrics_sync');
  }

  /// Persists manually selected lyrics, resets sync offset, and updates active playback immediately.
  void applyManualLyrics(String trackId, LyricsData lyrics) {
    database.saveCachedLyrics(lyrics);
    database.setSetting('lyrics_offset_$trackId', '0');
    if (_snapshot.currentTrack?.id == trackId) {
      lyricsOffsetNotifier.value = 0;
      _snapshot = _snapshot.copyWith(currentLyrics: lyrics);
      notifyListeners();
      _events.add('lyrics_sync');
    }
  }

  Future<void> _resolveAndAttachCurrentLyrics(
    Track track, {
    int? actualDurationMs,
  }) async {
    final lyrics = await lyricsResolver.resolve(
      track,
      allowOnlineLookup: _snapshot.onlineLyricsEnabled,
      actualDurationMs: actualDurationMs,
    );
    if (_snapshot.currentTrack?.id == track.id) {
      _snapshot = _snapshot.copyWith(currentLyrics: lyrics);
      notifyListeners();
      _events.add('lyrics_sync');
    }
  }

  void _prefetchUpcomingArtwork() {
    final seen = <String>{};
    final targets = <Track>[];
    void addTarget(Track? t) {
      if (t == null || !seen.add(t.id)) return;
      targets.add(t);
    }

    addTarget(_snapshot.currentTrack);
    final upcoming = queueEngine.entries.take(4).toList();
    for (final entry in upcoming) {
      addTarget(entry.track);
    }
    if (upcoming.length < 4 && _autoDjPreviewTrack != null) {
      addTarget(_autoDjPreviewTrack);
    }

    for (final target in targets) {
      unawaited(_resolveAndAttachArtwork(target));
    }
  }

  Future<void> _resolveAndAttachArtwork(Track track) async {
    final path = await artworkResolver.resolveArtwork(
      track,
      allowOnlineLookup:
          _snapshot.onlineLyricsEnabled || _snapshot.alwaysFetchOnlineArtwork,
      forceOnline: _snapshot.alwaysFetchOnlineArtwork,
      strictMatch: _snapshot.strictCoverArtMatching,
    );
    if (path == track.artworkPath) return;
    applyTrackArtwork(track.id, path, fallbackTrack: track);
  }

  /// Propagates an updated or manually selected artwork path across active decks, queue, and Stage View.
  void applyTrackArtwork(
    String trackId,
    String? path, {
    Track? fallbackTrack,
  }) {
    final source = database.getTrackById(trackId) ??
        fallbackTrack ??
        (_snapshot.currentTrack?.id == trackId ? _snapshot.currentTrack : null) ??
        (_snapshot.nextTrack?.id == trackId ? _snapshot.nextTrack : null);
    final updated = source?.copyWith(
      artworkPath: path,
      clearArtworkPath: path == null,
    );
    var changed = false;
    if (updated != null &&
        _snapshot.currentTrack?.id == trackId &&
        _snapshot.currentTrack?.artworkPath != path) {
      _snapshot = _snapshot.copyWith(currentTrack: updated);
      changed = true;
    }
    if (updated != null &&
        _snapshot.nextTrack?.id == trackId &&
        _snapshot.nextTrack?.artworkPath != path) {
      _snapshot = _snapshot.copyWith(nextTrack: updated);
      changed = true;
    }
    if (updated != null &&
        _preloadedTrack?.id == trackId &&
        _preloadedTrack?.artworkPath != path) {
      _preloadedTrack = updated;
      changed = true;
    }
    if (updated != null &&
        _autoDjPreviewTrack?.id == trackId &&
        _autoDjPreviewTrack?.artworkPath != path) {
      _autoDjPreviewTrack = updated;
      changed = true;
    }
    final queueUpdated = queueEngine.updateTrackArtwork(trackId, path);
    if (queueUpdated > 0) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      changed = true;
    }
    if (changed || fallbackTrack == null) {
      libraryVersionNotifier.value++;
      notifyListeners();
      _events.add('track_changed');
    }
  }

  /// Enqueues a track through Fair Round-Robin governance.
  Future<EnqueueResult> enqueueTrack({
    required Track track,
    required String guestId,
    required String guestName,
    bool bypassCooldown = false,
  }) async {
    if (_snapshot.currentTrack?.id == track.id) {
      return EnqueueResult.rejected(
        '"${track.title}" is already playing right now.',
      );
    }
    track = database.getTrackById(track.id) ?? track;

    if (!bypassCooldown) {
      final cooldownMsg = queueEngine.cooldownRejectionMessage(track);
      if (cooldownMsg != null) {
        return EnqueueResult.rejected(cooldownMsg);
      }
    }

    // If completely idle, start playing right away for instant jukebox gratification.
    if (_snapshot.currentTrack == null && queueEngine.entries.isEmpty) {
      await playTrackNow(
        track,
        requestedBy: guestName,
        requestedByGuestId: guestId,
      );
      return EnqueueResult.accepted(
        QueueEntry(
          id: 'now_${track.id}',
          track: track,
          guestId: guestId,
          guestName: guestName,
          roundIndex: queueEngine.currentRound,
          voteScore: 0,
          voterIds: const {},
          isAutoDj: false,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }

    final result = queueEngine.enqueue(
      track: track,
      guestId: guestId,
      guestName: guestName,
      bypassCooldown: bypassCooldown,
    );
    if (result.accepted) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _syncNextTrackPreview(notify: false);
      notifyListeners();
      _events.add('queue_updated');
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
    return result;
  }

  bool toggleVote({required String entryId, required String guestId}) {
    final ok = queueEngine.toggleVote(entryId: entryId, guestId: guestId);
    if (ok) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _syncNextTrackPreview(notify: false);
      notifyListeners();
      _events.add('queue_updated');
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
    return ok;
  }

  bool removeQueueEntry(String entryId) {
    final ok = queueEngine.removeEntry(entryId);
    if (ok) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _syncNextTrackPreview(notify: false);
      notifyListeners();
      _events.add('queue_updated');
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
    return ok;
  }

  void togglePlayPause() {
    if (_snapshot.currentTrack == null) {
      unawaited(blendNext(manualSkip: true));
      return;
    }
    final nextPlaying = !_snapshot.isPlaying;
    audioEngine.setPaused(_snapshot.activeDeck, !nextPlaying);
    if (_transitionActive) {
      audioEngine.setPaused(_incomingSlot, !nextPlaying);
    }
    _snapshot = _snapshot.copyWith(isPlaying: nextPlaying);
    notifyListeners();
    _events.add('state_sync');
  }

  Future<void> seekTo(int positionMs) async {
    if (_snapshot.currentTrack == null) return;
    if (_transitionActive) {
      await _finishTransition();
    }
    await audioEngine.seekDeck(_snapshot.activeDeck, positionMs);
    _snapshot = _snapshot.copyWith(positionMs: positionMs);
    positionNotifier.value = positionMs;
  }

  void setVolume(double volume) {
    final v = volume.clamp(0.0, 1.0);
    audioEngine.setMasterVolume(v);
    database.setSetting('volume', v.toStringAsFixed(2));
    _snapshot = _snapshot.copyWith(volume: v);
    notifyListeners();
  }

  void setBlendDuration(double seconds) {
    final s = seconds.clamp(2.0, 16.0);
    database.setSetting('blend_sec', s.toStringAsFixed(1));
    _snapshot = _snapshot.copyWith(blendDurationSec: s);
    _recomputeBlendoverPlan();
    notifyListeners();
  }

  /// Refreshes library views, queue preview, and listeners after external DB changes.
  void notifyLibraryMutated() {
    _syncNextTrackPreview(notify: false);
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('queue_updated');
  }

  /// Removes deleted tracks from queue, preload cache, and Auto-DJ preview after folder removal.
  void onTracksRemoved(Iterable<String> removedTrackIds) {
    final removed = removedTrackIds.toSet();
    if (removed.isEmpty) {
      notifyLibraryMutated();
      return;
    }
    final matchingEntries = queueEngine.entries
        .where((e) => removed.contains(e.track.id))
        .map((e) => e.id)
        .toList();
    for (final entryId in matchingEntries) {
      queueEngine.removeEntry(entryId);
    }
    if (_preloadedTrack != null && removed.contains(_preloadedTrack!.id)) {
      _clearPreload();
    }
    if (_autoDjPreviewTrack != null &&
        removed.contains(_autoDjPreviewTrack!.id)) {
      _autoDjPreviewTrack = null;
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _syncNextTrackPreview(notify: false);
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('queue_updated');
  }

  /// Stops active playback, clears both decks & queue, and resets UI state for a full DB purge.
  Future<void> stopAndClearPlaybackForPurge() async {
    _transitionActive = false;
    _transitionStartedAt = null;
    await audioEngine.stopAndClearDeck(DeckSlot.deckA);
    await audioEngine.stopAndClearDeck(DeckSlot.deckB);
    queueEngine.clear();
    _autoDjPreviewTrack = null;
    _currentRequestedByGuestId = null;
    _incomingRequestedBy = null;
    _incomingRequestedByGuestId = null;
    _clearPreload();
    _snapshot = _snapshot.copyWith(
      clearCurrentTrack: true,
      clearPreviousTrack: true,
      clearNextTrack: true,
      clearCurrentLyrics: true,
      clearIncomingLyrics: true,
      clearCurrentAnalysis: true,
      clearNextAnalysis: true,
      clearBlendoverPlan: true,
      isPlaying: false,
      isBlending: false,
      blendProgress: 0.0,
      positionMs: 0,
      durationMs: 0,
      queue: const [],
    );
    positionNotifier.value = 0;
    blendProgressNotifier.value = 0.0;
    lyricsOffsetNotifier.value = 0;
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('state_sync');
  }

  void setBeatDetectionEnabled(bool enabled) {
    database.setSetting('beat_detection', enabled.toString());
    _snapshot = _snapshot.copyWith(beatDetectionEnabled: enabled);
    _recomputeBlendoverPlan();
    notifyListeners();
  }

  void setEqSweepEnabled(bool enabled) {
    database.setSetting('eq_sweep', enabled.toString());
    _snapshot = _snapshot.copyWith(eqSweepEnabled: enabled);
    notifyListeners();
  }

  Future<void> setLoudnessEnhancerEnabled(bool enabled) async {
    database.setSetting('loudness_enhancer', enabled.toString());
    _snapshot = _snapshot.copyWith(loudnessEnhancerEnabled: enabled);
    notifyListeners();
    await audioEngine.setLoudnessEnhancerEnabled(enabled);
  }

  void setAutoDjEnabled(bool enabled) {
    database.setSetting('auto_dj', enabled.toString());
    _snapshot = _snapshot.copyWith(autoDjEnabled: enabled);
    if (!enabled) {
      _autoDjPreviewTrack = null;
    }
    _syncNextTrackPreview(notify: false);
    notifyListeners();
    if (enabled) {
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
  }

  void setAutoDjPreferredGenre(String? genre) {
    final cleaned = genre?.trim();
    final normalized = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    database.setSetting('auto_dj_genre', normalized ?? '');
    _snapshot = _snapshot.copyWith(
      autoDjPreferredGenre: normalized,
      clearAutoDjPreferredGenre: normalized == null,
    );
    _autoDjPreviewTrack = null;
    if (queueEngine.entries.isEmpty && _preloadedTrack != null) {
      _clearPreload();
    }
    _syncNextTrackPreview(notify: false);
    notifyListeners();
    _events.add('state_sync');
    _prefetchUpcomingArtwork();
    unawaited(_ensureAnalysisForCurrentAndNext());
  }

  List<Track> _getAutoDjLibraryPool() {
    final pref = _snapshot.autoDjPreferredGenre;
    if (pref != null && pref.trim().isNotEmpty) {
      final genreTracks = database.getAllTracks(
        genre: pref,
        limit: 10000,
        excludeHiddenDuplicates: _snapshot.autoFilterDuplicates,
      );
      if (genreTracks.isNotEmpty) {
        return genreTracks;
      }
    }
    return database.getAllTracks(
      limit: 10000,
      excludeHiddenDuplicates: _snapshot.autoFilterDuplicates,
    );
  }

  /// Scans the library for duplicate recordings in a low-priority background isolate.
  Future<DuplicateScanResult> scanForDuplicates({
    void Function(DuplicateScanProgress progress)? onProgress,
  }) async {
    final result = await DuplicateFinder.scanAndPersist(
      database,
      onProgress: onProgress,
    );
    notifyLibraryMutated();
    return result;
  }

  /// Toggles automatic duplicate hiding (keeping the better quality / larger file).
  Future<void> setAutoFilterDuplicates(bool enabled) async {
    database.setSetting('auto_filter_duplicates', enabled.toString());
    _snapshot = _snapshot.copyWith(autoFilterDuplicates: enabled);
    notifyLibraryMutated();
    if (enabled &&
        database.getDuplicateSummary().groupCount == 0 &&
        database.countTracks() > 1) {
      unawaited(scanForDuplicates());
    }
  }

  /// Swaps the preferred primary version within a duplicate group and updates any queued copy.
  bool swapPreferredDuplicate({
    required String fromTrackId,
    required String toTrackId,
  }) {
    final ok = database.swapPreferredDuplicate(targetTrackId: toTrackId);
    if (!ok) return false;
    final newTrack = database.getTrackById(toTrackId);
    if (newTrack != null) {
      queueEngine.replaceTrackInQueue(fromTrackId, newTrack);
      if (_autoDjPreviewTrack?.id == fromTrackId) {
        _autoDjPreviewTrack = newTrack;
      }
      if (_preloadedTrack?.id == fromTrackId) {
        _preloadedTrack = null;
        _preloadedSlot = null;
        _preloadedDurationMs = 0;
      }
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _syncNextTrackPreview(notify: false);
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('queue_updated');
    return true;
  }

  void setReplayCooldownMinutes(int minutes) {
    final clamped = minutes.clamp(0, 720);
    database.setSetting('replay_cooldown_min', clamped.toString());
    queueEngine.setCooldownDuration(Duration(minutes: clamped));
    _snapshot = _snapshot.copyWith(replayCooldownMinutes: clamped);
    notifyListeners();
  }

  void clearPlayHistoryCooldowns() {
    queueEngine.clearRecentPlays();
  }

  void setOnlineLyricsEnabled(bool enabled) {
    database.setSetting('online_lyrics', enabled.toString());
    _snapshot = _snapshot.copyWith(onlineLyricsEnabled: enabled);
    notifyListeners();
  }

  void setAlwaysFetchOnlineArtwork(bool enabled) {
    database.setSetting('always_online_artwork', enabled.toString());
    _snapshot = _snapshot.copyWith(alwaysFetchOnlineArtwork: enabled);
    notifyListeners();
    if (enabled) {
      _prefetchUpcomingArtwork();
    }
  }

  void setStrictCoverArtMatching(bool enabled) {
    database.setSetting('strict_cover_art', enabled.toString());
    _snapshot = _snapshot.copyWith(strictCoverArtMatching: enabled);
    notifyListeners();
    _prefetchUpcomingArtwork();
  }

  void setShowQrInStageView(bool enabled) {
    database.setSetting('show_qr_stage', enabled.toString());
    _snapshot = _snapshot.copyWith(showQrInStageView: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void setGuestUploadsEnabled(bool enabled) {
    database.setSetting('guest_uploads', enabled.toString());
    _snapshot = _snapshot.copyWith(guestUploadsEnabled: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void setVisualizerPreset(VisualizerPreset preset) {
    _snapshot = _snapshot.copyWith(activePreset: preset);
    notifyListeners();
  }

  void cycleVisualizerColorScheme() {
    const values = VisualizerColorScheme.values;
    final nextIdx = (values.indexOf(_snapshot.activeColorScheme) + 1) % values.length;
    final next = values[nextIdx];
    database.setSetting('visualizer_color_scheme', next.name);
    _snapshot = _snapshot.copyWith(activeColorScheme: next);
    notifyListeners();
  }

  void cycleWaveformColorScheme() {
    const values = WaveformColorScheme.values;
    final nextIdx =
        (values.indexOf(_snapshot.waveformColorScheme) + 1) % values.length;
    final next = values[nextIdx];
    database.setSetting('waveform_color_scheme', next.name);
    _snapshot = _snapshot.copyWith(waveformColorScheme: next);
    notifyListeners();
  }

  void setStageMode(bool enabled) {
    _snapshot = _snapshot.copyWith(isStageMode: enabled);
    notifyListeners();
  }

  void configureHostPin(String? newPin) {
    final cleaned = newPin?.trim() ?? '';
    if (cleaned.isEmpty) {
      _hostPinCode = null;
      database.setSetting('host_pin', '');
      _snapshot = _snapshot.copyWith(
        hostPinEnabled: false,
        hostPinUnlocked: true,
      );
    } else {
      _hostPinCode = cleaned;
      database.setSetting('host_pin', cleaned);
      _snapshot = _snapshot.copyWith(
        hostPinEnabled: true,
        hostPinUnlocked: false,
      );
    }
    notifyListeners();
  }

  bool unlockHostPin(String candidate) {
    if (_hostPinCode == null || candidate == _hostPinCode) {
      _snapshot = _snapshot.copyWith(hostPinUnlocked: true);
      notifyListeners();
      return true;
    }
    return false;
  }

  void lockHostPin() {
    if (_hostPinCode == null) return;
    _snapshot = _snapshot.copyWith(hostPinUnlocked: false);
    notifyListeners();
  }

  /// Manually skips or blends to the next queued (or Auto-DJ) track.
  Future<void> blendNext({bool manualSkip = true}) async {
    if (_transitionActive) return;

    var skippedCurrent = false;
    for (var attempt = 0; attempt < 5; attempt++) {
      QueueEntry? nextEntry;
      if (queueEngine.entries.isEmpty &&
          _snapshot.autoDjEnabled &&
          _autoDjPreviewTrack != null &&
          _autoDjPreviewTrack!.id != _snapshot.currentTrack?.id) {
        final preview = _autoDjPreviewTrack!;
        _autoDjPreviewTrack = null;
        queueEngine.markTrackPlayed(preview.id);
        nextEntry = QueueEntry(
          id: 'autodj_preview_${preview.id}',
          track: preview,
          guestId: 'auto_dj',
          guestName: 'Auto-DJ',
          roundIndex: queueEngine.currentRound,
          voteScore: 0,
          voterIds: const <String>{},
          isAutoDj: true,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        nextEntry = queueEngine.popNext(
          library: _getAutoDjLibraryPool(),
          autoDjEnabled: _snapshot.autoDjEnabled,
          excludeTrackId: _snapshot.currentTrack?.id,
          preferredGenre: _snapshot.autoDjPreferredGenre,
        );
      }

      if (nextEntry == null) {
        if (manualSkip && _snapshot.currentTrack != null) {
          await audioEngine.stopAndClearDeck(_snapshot.activeDeck);
          _currentRequestedByGuestId = null;
          _autoDjPreviewTrack = null;
          _snapshot = _snapshot.copyWith(
            clearCurrentTrack: true,
            clearCurrentLyrics: true,
            clearNextTrack: true,
            clearCurrentAnalysis: true,
            clearNextAnalysis: true,
            clearBlendoverPlan: true,
            isPlaying: false,
            positionMs: 0,
            durationMs: 0,
            queue: queueEngine.entries,
          );
          positionNotifier.value = 0;
          blendProgressNotifier.value = 0.0;
          notifyListeners();
          _events.add('state_sync');
        }
        return;
      }

      if (!AudioFileValidator.isPlayableAudioFile(
        File(nextEntry.track.filePath),
      )) {
        _evictUnplayableTrack(nextEntry.track);
        continue;
      }

      if (manualSkip && !skippedCurrent && _snapshot.currentTrack != null) {
        skippedCurrent = true;
        database.recordPlayHistory(
          trackId: _snapshot.currentTrack!.id,
          guestName: _snapshot.currentRequestedBy ?? 'Kiosk',
          wasSkipped: true,
        );
      }

      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _events.add('queue_updated');

      final requestedBy = nextEntry.isAutoDj ? 'Auto-DJ' : nextEntry.guestName;
      final requestedByGuestId = nextEntry.isAutoDj ? null : nextEntry.guestId;
      if (_snapshot.currentTrack == null) {
        await playTrackNow(
          nextEntry.track,
          requestedBy: requestedBy,
          requestedByGuestId: requestedByGuestId,
        );
        if (_snapshot.currentTrack != null) return;
      } else {
        final started = await _blendIntoTrack(
          nextEntry.track,
          requestedBy: requestedBy,
          requestedByGuestId: requestedByGuestId,
          isManualSkip: manualSkip,
        );
        if (started) return;
      }
    }
  }

  Future<bool> _blendIntoTrack(
    Track incoming, {
    required String requestedBy,
    String? requestedByGuestId,
    bool isManualSkip = false,
  }) async {
    if (!AudioFileValidator.isPlayableAudioFile(File(incoming.filePath))) {
      _evictUnplayableTrack(incoming);
      return false;
    }
    incoming = database.getTrackById(incoming.id) ?? incoming;

    if (_transitionActive) {
      await _finishTransition();
    }

    final outgoingSlot = _snapshot.activeDeck;
    final incomingSlot =
        outgoingSlot == DeckSlot.deckA ? DeckSlot.deckB : DeckSlot.deckA;

    int loadedDurationMs;
    if (_preloadedSlot == incomingSlot && _preloadedTrack?.id == incoming.id) {
      loadedDurationMs = _preloadedDurationMs;
    } else {
      try {
        loadedDurationMs = await audioEngine.loadDeck(
          incomingSlot,
          incoming.filePath,
        );
      } catch (_) {
        _evictUnplayableTrack(incoming);
        return false;
      }
    }

    if (loadedDurationMs <= 0) {
      loadedDurationMs = math.max(0, incoming.durationMs);
    }

    final baseBlendMs = (_snapshot.blendDurationSec * 1000).round();
    final incomingAnalysis = _snapshot.nextAnalysis?.trackId == incoming.id
        ? _snapshot.nextAnalysis
        : null;
    final plan = BlendoverCurve.computeBeatAwarePlan(
      outgoingDurationMs: _snapshot.durationMs,
      baseBlendMs: baseBlendMs,
      beatDetectionEnabled: _snapshot.beatDetectionEnabled,
      fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
      outgoingAnalysis: _snapshot.currentAnalysis,
      incomingAnalysis: incomingAnalysis,
    );
    _activeBlendDurationMs = isManualSkip
        ? math.max(500, math.min(plan.blendDurationMs, baseBlendMs))
        : math.max(500, plan.blendDurationMs);
    final prevTrack = _snapshot.currentTrack;
    final prevAnalysis = _snapshot.currentAnalysis;
    final prevDur = _snapshot.durationMs;
    final outStartPosMs = audioEngine.getDeckPositionMs(outgoingSlot);
    final prevBlendMs = _activeBlendDurationMs;
    final prevEndPos = prevDur > 0
        ? math.min(prevDur, outStartPosMs + prevBlendMs)
        : outStartPosMs + prevBlendMs;
    final prevEndOffsetInCurrentMs = incoming.fadeInCueMs + prevBlendMs;
    final introCurve = BlendoverCurve.buildAdaptiveIncomingCurve(
      steps: 32,
      triggerMs: outStartPosMs,
      blendDurationMs: math.max(1, prevBlendMs),
      outgoingAnalysis: prevAnalysis,
    );

    _outgoingEndedAtPosMs = outStartPosMs;
    _peakAdaptiveInGain = 0.0;
    _outgoingRefEnergy = prevAnalysis != null
        ? BlendoverCurve.referenceEnergy(prevAnalysis)
        : null;

    _outgoingSlot = outgoingSlot;
    _incomingSlot = incomingSlot;
    _incomingRequestedBy = requestedBy;
    _incomingRequestedByGuestId = requestedByGuestId;
    _preloadedTrack = incoming;
    _preloadedDurationMs = loadedDurationMs;
    _preloadedSlot = incomingSlot;

    await audioEngine.playDeck(
      incomingSlot,
      volume: 0.0,
      startAtMs: incoming.fadeInCueMs,
    );

    _transitionActive = true;
    _transitionStartedAt = DateTime.now();

    queueEngine.markTrackPlayed(incoming.id);
    database.recordPlayHistory(trackId: incoming.id, guestName: requestedBy);
    _incomingLyrics = await lyricsResolver.resolve(
      incoming,
      allowOnlineLookup: _snapshot.onlineLyricsEnabled,
      actualDurationMs: loadedDurationMs,
    );

    // Switch Now Playing, lyrics, and timeline immediately to the new song at crossfade start.
    _currentRequestedByGuestId = requestedByGuestId;
    _incomingRequestedByGuestId = null;
    if (_autoDjPreviewTrack?.id == incoming.id) {
      _autoDjPreviewTrack = null;
    }

    _snapshot = _snapshot.copyWith(
      activeDeck: incomingSlot,
      currentTrack: incoming,
      currentRequestedBy: requestedBy,
      previousTrack: prevTrack,
      previousAnalysis: prevAnalysis,
      previousEndedAtPosMs: prevEndPos,
      previousEndOffsetInCurrentMs: prevEndOffsetInCurrentMs,
      previousBlendDurationMs: prevBlendMs,
      introAdaptiveCurve: introCurve,
      clearPreviousTrack: prevTrack == null,
      positionMs: incoming.fadeInCueMs,
      durationMs: loadedDurationMs,
      isPlaying: true,
      isBlending: true,
      blendProgress: 0.0,
      currentLyrics: _incomingLyrics,
      clearIncomingLyrics: true,
      currentAnalysis: incomingAnalysis,
      clearCurrentAnalysis: incomingAnalysis == null,
      clearNextAnalysis: true,
      blendoverPlan: plan,
      queue: queueEngine.entries,
    );
    _preloadedSlot = null;
    _preloadedTrack = null;
    _preloadedDurationMs = 0;
    _incomingLyrics = null;
    _preloadingNext = false;

    _loadLyricsOffsetForTrack(incoming.id);
    positionNotifier.value = incoming.fadeInCueMs;
    blendProgressNotifier.value = 0.0;
    _syncNextTrackPreview(notify: false);
    notifyListeners();
    _events.add('track_changed');
    _events.add('transition_started');
    _prefetchUpcomingArtwork();
    unawaited(_ensureAnalysisForCurrentAndNext());
    return true;
  }

  void _onTick() {
    if (!_snapshot.isPlaying || _snapshot.currentTrack == null) return;

    final posMs = audioEngine.getDeckPositionMs(_snapshot.activeDeck);
    final durMs = _snapshot.durationMs;

    if (_transitionActive && _transitionStartedAt != null) {
      final outPosMs = audioEngine.getDeckPositionMs(_outgoingSlot);
      if (outPosMs > _outgoingEndedAtPosMs) {
        _outgoingEndedAtPosMs = outPosMs;
      }
      final elapsedMs =
          DateTime.now().difference(_transitionStartedAt!).inMilliseconds;
      final t = (elapsedMs / math.max(500, _activeBlendDurationMs))
          .clamp(0.0, 1.0);

      final outPre = BlendoverCurve.linearPreGainFromDb(
        _snapshot.previousTrack?.replayGainDb ?? 0.0,
      );
      final inPre = BlendoverCurve.linearPreGainFromDb(
        _snapshot.currentTrack!.replayGainDb,
      );

      final outGain = BlendoverCurve.outgoingGain(t) * outPre;
      final rawIn = BlendoverCurve.computeAdaptiveIncomingGain(
        t: t,
        outgoingAnalysis: _snapshot.previousAnalysis,
        outgoingPosMs: outPosMs,
        cachedOutRefEnergy: _outgoingRefEnergy,
      );
      if (rawIn > _peakAdaptiveInGain) {
        _peakAdaptiveInGain = rawIn;
      }
      final inGain = _peakAdaptiveInGain * inPre;
      audioEngine.setDeckVolume(_outgoingSlot, outGain);
      audioEngine.setDeckVolume(_incomingSlot, inGain);

      _snapshot = _snapshot.copyWith(
        positionMs: posMs,
        blendProgress: t,
      );
      positionNotifier.value = posMs;
      blendProgressNotifier.value = t;

      if (t >= 1.0) {
        unawaited(_finishTransition());
      }
      return;
    }

    // Normal playback tick (updates lightweight ValueNotifier without full shell rebuild)
    _snapshot = _snapshot.copyWith(positionMs: posMs);
    positionNotifier.value = posMs;

    final plan = _snapshot.blendoverPlan ??
        BlendoverCurve.computeBeatAwarePlan(
          outgoingDurationMs: durMs,
          baseBlendMs: (_snapshot.blendDurationSec * 1000).round(),
          beatDetectionEnabled: _snapshot.beatDetectionEnabled,
          fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
          outgoingAnalysis: _snapshot.currentAnalysis,
          incomingAnalysis: _snapshot.nextAnalysis,
        );
    final triggerMs = plan.triggerPositionMs;
    final preloadLeadMs = math.max(15000, plan.blendDurationMs + 5000);

    // Preload upcoming track before blend trigger
    if (!_preloadingNext &&
        durMs > 0 &&
        posMs >= math.max(0, triggerMs - preloadLeadMs)) {
      _preloadNextCandidate();
    }

    // Trigger dynamic blendover automatically or handle natural voice completion
    final handleAlive = audioEngine.isHandleValid(_snapshot.activeDeck);
    if ((durMs > 0 && posMs >= triggerMs) || !handleAlive) {
      unawaited(blendNext(manualSkip: false));
      return;
    }
  }

  void _preloadNextCandidate() {
    final next = queueEngine.entries.isNotEmpty
        ? queueEngine.entries.first.track
        : _autoDjPreviewTrack;
    if (next == null) return;
    if (_preloadedTrack?.id == next.id) return;

    _preloadingNext = true;
    final targetSlot = _snapshot.activeDeck == DeckSlot.deckA
        ? DeckSlot.deckB
        : DeckSlot.deckA;
    unawaited(() async {
      try {
        if (!AudioFileValidator.isPlayableAudioFile(File(next.filePath))) {
          _evictUnplayableTrack(next);
          return;
        }
        final dur = await audioEngine.loadDeck(targetSlot, next.filePath);
        _preloadedSlot = targetSlot;
        _preloadedTrack = next;
        _preloadedDurationMs = dur;
        _snapshot = _snapshot.copyWith(nextTrack: next);
        notifyListeners();
      } catch (_) {
        _evictUnplayableTrack(next);
      } finally {
        _preloadingNext = false;
      }
    }());
  }

  Future<void> _finishTransition() async {
    if (!_transitionActive) return;
    _transitionActive = false;
    _transitionStartedAt = null;
    _peakAdaptiveInGain = 0.0;
    _outgoingRefEnergy = null;
    final finishedOutgoing = _outgoingSlot;

    await audioEngine.stopAndClearDeck(finishedOutgoing);

    // Track, previous history, analysis, and playhead already switched at crossfade start —
    // only clear blending flags here so there is zero jump when crossfade finishes.
    _snapshot = _snapshot.copyWith(
      isBlending: false,
      blendProgress: 0.0,
    );
    blendProgressNotifier.value = 0.0;
    notifyListeners();
    _events.add('state_sync');
    unawaited(_ensureAnalysisForCurrentAndNext());
  }

  void _syncNextTrackPreview({bool notify = true}) {
    Track? next;
    if (queueEngine.entries.isNotEmpty) {
      next = queueEngine.entries.first.track;
      _autoDjPreviewTrack = null;
    } else if (_snapshot.autoDjEnabled && _snapshot.currentTrack != null) {
      if (_autoDjPreviewTrack != null &&
          _autoDjPreviewTrack!.id != _snapshot.currentTrack!.id &&
          AudioFileValidator.isPlayableAudioFile(
            File(_autoDjPreviewTrack!.filePath),
          )) {
        next = _autoDjPreviewTrack;
      } else {
        final pick = queueEngine.pickAutoDjTrack(
          library: _getAutoDjLibraryPool(),
          excludeTrackId: _snapshot.currentTrack!.id,
          preferredGenre: _snapshot.autoDjPreferredGenre,
        );
        if (pick != null) {
          _autoDjPreviewTrack = pick;
          next = pick;
        }
      }
    } else {
      _autoDjPreviewTrack = null;
    }

    final changedNextId = _snapshot.nextTrack?.id != next?.id;
    _snapshot = _snapshot.copyWith(
      nextTrack: next,
      clearNextTrack: next == null,
      clearNextAnalysis: changedNextId,
    );
    _recomputeBlendoverPlan();
    if (notify) {
      notifyListeners();
    }
  }

  void _recomputeBlendoverPlan() {
    if (_snapshot.currentTrack == null || _snapshot.durationMs <= 0) {
      _snapshot = _snapshot.copyWith(clearBlendoverPlan: true);
      return;
    }
    final plan = BlendoverCurve.computeBeatAwarePlan(
      outgoingDurationMs: _snapshot.durationMs,
      baseBlendMs: (_snapshot.blendDurationSec * 1000).round(),
      beatDetectionEnabled: _snapshot.beatDetectionEnabled,
      fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
      outgoingAnalysis: _snapshot.currentAnalysis,
      incomingAnalysis: _snapshot.nextAnalysis,
    );
    _snapshot = _snapshot.copyWith(blendoverPlan: plan);
  }

  Future<void> _ensureAnalysisForCurrentAndNext() async {
    final gen = ++_analysisGen;
    final current = _snapshot.currentTrack;
    final currentDur = _snapshot.durationMs;
    var currentChanged = false;

    // Phase 1: Analyze the current track first so CPU stays low and its waveform appears immediately.
    if (current != null && _snapshot.currentAnalysis?.trackId != current.id) {
      final curRes = await trackAnalyzer.analyzeTrack(
        current,
        knownDurationMs: currentDur,
      );
      if (gen != _analysisGen || _snapshot.currentTrack?.id != current.id) {
        return;
      }
      if (curRes != null) {
        _snapshot = _snapshot.copyWith(currentAnalysis: curRes);
        currentChanged = true;
        notifyListeners();
      }
    }

    // Phase 2: While the outgoing song is still crossfading out, defer next-song analysis.
    if (_transitionActive) {
      return;
    }

    // Phase 3: Compute the next song's waveform and crossfading plan only after the current one is done.
    final latestNext = _snapshot.nextTrack;
    if (latestNext != null && _snapshot.nextAnalysis?.trackId != latestNext.id) {
      final nextRes = await trackAnalyzer.analyzeTrack(latestNext);
      if (gen != _analysisGen || _snapshot.nextTrack?.id != latestNext.id) {
        return;
      }
      if (nextRes != null) {
        _snapshot = _snapshot.copyWith(nextAnalysis: nextRes);
        _recomputeBlendoverPlan();
        notifyListeners();
      } else if (currentChanged) {
        _recomputeBlendoverPlan();
        notifyListeners();
      }
    } else if (currentChanged && current != null) {
      _recomputeBlendoverPlan();
      notifyListeners();
    }
  }

  void _clearPreload() {
    _preloadedSlot = null;
    _preloadedTrack = null;
    _preloadedDurationMs = 0;
    _incomingLyrics = null;
    _preloadingNext = false;
    _peakAdaptiveInGain = 0.0;
    _outgoingRefEnergy = null;
  }

  @override
  Future<void> dispose() async {
    _tickTimer?.cancel();
    positionNotifier.dispose();
    blendProgressNotifier.dispose();
    lyricsOffsetNotifier.dispose();
    libraryVersionNotifier.dispose();
    noticeNotifier.dispose();
    await _events.close();
    await audioEngine.dispose();
    super.dispose();
  }
}
