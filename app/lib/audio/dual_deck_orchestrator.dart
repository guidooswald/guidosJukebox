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
import '../domain/lyrics_resolver.dart';
import '../domain/queue_governance_engine.dart';
import 'blendover_curve.dart';
import 'soloud_audio_engine.dart';

/// Coordinates Deck A <-> Deck B playback, dynamic equal-power blendovers, queue governance, and lyrics sync.
class DualDeckOrchestrator extends ChangeNotifier {
  DualDeckOrchestrator({
    required this.database,
    required this.audioEngine,
    required this.queueEngine,
    required this.lyricsResolver,
    required this.artworkResolver,
  });

  final JukeboxDatabase database;
  final SoLoudAudioEngine audioEngine;
  final QueueGovernanceEngine queueEngine;
  final LyricsResolver lyricsResolver;
  final ArtworkResolver artworkResolver;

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
  DeckSlot _outgoingSlot = DeckSlot.deckA;
  DeckSlot _incomingSlot = DeckSlot.deckB;
  String? _incomingRequestedBy;
  LyricsData? _incomingLyrics;

  String? _hostPinCode;
  final StreamController<String> _events = StreamController<String>.broadcast();
  Stream<String> get serverEvents => _events.stream;

  Future<void> initialize() async {
    await audioEngine.init();
    _loadSettingsFromDb();
    audioEngine.setMasterVolume(_snapshot.volume);
    _tickTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => _onTick());
  }

  void _loadSettingsFromDb() {
    final vol = double.tryParse(database.getSetting('volume') ?? '');
    final blendSec = double.tryParse(database.getSetting('blend_sec') ?? '');
    final eqSweep = database.getSetting('eq_sweep');
    final autoDj = database.getSetting('auto_dj');
    final onlineLyrics = database.getSetting('online_lyrics');
    final guestUploads = database.getSetting('guest_uploads');
    final visSchemeId = database.getSetting('visualizer_color_scheme');
    final visScheme = VisualizerColorScheme.values.firstWhere(
      (s) => s.name == visSchemeId,
      orElse: () => VisualizerColorScheme.themeMatch,
    );
    final pin = database.getSetting('host_pin');
    _hostPinCode = (pin != null && pin.isNotEmpty) ? pin : null;

    _snapshot = _snapshot.copyWith(
      volume: vol ?? 0.85,
      blendDurationSec: blendSec ?? 6.0,
      eqSweepEnabled: eqSweep != 'false',
      autoDjEnabled: autoDj != 'false',
      onlineLyricsEnabled: onlineLyrics != 'false',
      guestUploadsEnabled: guestUploads != 'false',
      activeColorScheme: visScheme,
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
    _snapshot = _snapshot.copyWith(
      queue: queueEngine.entries,
      nextTrack: queueEngine.entries.isNotEmpty
          ? queueEngine.entries.first.track
          : null,
      clearNextTrack: queueEngine.entries.isEmpty,
    );
    libraryVersionNotifier.value++;
    noticeNotifier.value = 'Removed unplayable track "${track.title}"';
    notifyListeners();
    _events.add('queue_updated');
  }

  /// Plays a specific track immediately (using smooth blendover if something is already playing).
  Future<void> playTrackNow(Track track, {String requestedBy = 'Kiosk'}) async {
    if (!AudioFileValidator.isPlayableAudioFile(File(track.filePath))) {
      _evictUnplayableTrack(track);
      return;
    }

    if (_snapshot.currentTrack != null &&
        (_snapshot.isPlaying || _transitionActive)) {
      await _blendIntoTrack(track, requestedBy: requestedBy);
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

    _snapshot = _snapshot.copyWith(
      activeDeck: slot,
      currentTrack: track,
      currentRequestedBy: requestedBy,
      positionMs: track.fadeInCueMs,
      durationMs: effectiveDuration,
      isPlaying: true,
      isBlending: false,
      blendProgress: 0.0,
      clearNextTrack: true,
      clearCurrentLyrics: true,
      clearIncomingLyrics: true,
      queue: queueEngine.entries,
    );
    _clearPreload();
    _loadLyricsOffsetForTrack(track.id);
    positionNotifier.value = track.fadeInCueMs;
    blendProgressNotifier.value = 0.0;
    notifyListeners();
    _events.add('track_changed');

    unawaited(_resolveAndAttachCurrentLyrics(track, actualDurationMs: effectiveDuration));
    unawaited(_resolveAndAttachArtwork(track));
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
  }

  void resetLyricsOffset() {
    final track = _snapshot.currentTrack;
    if (track == null) return;
    lyricsOffsetNotifier.value = 0;
    database.setSetting('lyrics_offset_${track.id}', '0');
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

  Future<void> _resolveAndAttachArtwork(Track track) async {
    final path = await artworkResolver.resolveArtwork(
      track,
      allowOnlineLookup: _snapshot.onlineLyricsEnabled,
    );
    if (path == null) return;
    final updated = track.copyWith(artworkPath: path);
    var changed = false;
    if (_snapshot.currentTrack?.id == track.id) {
      _snapshot = _snapshot.copyWith(currentTrack: updated);
      changed = true;
    }
    if (_preloadedTrack?.id == track.id) {
      _preloadedTrack = updated;
      if (_snapshot.nextTrack?.id == track.id) {
        _snapshot = _snapshot.copyWith(nextTrack: updated);
      }
      changed = true;
    }
    if (changed) {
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
    // If completely idle, start playing right away for instant jukebox gratification.
    if (_snapshot.currentTrack == null && queueEngine.entries.isEmpty) {
      await playTrackNow(track, requestedBy: guestName);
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
      bypassCooldown: bypassCooldown || _snapshot.hostPinUnlocked,
    );
    if (result.accepted) {
      _snapshot = _snapshot.copyWith(
        queue: queueEngine.entries,
        nextTrack: queueEngine.entries.isNotEmpty
            ? queueEngine.entries.first.track
            : null,
        clearNextTrack: queueEngine.entries.isEmpty,
      );
      notifyListeners();
      _events.add('queue_updated');
    }
    return result;
  }

  bool toggleVote({required String entryId, required String guestId}) {
    final ok = queueEngine.toggleVote(entryId: entryId, guestId: guestId);
    if (ok) {
      _snapshot = _snapshot.copyWith(
        queue: queueEngine.entries,
        nextTrack: queueEngine.entries.isNotEmpty
            ? queueEngine.entries.first.track
            : null,
        clearNextTrack: queueEngine.entries.isEmpty,
      );
      notifyListeners();
      _events.add('queue_updated');
    }
    return ok;
  }

  bool removeQueueEntry(String entryId) {
    final ok = queueEngine.removeEntry(entryId);
    if (ok) {
      _snapshot = _snapshot.copyWith(
        queue: queueEngine.entries,
        nextTrack: queueEngine.entries.isNotEmpty
            ? queueEngine.entries.first.track
            : null,
        clearNextTrack: queueEngine.entries.isEmpty,
      );
      notifyListeners();
      _events.add('queue_updated');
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
    final s = seconds.clamp(2.0, 12.0);
    database.setSetting('blend_sec', s.toStringAsFixed(1));
    _snapshot = _snapshot.copyWith(blendDurationSec: s);
    notifyListeners();
  }

  void setEqSweepEnabled(bool enabled) {
    database.setSetting('eq_sweep', enabled.toString());
    _snapshot = _snapshot.copyWith(eqSweepEnabled: enabled);
    notifyListeners();
  }

  void setAutoDjEnabled(bool enabled) {
    database.setSetting('auto_dj', enabled.toString());
    _snapshot = _snapshot.copyWith(autoDjEnabled: enabled);
    notifyListeners();
  }

  void setOnlineLyricsEnabled(bool enabled) {
    database.setSetting('online_lyrics', enabled.toString());
    _snapshot = _snapshot.copyWith(onlineLyricsEnabled: enabled);
    notifyListeners();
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
      final nextEntry = queueEngine.popNext(
        library: database.getAllTracks(limit: 1000),
        autoDjEnabled: _snapshot.autoDjEnabled,
        excludeTrackId: _snapshot.currentTrack?.id,
      );

      if (nextEntry == null) {
        if (manualSkip && _snapshot.currentTrack != null) {
          await audioEngine.stopAndClearDeck(_snapshot.activeDeck);
          _snapshot = _snapshot.copyWith(
            clearCurrentTrack: true,
            clearCurrentLyrics: true,
            clearNextTrack: true,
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

      final requestedBy =
          nextEntry.isAutoDj ? 'Auto-DJ' : nextEntry.guestName;
      if (_snapshot.currentTrack == null) {
        await playTrackNow(nextEntry.track, requestedBy: requestedBy);
        if (_snapshot.currentTrack != null) return;
      } else {
        final started = await _blendIntoTrack(
          nextEntry.track,
          requestedBy: requestedBy,
        );
        if (started) return;
      }
    }
  }

  Future<bool> _blendIntoTrack(
    Track incoming, {
    required String requestedBy,
  }) async {
    if (!AudioFileValidator.isPlayableAudioFile(File(incoming.filePath))) {
      _evictUnplayableTrack(incoming);
      return false;
    }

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

    _outgoingSlot = outgoingSlot;
    _incomingSlot = incomingSlot;
    _incomingRequestedBy = requestedBy;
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

    database.recordPlayHistory(trackId: incoming.id, guestName: requestedBy);
    _incomingLyrics = await lyricsResolver.resolve(
      incoming,
      allowOnlineLookup: _snapshot.onlineLyricsEnabled,
      actualDurationMs: loadedDurationMs,
    );
    unawaited(_resolveAndAttachArtwork(incoming));

    _snapshot = _snapshot.copyWith(
      isPlaying: true,
      isBlending: true,
      blendProgress: 0.0,
      nextTrack: incoming,
      incomingLyrics: _incomingLyrics,
    );
    blendProgressNotifier.value = 0.0;
    notifyListeners();
    _events.add('transition_started');
    return true;
  }

  void _onTick() {
    if (!_snapshot.isPlaying || _snapshot.currentTrack == null) return;

    final posMs = audioEngine.getDeckPositionMs(_snapshot.activeDeck);
    final durMs = _snapshot.durationMs;

    if (_transitionActive && _transitionStartedAt != null) {
      final elapsedMs =
          DateTime.now().difference(_transitionStartedAt!).inMilliseconds;
      final totalBlendMs = (_snapshot.blendDurationSec * 1000).round();
      final t = (elapsedMs / math.max(500, totalBlendMs)).clamp(0.0, 1.0);

      final outPre =
          BlendoverCurve.linearPreGainFromDb(_snapshot.currentTrack!.replayGainDb);
      final inPre = BlendoverCurve.linearPreGainFromDb(
        _preloadedTrack?.replayGainDb ?? 0.0,
      );

      final outGain = BlendoverCurve.outgoingGain(t) * outPre;
      final inGain = BlendoverCurve.incomingGain(t) * inPre;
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

    final blendMs = (_snapshot.blendDurationSec * 1000).round();
    final triggerMs = BlendoverCurve.computeTriggerPositionMs(
      durationMs: durMs,
      blendDurationMs: blendMs,
      fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
    );

    // Preload upcoming track ~15s before blend trigger
    if (!_preloadingNext &&
        durMs > 0 &&
        posMs >= math.max(0, triggerMs - 15000)) {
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
    if (queueEngine.entries.isEmpty) return;
    final next = queueEngine.entries.first.track;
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
    final finishedOutgoing = _outgoingSlot;
    final promotedTrack = _preloadedTrack;
    final promotedDuration = _preloadedDurationMs;
    final promotedLyrics = _incomingLyrics;
    final promotedGuest = _incomingRequestedBy ?? 'Auto-DJ';

    await audioEngine.stopAndClearDeck(finishedOutgoing);

    final nextUp =
        queueEngine.entries.isNotEmpty ? queueEngine.entries.first.track : null;

    _snapshot = _snapshot.copyWith(
      activeDeck: _incomingSlot,
      currentTrack: promotedTrack,
      currentRequestedBy: promotedGuest,
      nextTrack: nextUp,
      clearNextTrack: nextUp == null,
      positionMs: audioEngine.getDeckPositionMs(_incomingSlot),
      durationMs: promotedDuration,
      isBlending: false,
      blendProgress: 0.0,
      currentLyrics: promotedLyrics,
      clearIncomingLyrics: true,
      queue: queueEngine.entries,
    );
    _clearPreload();
    if (promotedTrack != null) {
      _loadLyricsOffsetForTrack(promotedTrack.id);
    } else {
      lyricsOffsetNotifier.value = 0;
    }
    positionNotifier.value = _snapshot.positionMs;
    blendProgressNotifier.value = 0.0;
    notifyListeners();
    _events.add('track_changed');
  }

  void _clearPreload() {
    _preloadedSlot = null;
    _preloadedTrack = null;
    _preloadedDurationMs = 0;
    _incomingLyrics = null;
    _preloadingNext = false;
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
