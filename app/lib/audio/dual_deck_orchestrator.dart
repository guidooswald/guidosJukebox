import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/models/lyrics_data.dart';
import '../core/models/party_curation.dart';
import '../core/models/playback_state.dart';
import '../core/models/queue_entry.dart';
import '../core/models/track.dart';
import '../data/audio_file_validator.dart';
import '../data/jukebox_database.dart';
import '../data/library_scanner.dart';
import '../domain/artwork_resolver.dart';
import '../domain/duplicate_finder.dart';
import '../domain/lyrics_resolver.dart';
import '../domain/queue_governance_engine.dart';
import '../domain/wishlist_fetcher.dart';
import '../ui/core/window_controls.dart';
import 'blendover_curve.dart';
import 'karaoke_processor.dart';
import 'silence_detector.dart';
import 'soloud_audio_engine.dart';
import 'soundboard_engine.dart';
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
    this.scanner,
    this.wishListFetcher,
    this.karaokeProcessor,
    this.soundboardEngine,
  });

  final JukeboxDatabase database;
  final SoLoudAudioEngine audioEngine;
  final QueueGovernanceEngine queueEngine;
  final LyricsResolver lyricsResolver;
  final ArtworkResolver artworkResolver;
  final TrackAnalyzer trackAnalyzer;
  final LibraryScanner? scanner;
  final WishListFetcher? wishListFetcher;
  final KaraokeProcessor? karaokeProcessor;
  final SoundboardEngine? soundboardEngine;

  double _preGainForTrack(Track? track) =>
      (_snapshot.loudnessNormEnabled && track != null)
          ? BlendoverCurve.linearPreGainFromDb(track.replayGainDb)
          : 1.0;

  Future<String> _resolvePlaybackPath(Track track) async {
    if (_snapshot.karaokeEnabled && karaokeProcessor != null) {
      final processed = await karaokeProcessor!.getOrCreateKaraokeFile(track);
      if (processed != null && processed.isNotEmpty) {
        return processed;
      }
    }
    return track.filePath;
  }

  PlaybackSnapshot _snapshot = const PlaybackSnapshot();
  PlaybackSnapshot get snapshot => _snapshot;

  /// High-frequency notifiers decoupled from full shell rebuilds.
  final ValueNotifier<int> positionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<double> blendProgressNotifier = ValueNotifier<double>(0.0);
  final ValueNotifier<int> lyricsOffsetNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> libraryVersionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<String?> noticeNotifier = ValueNotifier<String?>(null);
  final ValueNotifier<StageReactionEvent?> reactionNotifier =
      ValueNotifier<StageReactionEvent?>(null);
  Timer? _jingleDuckTimer;
  Timer? _reactionClearTimer;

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
  static const int shortTrackThresholdMs = 30000;

  LyricsData? _incomingLyrics;
  Track? _autoDjPreviewTrack;
  Track? _autoDjFollowingPreviewTrack;
  SilenceProfile? _currentSilenceProfile;
  SilenceProfile? _nextSilenceProfile;
  final Set<int> _skippedSilenceStarts = <int>{};
  int _analysisGen = 0;

  static const int _pinHashIterations = 20000;
  static const int _maxConcurrentWishFetches = 2;
  static const int _maxPendingWishesPerGuest = 5;
  static const int _wishCooldownMs = 15000;

  String? _hostPinHash;
  int _hostPinVersion = 0;
  int get hostPinVersion => _hostPinVersion;
  int _activeWishFetches = 0;
  final Map<String, int> _lastWishByGuestMs = <String, int>{};

  static String _bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static List<int> _derivePinDigest(String pin, String saltHex) {
    final pinBytes = utf8.encode(pin);
    final saltBytes = utf8.encode(saltHex);
    List<int> digest = sha256.convert([...saltBytes, 0x3A, ...pinBytes]).bytes;
    for (var i = 1; i < _pinHashIterations; i++) {
      digest = sha256.convert([...digest, ...saltBytes, ...pinBytes]).bytes;
    }
    return digest;
  }

  /// Hashes [pin] with a CSPRNG 16-byte salt and iterated SHA-256 (`v1:<salt>:<digest>`).
  static String hashPinForStorage(String pin) {
    final rng = math.Random.secure();
    final saltBytes = List<int>.generate(16, (_) => rng.nextInt(256));
    final saltHex = _bytesToHex(saltBytes);
    final digest = _derivePinDigest(pin, saltHex);
    return 'v1:$saltHex:${_bytesToHex(digest)}';
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static bool _verifyPinAgainstHash(String candidate, String storedHash) {
    final parts = storedHash.split(':');
    if (parts.length != 3 || parts[0] != 'v1') return false;
    final saltHex = parts[1];
    final expectedHex = parts[2];
    final actualHex = _bytesToHex(_derivePinDigest(candidate, saltHex));
    return _constantTimeEquals(
      utf8.encode(actualHex),
      utf8.encode(expectedHex),
    );
  }

  double _duckMultiplier = 1.0;
  double _pauseFadeMultiplier = 1.0;
  Timer? _duckRampTimer;
  Timer? _pauseFadeTimer;
  Timer? _announcementTimer;
  bool _announcementAutoDucked = false;
  bool _jingleAutoDucked = false;
  int _lastSessionSaveMs = 0;

  final Set<String> _skipVoterIds = <String>{};
  final List<PendingGuestUpload> _pendingUploads = <PendingGuestUpload>[];
  int _pendingUploadCounter = 1;
  bool _swappingDeck = false;
  int _karaokeRequestGen = 0;
  final List<({Track track, String requestedBy, String? requestedByGuestId})>
      _backHistory = [];

  bool get canSkipBack => _backHistory.isNotEmpty;
  int get backHistoryCount => _backHistory.length;

  List<ExclusionRule> get guestExclusions =>
      _snapshot.exclusions.where((e) => e.appliesToGuests).toList(growable: false);

  bool hasGuestVotedSkip(String? guestId) =>
      guestId != null && _skipVoterIds.contains(guestId);

  final StreamController<String> _events = StreamController<String>.broadcast();
  Stream<String> get serverEvents => _events.stream;

  void _applyEffectiveMasterVolume() {
    final ceiling = _snapshot.maxVolumeCeiling.clamp(0.3, 1.0);
    final effectiveBase = math.min(_snapshot.volume, ceiling).clamp(0.0, 1.0);
    final musicMult = (_duckMultiplier * _pauseFadeMultiplier).clamp(0.0, 1.0);
    audioEngine.setMasterVolume(effectiveBase);
    audioEngine.setMusicGainMultiplier(musicMult);
  }

  void _persistSessionQueue() {
    try {
      database.saveSessionQueue(queueEngine.entries);
    } catch (_) {}
  }

  void _persistSessionPlayback({bool force = false}) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force && nowMs - _lastSessionSaveMs < 5000) return;
    _lastSessionSaveMs = nowMs;
    try {
      database.saveSessionPlayback(
        trackId: _snapshot.currentTrack?.id,
        requestedBy: _snapshot.currentRequestedBy,
        positionMs: _snapshot.positionMs,
      );
    } catch (_) {}
  }

  void _restoreSessionFromDb() {
    try {
      final restoredQueue = database.loadSessionQueue();
      if (restoredQueue.isNotEmpty) {
        queueEngine.restoreEntries(restoredQueue);
      }
      final savedPlayback = database.loadSessionPlayback();
      Track? restoredCurrent;
      if (savedPlayback.trackId != null) {
        final found = database.getTrackById(savedPlayback.trackId!);
        if (found != null && found.filePath.isNotEmpty) {
          restoredCurrent = found;
        }
      }
      final int clampedPos = restoredCurrent != null
          ? savedPlayback.positionMs
              .clamp(0, math.max(0, restoredCurrent.durationMs))
              .toInt()
          : 0;
      _snapshot = _snapshot.copyWith(
        queue: queueEngine.entries,
        currentTrack: restoredCurrent,
        clearCurrentTrack: restoredCurrent == null,
        currentRequestedBy: savedPlayback.requestedBy ?? 'Kiosk',
        positionMs: clampedPos,
        durationMs: restoredCurrent?.durationMs ?? 0,
        isPlaying: false,
      );
      positionNotifier.value = clampedPos;
      _syncNextTrackPreview(notify: false);
      if (restoredCurrent != null) {
        _loadLyricsOffsetForTrack(restoredCurrent.id);
        unawaited(
          _resolveAndAttachCurrentLyrics(
            restoredCurrent,
            actualDurationMs: restoredCurrent.durationMs,
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> initialize() async {
    await audioEngine.init();
    _loadSettingsFromDb();
    final preferredDev = _snapshot.preferredAudioDeviceName;
    if (preferredDev != null && preferredDev.isNotEmpty) {
      await audioEngine.switchPlaybackDevice(deviceName: preferredDev);
    }
    _applyEffectiveMasterVolume();
    await audioEngine.setLoudnessEnhancerEnabled(
      _snapshot.loudnessEnhancerEnabled,
    );
    _restoreSessionFromDb();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => _onTick());
  }

  @visibleForTesting
  void loadSettingsForTest() => _loadSettingsFromDb();

  void _loadSettingsFromDb() {
    final vol = double.tryParse(database.getSetting('volume') ?? '');
    final blendSec = double.tryParse(database.getSetting('blend_sec') ?? '');
    final beatDet = database.getSetting('beat_detection');
    final silenceCut = database.getSetting('silence_cut_enabled');
    final silenceMinSec =
        double.tryParse(database.getSetting('silence_min_sec') ?? '');
    final silenceThreshDb =
        double.tryParse(database.getSetting('silence_threshold_db') ?? '');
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
    if (pin != null && pin.isNotEmpty) {
      if (pin.startsWith('v1:')) {
        _hostPinHash = pin;
      } else {
        // One-time transparent migration from legacy plaintext PIN to salted hash.
        final migrated = hashPinForStorage(pin);
        _hostPinHash = migrated;
        database.setSetting('host_pin', migrated);
      }
    } else {
      _hostPinHash = null;
    }
    final rawCeiling =
        double.tryParse(database.getSetting('max_volume_ceiling') ?? '');
    final maxCeiling = (rawCeiling ?? 1.0).clamp(0.3, 1.0);
    final rawAudioDev = database.getSetting('audio_output_device')?.trim();
    final audioDev =
        (rawAudioDev != null && rawAudioDev.isNotEmpty) ? rawAudioDev : null;
    final wifiSsid = database.getSetting('wifi_ssid') ?? '';
    final wifiPassword = database.getSetting('wifi_password') ?? '';
    final wifiSecurity = database.getSetting('wifi_security') ?? 'WPA';

    final partyMoods = database.listPartyMoods();
    final rawMoodId = database.getSetting('active_party_mood_id')?.trim();
    final activeMoodId = (rawMoodId != null &&
            rawMoodId.isNotEmpty &&
            partyMoods.any((m) => m.id == rawMoodId))
        ? rawMoodId
        : null;
    final exclusions = database.listExclusions();
    final rawMaxDur =
        int.tryParse(database.getSetting('max_track_duration_min') ?? '');
    final maxDurMin = (rawMaxDur ?? 8).clamp(0, 60);
    final rawMaxQueue =
        int.tryParse(database.getSetting('max_guest_queue_size') ?? '');
    final maxGuestQueue = (rawMaxQueue ?? 4).clamp(0, 30);
    final rawSkipThresh =
        int.tryParse(database.getSetting('vote_to_skip_threshold') ?? '');
    final voteToSkip = (rawSkipThresh ?? 0).clamp(0, 25);
    final reqUploadApproval =
        database.getSetting('require_upload_approval') == 'true';
    var sessionStarted =
        int.tryParse(database.getSetting('party_session_started_at_ms') ?? '') ??
            0;
    if (sessionStarted <= 0) {
      sessionStarted = DateTime.now().millisecondsSinceEpoch;
      database.setSetting('party_session_started_at_ms', '$sessionStarted');
    }
    queueEngine.setMaxGuestQueueSize(maxGuestQueue);
    queueEngine.setMaxTrackDurationSec(maxDurMin * 60);

    final loudnessNorm = database.getSetting('loudness_norm_enabled') != 'false';
    final karaokeOn = database.getSetting('karaoke_enabled') == 'true';
    final wishlistOn = database.getSetting('wishlist_enabled') != 'false';
    final wishlistAuto = database.getSetting('wishlist_auto_fetch') == 'true';
    final ytDlpPath = database.getSetting('yt_dlp_path') ?? '';
    final wishList = database.listWishList();
    final reactionsOn = database.getSetting('reactions_enabled') != 'false';
    final photoWallOn = database.getSetting('photo_wall_enabled') != 'false';
    final photos = database.listPartyPhotos();

    _snapshot = _snapshot.copyWith(
      volume: math.min(vol ?? 0.85, maxCeiling),
      maxVolumeCeiling: maxCeiling,
      preferredAudioDeviceName: audioDev,
      clearPreferredAudioDeviceName: audioDev == null,
      wifiSsid: wifiSsid,
      wifiPassword: wifiPassword,
      wifiSecurity: wifiSecurity.isEmpty ? 'WPA' : wifiSecurity,
      partyMoods: partyMoods,
      activePartyMoodId: activeMoodId,
      clearActivePartyMoodId: activeMoodId == null,
      exclusions: exclusions,
      maxTrackDurationMinutes: maxDurMin,
      maxGuestQueueSize: maxGuestQueue,
      voteToSkipThreshold: voteToSkip,
      currentSkipVoteCount: _skipVoterIds.length,
      requireUploadApproval: reqUploadApproval,
      pendingUploads: List.unmodifiable(_pendingUploads),
      partySessionStartedAtMs: sessionStarted,
      loudnessNormEnabled: loudnessNorm,
      karaokeEnabled: karaokeOn,
      wishlistEnabled: wishlistOn,
      wishlistAutoFetch: wishlistAuto,
      ytDlpPath: ytDlpPath,
      wishList: wishList,
      reactionsEnabled: reactionsOn,
      photoWallEnabled: photoWallOn,
      partyPhotos: photos,
      blendDurationSec: blendSec ?? 8.0,
      beatDetectionEnabled: beatDet != 'false',
      silenceCutEnabled: silenceCut != 'false',
      silenceMinDurationSec: (silenceMinSec ?? 2.0).clamp(0.5, 10.0),
      silenceThresholdDb: (silenceThreshDb ?? -60.0).clamp(-75.0, -20.0),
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
      hostPinEnabled: _hostPinHash != null,
      hostPinUnlocked: _hostPinHash == null,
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
    if (_autoDjFollowingPreviewTrack?.id == track.id) {
      _autoDjFollowingPreviewTrack = null;
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _persistSessionQueue();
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
      _persistSessionQueue();
      notifyListeners();
      _events.add('queue_updated');
    }
    return updatedCount;
  }

  /// Plays a specific track immediately (using standard crossfade when playing).
  ///
  /// When [clearQueue] is true, waiting queue entries are cleared first while
  /// keeping recently-played cooldown history intact.
  Future<void> playTrackNow(
    Track track, {
    String requestedBy = 'Kiosk',
    String? requestedByGuestId,
    String? dedication,
    bool clearQueue = false,
    bool forceStandardCrossfade = false,
  }) async {
    if (!AudioFileValidator.isPlayableAudioFile(File(track.filePath))) {
      _evictUnplayableTrack(track);
      return;
    }
    track = database.getTrackById(track.id) ?? track;

    if (clearQueue) {
      queueEngine.clearQueueEntries();
      _persistSessionQueue();
      _autoDjPreviewTrack = null;
      _autoDjFollowingPreviewTrack = null;
      _clearPreload();
      _snapshot = _snapshot.copyWith(
        queue: const [],
        clearNextTrack: true,
        clearNextAnalysis: true,
        clearFollowingTrack: true,
        clearFollowingAnalysis: true,
        clearFollowingBlendoverPlan: true,
      );
      _events.add('queue_updated');
    }

    if (_snapshot.currentTrack != null &&
        (_snapshot.isPlaying || _transitionActive)) {
      await _blendIntoTrack(
        track,
        requestedBy: requestedBy,
        requestedByGuestId: requestedByGuestId,
        dedication: dedication,
        isManualSkip: true,
        forceStandardCrossfade: forceStandardCrossfade,
      );
      return;
    }

    const slot = DeckSlot.deckA;
    final int loadedMs;
    try {
      final playPath = await _resolvePlaybackPath(track);
      loadedMs = await audioEngine.loadDeck(slot, playPath);
    } catch (_) {
      _evictUnplayableTrack(track);
      return;
    }
    final effectiveDuration =
        loadedMs > 0 ? loadedMs : math.max(0, track.durationMs);
    final preGain = _preGainForTrack(track);
    final cachedAnalysis =
        database.getTrackAnalysis(track.id, track.fileMtimeMs);
    final startSilence = SilenceDetector.analyze(
      cachedAnalysis,
      durationMs: effectiveDuration,
      enabled: _snapshot.silenceCutEnabled,
      thresholdDb: _snapshot.silenceThresholdDb,
      minDurationMs: (_snapshot.silenceMinDurationSec * 1000).round(),
    );
    final startCueMs = math.max(track.fadeInCueMs, startSilence.effectiveStartMs);

    await audioEngine.playDeck(
      slot,
      volume: preGain,
      startAtMs: startCueMs,
    );

    queueEngine.markTrackPlayed(track.id);
    database.recordPlayHistory(trackId: track.id, guestName: requestedBy);
    _currentRequestedByGuestId = requestedByGuestId;
    _skipVoterIds.clear();
    _skippedSilenceStarts.clear();
    if (_autoDjPreviewTrack?.id == track.id) {
      _autoDjPreviewTrack = null;
    }
    if (_autoDjFollowingPreviewTrack?.id == track.id) {
      _autoDjFollowingPreviewTrack = null;
    }

    _snapshot = _snapshot.copyWith(
      activeDeck: slot,
      currentTrack: track,
      currentRequestedBy: requestedBy,
      currentDedication: (dedication != null && dedication.trim().isNotEmpty)
          ? dedication.trim()
          : null,
      clearCurrentDedication: dedication == null || dedication.trim().isEmpty,
      positionMs: startCueMs,
      durationMs: effectiveDuration,
      isPlaying: true,
      isBlending: false,
      blendProgress: 0.0,
      currentSkipVoteCount: 0,
      clearPreviousTrack: true,
      clearNextTrack: true,
      clearFollowingTrack: true,
      clearCurrentLyrics: true,
      clearIncomingLyrics: true,
      currentAnalysis: cachedAnalysis,
      clearCurrentAnalysis: cachedAnalysis == null,
      clearNextAnalysis: true,
      clearFollowingAnalysis: true,
      clearBlendoverPlan: true,
      clearFollowingBlendoverPlan: true,
      queue: queueEngine.entries,
    );
    _clearPreload();
    _loadLyricsOffsetForTrack(track.id);
    positionNotifier.value = startCueMs;
    blendProgressNotifier.value = 0.0;
    _persistSessionPlayback(force: true);
    _persistSessionQueue();
    unawaited(WindowControls.setKeepAwake(true));
    _syncNextTrackPreview(notify: false);
    _recomputeSilenceAndPlans();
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

  /// Inserts [track] as the next song (slot #1) while keeping all other queued songs intact.
  Future<void> setTrackAsNext(
    Track track, {
    String guestId = 'kiosk',
    String guestName = 'Kiosk',
  }) async {
    if (!AudioFileValidator.isPlayableAudioFile(File(track.filePath))) {
      _evictUnplayableTrack(track);
      return;
    }
    track = database.getTrackById(track.id) ?? track;

    if (_snapshot.currentTrack == null) {
      await playTrackNow(
        track,
        requestedBy: guestName,
        requestedByGuestId: guestId,
      );
      return;
    }

    queueEngine.insertNext(
      track: track,
      guestId: guestId,
      guestName: guestName,
    );
    if (_preloadedTrack?.id != track.id) {
      _clearPreload();
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _persistSessionQueue();
    _syncNextTrackPreview(notify: false);
    notifyListeners();
    _events.add('queue_updated');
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
        _snapshot.followingTrack?.id == trackId &&
        _snapshot.followingTrack?.artworkPath != path) {
      _snapshot = _snapshot.copyWith(followingTrack: updated);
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
    if (updated != null &&
        _autoDjFollowingPreviewTrack?.id == trackId &&
        _autoDjFollowingPreviewTrack?.artworkPath != path) {
      _autoDjFollowingPreviewTrack = updated;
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
    String? dedication,
    bool bypassCooldown = false,
    bool bypassLimits = false,
  }) async {
    if (_snapshot.currentTrack?.id == track.id) {
      return EnqueueResult.rejected(
        '"${track.title}" is already playing right now.',
      );
    }
    track = database.getTrackById(track.id) ?? track;

    if (!bypassLimits) {
      for (final rule in guestExclusions) {
        if (rule.matchesTrack(track)) {
          return EnqueueResult.rejected(
            '"${track.title}" is on the host\'s Do Not Play list.',
          );
        }
      }
    }

    if (!bypassCooldown) {
      final cooldownMsg = queueEngine.cooldownRejectionMessage(track);
      if (cooldownMsg != null) {
        return EnqueueResult.rejected(cooldownMsg);
      }
    }

    // If completely idle, start playing right away for instant jukebox gratification.
    if (_snapshot.currentTrack == null && queueEngine.entries.isEmpty) {
      if (!bypassLimits &&
          _snapshot.maxTrackDurationMinutes > 0 &&
          track.durationMs > _snapshot.maxTrackDurationMinutes * 60000) {
        return EnqueueResult.rejected(
          '"${track.title}" exceeds the ${_snapshot.maxTrackDurationMinutes}m max track length.',
        );
      }
      await playTrackNow(
        track,
        requestedBy: guestName,
        requestedByGuestId: guestId,
        dedication: dedication,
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
          dedication: dedication?.trim().isEmpty == true
              ? null
              : dedication?.trim(),
        ),
      );
    }

    final result = queueEngine.enqueue(
      track: track,
      guestId: guestId,
      guestName: guestName,
      dedication: dedication,
      bypassCooldown: bypassCooldown,
      bypassLimits: bypassLimits,
    );
    if (result.accepted) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _persistSessionQueue();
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
      _persistSessionQueue();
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
      _persistSessionQueue();
      _syncNextTrackPreview(notify: false);
      notifyListeners();
      _events.add('queue_updated');
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
    return ok;
  }

  /// Explicitly moves a queued entry (`up`, `down`, or `top`) for Host controls.
  bool moveQueueEntry(String entryId, {required String direction}) {
    final ok = queueEngine.moveEntry(entryId, direction: direction);
    if (ok) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _persistSessionQueue();
      _clearPreload();
      _syncNextTrackPreview(notify: false);
      notifyListeners();
      _events.add('queue_updated');
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
    return ok;
  }

  void _rampMultiplier({
    required double from,
    required double to,
    required int durationMs,
    required void Function(double value) onStep,
    required void Function(Timer timer) storeTimer,
    VoidCallback? onDone,
  }) {
    const stepMs = 20;
    final steps = math.max(1, durationMs ~/ stepMs);
    var currentStep = 0;
    final timer = Timer.periodic(const Duration(milliseconds: stepMs), (t) {
      currentStep++;
      final progress = (currentStep / steps).clamp(0.0, 1.0);
      final value = from + (to - from) * progress;
      onStep(value);
      _applyEffectiveMasterVolume();
      if (currentStep >= steps) {
        t.cancel();
        onDone?.call();
      }
    });
    storeTimer(timer);
  }

  void togglePlayPause() {
    if (_snapshot.currentTrack == null) {
      unawaited(blendNext(manualSkip: true));
      return;
    }
    final nextPlaying = !_snapshot.isPlaying;
    _pauseFadeTimer?.cancel();

    if (nextPlaying) {
      final track = _snapshot.currentTrack!;
      // Restored sessions start paused without loading SoLoud decks until Play is pressed.
      if (!audioEngine.isHandleValid(_snapshot.activeDeck)) {
        final resumePosMs = _snapshot.positionMs;
        unawaited(() async {
          if (!AudioFileValidator.isPlayableAudioFile(File(track.filePath))) {
            _evictUnplayableTrack(track);
            return;
          }
          try {
            final playPath = await _resolvePlaybackPath(track);
            final loadedMs = await audioEngine.loadDeck(
              _snapshot.activeDeck,
              playPath,
            );
            final effDur = loadedMs > 0 ? loadedMs : track.durationMs;
            final int startAt =
                resumePosMs.clamp(0, math.max(0, effDur)).toInt();
            _pauseFadeMultiplier = 0.0;
            _applyEffectiveMasterVolume();
            await audioEngine.playDeck(
              _snapshot.activeDeck,
              volume: _preGainForTrack(track),
              startAtMs: startAt,
            );
            _snapshot = _snapshot.copyWith(
              isPlaying: true,
              durationMs: effDur,
              positionMs: startAt,
            );
            positionNotifier.value = startAt;
            _persistSessionPlayback(force: true);
            unawaited(WindowControls.setKeepAwake(true));
            notifyListeners();
            _events.add('state_sync');
            _rampMultiplier(
              from: 0.0,
              to: 1.0,
              durationMs: 200,
              onStep: (v) => _pauseFadeMultiplier = v,
              storeTimer: (t) => _pauseFadeTimer = t,
            );
            unawaited(_ensureAnalysisForCurrentAndNext());
            if (_snapshot.currentLyrics == null) {
              _loadLyricsOffsetForTrack(track.id);
              unawaited(
                _resolveAndAttachCurrentLyrics(
                  track,
                  actualDurationMs: effDur,
                ),
              );
            }
          } catch (_) {
            _evictUnplayableTrack(track);
          }
        }());
        return;
      }

      _pauseFadeMultiplier = 0.0;
      _applyEffectiveMasterVolume();
      audioEngine.setPaused(_snapshot.activeDeck, false);
      if (_transitionActive) {
        audioEngine.setPaused(_incomingSlot, false);
      }
      _snapshot = _snapshot.copyWith(isPlaying: true);
      unawaited(WindowControls.setKeepAwake(true));
      _persistSessionPlayback(force: true);
      notifyListeners();
      _events.add('state_sync');
      _rampMultiplier(
        from: 0.0,
        to: 1.0,
        durationMs: 200,
        onStep: (v) => _pauseFadeMultiplier = v,
        storeTimer: (t) => _pauseFadeTimer = t,
      );
    } else {
      _snapshot = _snapshot.copyWith(isPlaying: false);
      unawaited(WindowControls.setKeepAwake(false));
      _persistSessionPlayback(force: true);
      notifyListeners();
      _events.add('state_sync');
      final startMult = _pauseFadeMultiplier;
      _rampMultiplier(
        from: startMult,
        to: 0.0,
        durationMs: 180,
        onStep: (v) => _pauseFadeMultiplier = v,
        storeTimer: (t) => _pauseFadeTimer = t,
        onDone: () {
          audioEngine.setPaused(_snapshot.activeDeck, true);
          if (_transitionActive) {
            audioEngine.setPaused(_incomingSlot, true);
          }
          _pauseFadeMultiplier = 1.0;
          _applyEffectiveMasterVolume();
        },
      );
    }
  }

  Future<void> seekTo(int positionMs) async {
    if (_snapshot.currentTrack == null) return;
    if (_transitionActive) {
      await _finishTransition();
    }
    _skippedSilenceStarts.removeWhere((start) => start >= positionMs);
    final profile = _currentSilenceProfile;
    if (profile != null) {
      for (final span in profile.midSkips) {
        if (positionMs >= span.startMs && positionMs < span.endMs) {
          _skippedSilenceStarts.add(span.startMs);
        }
      }
    }
    await audioEngine.seekDeck(_snapshot.activeDeck, positionMs);
    _snapshot = _snapshot.copyWith(positionMs: positionMs);
    positionNotifier.value = positionMs;
  }

  void setVolume(double volume) {
    final ceiling = _snapshot.maxVolumeCeiling.clamp(0.3, 1.0);
    final v = volume.clamp(0.0, ceiling);
    database.setSetting('volume', v.toStringAsFixed(2));
    _snapshot = _snapshot.copyWith(volume: v);
    _applyEffectiveMasterVolume();
    notifyListeners();
  }

  void setMaxVolumeCeiling(double ceiling) {
    final c = ceiling.clamp(0.3, 1.0);
    database.setSetting('max_volume_ceiling', c.toStringAsFixed(2));
    final nextVol = math.min(_snapshot.volume, c);
    if (nextVol != _snapshot.volume) {
      database.setSetting('volume', nextVol.toStringAsFixed(2));
    }
    _snapshot = _snapshot.copyWith(
      maxVolumeCeiling: c,
      volume: nextVol,
    );
    _applyEffectiveMasterVolume();
    notifyListeners();
    _events.add('state_sync');
  }

  void setSpeechDucked(bool ducked, {int rampMs = 320}) {
    if (_snapshot.isSpeechDucked == ducked) return;
    if (!ducked) {
      _jingleAutoDucked = false;
      _jingleDuckTimer?.cancel();
    }
    _snapshot = _snapshot.copyWith(isSpeechDucked: ducked);
    _duckRampTimer?.cancel();
    final targetMult = ducked ? 0.15 : 1.0;
    final startMult = _duckMultiplier;
    _rampMultiplier(
      from: startMult,
      to: targetMult,
      durationMs: rampMs,
      onStep: (v) => _duckMultiplier = v,
      storeTimer: (t) => _duckRampTimer = t,
    );
    notifyListeners();
    _events.add('state_sync');
  }

  void toggleSpeechDuck() => setSpeechDucked(!_snapshot.isSpeechDucked);

  List<AudioOutputDevice> listAudioOutputDevices() =>
      audioEngine.listPlaybackDevices();

  Future<bool> selectAudioOutputDevice(String? deviceName) async {
    final cleaned = deviceName?.trim() ?? '';
    final ok = await audioEngine.switchPlaybackDevice(
      deviceName: cleaned.isEmpty ? null : cleaned,
    );
    if (ok) {
      database.setSetting('audio_output_device', cleaned);
      _snapshot = _snapshot.copyWith(
        preferredAudioDeviceName: cleaned.isEmpty ? null : cleaned,
        clearPreferredAudioDeviceName: cleaned.isEmpty,
      );
      _applyEffectiveMasterVolume();
      notifyListeners();
    }
    return ok;
  }

  Future<bool> reconnectAudioOutputDevice() async {
    final ok = await audioEngine.reconnectAudioDevice(
      preferredDeviceName: _snapshot.preferredAudioDeviceName,
    );
    if (ok) {
      _applyEffectiveMasterVolume();
      noticeNotifier.value = 'Audio output reconnected';
    } else {
      noticeNotifier.value = 'Could not reconnect audio output';
    }
    notifyListeners();
    return ok;
  }

  void setWifiConfig({
    required String ssid,
    required String password,
    required String security,
  }) {
    final cleanSsid = ssid.trim();
    final cleanSec = security.trim().toUpperCase() == 'NOPASS' ? 'NOPASS' : 'WPA';
    final cleanPass = cleanSec == 'NOPASS' ? '' : password;
    database.setSetting('wifi_ssid', cleanSsid);
    database.setSetting('wifi_password', cleanPass);
    database.setSetting('wifi_security', cleanSec);
    _snapshot = _snapshot.copyWith(
      wifiSsid: cleanSsid,
      wifiPassword: cleanPass,
      wifiSecurity: cleanSec,
    );
    notifyListeners();
    _events.add('state_sync');
  }

  /// Allows a guest to cancel their own unlocked queued track.
  ({bool ok, String? error}) removeOwnQueueEntry({
    required String entryId,
    required String guestId,
  }) {
    final res = queueEngine.removeOwnEntry(entryId: entryId, guestId: guestId);
    if (res.ok) {
      _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
      _persistSessionQueue();
      _syncNextTrackPreview(notify: false);
      notifyListeners();
      _events.add('queue_updated');
      _prefetchUpcomingArtwork();
      unawaited(_ensureAnalysisForCurrentAndNext());
    }
    return res;
  }

  /// Toggles a crowd vote-to-skip for [guestId] and skips once threshold is reached.
  Future<({bool ok, int votes, int threshold, bool skipped, String? error})>
      toggleSkipVote(String guestId) async {
    final thresh = _snapshot.voteToSkipThreshold;
    if (thresh <= 0) {
      return (
        ok: false,
        votes: 0,
        threshold: 0,
        skipped: false,
        error: 'Vote-to-skip is disabled by the host.',
      );
    }
    if (_snapshot.currentTrack == null) {
      return (
        ok: false,
        votes: 0,
        threshold: thresh,
        skipped: false,
        error: 'Nothing is playing right now.',
      );
    }
    if (_skipVoterIds.contains(guestId)) {
      _skipVoterIds.remove(guestId);
    } else {
      _skipVoterIds.add(guestId);
    }
    final count = _skipVoterIds.length;
    if (count >= thresh) {
      _skipVoterIds.clear();
      _snapshot = _snapshot.copyWith(currentSkipVoteCount: 0);
      noticeNotifier.value = 'Crowd voted to skip!';
      showStageAnnouncement('Crowd voted to skip — next track!', durationSec: 5);
      await blendNext(manualSkip: true);
      return (
        ok: true,
        votes: count,
        threshold: thresh,
        skipped: true,
        error: null,
      );
    }
    _snapshot = _snapshot.copyWith(currentSkipVoteCount: count);
    notifyListeners();
    _events.add('state_sync');
    return (
      ok: true,
      votes: count,
      threshold: thresh,
      skipped: false,
      error: null,
    );
  }

  PendingGuestUpload addPendingUpload({
    required Track track,
    required String guestId,
    required String guestName,
  }) {
    final item = PendingGuestUpload(
      id: 'upl_${_pendingUploadCounter++}',
      track: track,
      guestId: guestId,
      guestName: guestName,
      uploadedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _pendingUploads.add(item);
    _snapshot = _snapshot.copyWith(
      pendingUploads: List.unmodifiable(_pendingUploads),
    );
    notifyListeners();
    _events.add('queue_updated');
    return item;
  }

  Future<EnqueueResult?> approvePendingUpload(String uploadId) async {
    final idx = _pendingUploads.indexWhere((u) => u.id == uploadId);
    if (idx < 0) return null;
    final item = _pendingUploads.removeAt(idx);
    _snapshot = _snapshot.copyWith(
      pendingUploads: List.unmodifiable(_pendingUploads),
    );
    final res = await enqueueTrack(
      track: item.track,
      guestId: item.guestId,
      guestName: item.guestName,
      bypassCooldown: true,
      bypassLimits: true,
    );
    notifyListeners();
    _events.add('queue_updated');
    return res;
  }

  bool rejectPendingUpload(String uploadId) {
    final idx = _pendingUploads.indexWhere((u) => u.id == uploadId);
    if (idx < 0) return false;
    final item = _pendingUploads.removeAt(idx);
    _snapshot = _snapshot.copyWith(
      pendingUploads: List.unmodifiable(_pendingUploads),
    );
    database.deleteTrack(item.track.id);
    if (item.track.sourceType == TrackSourceType.guestSession) {
      try {
        final f = File(item.track.filePath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('queue_updated');
    return true;
  }

  void savePartyMood(PartyMood mood) {
    final cleanName = mood.name.trim();
    if (cleanName.isEmpty) return;
    final normalized = mood.copyWith(
      id: mood.id.trim().isEmpty
          ? 'mood_${DateTime.now().millisecondsSinceEpoch}'
          : mood.id.trim(),
      name: cleanName,
      createdAtMs: mood.createdAtMs > 0
          ? mood.createdAtMs
          : DateTime.now().millisecondsSinceEpoch,
    );
    database.upsertPartyMood(normalized);
    final updated = database.listPartyMoods();
    _snapshot = _snapshot.copyWith(partyMoods: updated);
    if (_snapshot.activePartyMoodId == normalized.id) {
      _autoDjPreviewTrack = null;
      _autoDjFollowingPreviewTrack = null;
      _syncNextTrackPreview(notify: false);
    }
    notifyListeners();
    _events.add('state_sync');
  }

  void deletePartyMood(String id) {
    database.deletePartyMood(id);
    final updated = database.listPartyMoods();
    final clearActive = _snapshot.activePartyMoodId == id;
    if (clearActive) {
      database.setSetting('active_party_mood_id', '');
      _autoDjPreviewTrack = null;
      _autoDjFollowingPreviewTrack = null;
    }
    _snapshot = _snapshot.copyWith(
      partyMoods: updated,
      clearActivePartyMoodId: clearActive,
    );
    if (clearActive) {
      _syncNextTrackPreview(notify: false);
    }
    notifyListeners();
    _events.add('state_sync');
  }

  void setActivePartyMood(String? moodId) {
    final clean = moodId?.trim() ?? '';
    final exists =
        clean.isNotEmpty && _snapshot.partyMoods.any((m) => m.id == clean);
    database.setSetting('active_party_mood_id', exists ? clean : '');
    _autoDjPreviewTrack = null;
    _autoDjFollowingPreviewTrack = null;
    _snapshot = _snapshot.copyWith(
      activePartyMoodId: exists ? clean : null,
      clearActivePartyMoodId: !exists,
    );
    _syncNextTrackPreview(notify: false);
    notifyListeners();
    _events.add('state_sync');
  }

  void addExclusion({
    required ExclusionRuleType type,
    required String value,
    ExclusionScope scope = ExclusionScope.both,
    String label = '',
  }) {
    if (value.trim().isEmpty) return;
    database.addExclusion(
      type: type,
      value: value,
      scope: scope,
      label: label,
    );
    _snapshot = _snapshot.copyWith(exclusions: database.listExclusions());
    _autoDjPreviewTrack = null;
    _autoDjFollowingPreviewTrack = null;
    _syncNextTrackPreview(notify: false);
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('queue_updated');
  }

  void removeExclusion(int id) {
    database.removeExclusion(id);
    _snapshot = _snapshot.copyWith(exclusions: database.listExclusions());
    _autoDjPreviewTrack = null;
    _autoDjFollowingPreviewTrack = null;
    _syncNextTrackPreview(notify: false);
    libraryVersionNotifier.value++;
    notifyListeners();
    _events.add('queue_updated');
  }

  bool isTrackExcluded(String trackId) => _snapshot.exclusions.any(
        (e) => e.type == ExclusionRuleType.track && e.value == trackId,
      );

  /// Toggles a track on the "Do Not Play" exclusion list. Returns true if now excluded.
  bool toggleTrackDoNotPlay(Track track) {
    if (isTrackExcluded(track.id)) {
      database.removeExclusionByTypeValue(ExclusionRuleType.track, track.id);
      _snapshot = _snapshot.copyWith(exclusions: database.listExclusions());
      _syncNextTrackPreview(notify: false);
      libraryVersionNotifier.value++;
      notifyListeners();
      _events.add('queue_updated');
      return false;
    }
    addExclusion(
      type: ExclusionRuleType.track,
      value: track.id,
      scope: ExclusionScope.both,
      label: '${track.artist} — ${track.title}',
    );
    return true;
  }

  void setMaxTrackDurationMinutes(int minutes) {
    final clamped = minutes.clamp(0, 60);
    database.setSetting('max_track_duration_min', '$clamped');
    queueEngine.setMaxTrackDurationSec(clamped * 60);
    _snapshot = _snapshot.copyWith(maxTrackDurationMinutes: clamped);
    _autoDjPreviewTrack = null;
    _autoDjFollowingPreviewTrack = null;
    _syncNextTrackPreview(notify: false);
    notifyListeners();
    _events.add('state_sync');
  }

  void setMaxGuestQueueSize(int count) {
    final clamped = count.clamp(0, 30);
    database.setSetting('max_guest_queue_size', '$clamped');
    queueEngine.setMaxGuestQueueSize(clamped);
    _snapshot = _snapshot.copyWith(maxGuestQueueSize: clamped);
    notifyListeners();
    _events.add('state_sync');
  }

  void setVoteToSkipThreshold(int threshold) {
    final clamped = threshold.clamp(0, 25);
    database.setSetting('vote_to_skip_threshold', '$clamped');
    if (clamped == 0) {
      _skipVoterIds.clear();
    }
    _snapshot = _snapshot.copyWith(
      voteToSkipThreshold: clamped,
      currentSkipVoteCount: _skipVoterIds.length,
    );
    notifyListeners();
    _events.add('state_sync');
  }

  void setRequireUploadApproval(bool enabled) {
    database.setSetting('require_upload_approval', enabled.toString());
    _snapshot = _snapshot.copyWith(requireUploadApproval: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void startNewPartySession() {
    final now = DateTime.now().millisecondsSinceEpoch;
    database.setSetting('party_session_started_at_ms', '$now');
    _snapshot = _snapshot.copyWith(partySessionStartedAtMs: now);
    notifyListeners();
    _events.add('state_sync');
  }

  PartyRecapStats getPartyRecapStats() {
    final since = _snapshot.partySessionStartedAtMs;
    final entries = database.getSessionHistory(sinceMs: since);
    return PartyRecapStats.fromEntries(
      sessionStartedAtMs: since,
      entries: entries,
    );
  }

  void showStageAnnouncement(
    String message, {
    int durationSec = 15,
    bool duckAudio = false,
  }) {
    final trimmed = message.trim();
    if (trimmed.isEmpty) {
      clearStageAnnouncement();
      return;
    }
    final capped = trimmed.length > 160 ? trimmed.substring(0, 160) : trimmed;
    final persistent = durationSec <= 0;
    final clampedSec = persistent ? 0 : durationSec.clamp(3, 300);
    final expiresAt = persistent
        ? null
        : DateTime.now().millisecondsSinceEpoch + clampedSec * 1000;

    _announcementTimer?.cancel();
    _announcementTimer = null;
    if (duckAudio && !_snapshot.isSpeechDucked) {
      _announcementAutoDucked = true;
      setSpeechDucked(true);
    }
    _snapshot = _snapshot.copyWith(
      activeStageAnnouncement: capped,
      stageAnnouncementExpiresAtMs: expiresAt,
      clearStageAnnouncementExpiry: persistent,
    );
    notifyListeners();
    _events.add('state_sync');

    if (!persistent) {
      _announcementTimer = Timer(Duration(seconds: clampedSec), () {
        clearStageAnnouncement();
      });
    }
  }

  void setLoudnessNormEnabled(bool enabled) {
    database.setSetting('loudness_norm_enabled', enabled.toString());
    _snapshot = _snapshot.copyWith(loudnessNormEnabled: enabled);
    if (!_transitionActive &&
        _snapshot.currentTrack != null &&
        audioEngine.isHandleValid(_snapshot.activeDeck)) {
      audioEngine.setDeckVolume(
        _snapshot.activeDeck,
        _preGainForTrack(_snapshot.currentTrack),
      );
    }
    notifyListeners();
    _events.add('state_sync');
  }

  Future<void> setKaraokeEnabled(bool enabled) async {
    final reqGen = ++_karaokeRequestGen;
    if (_snapshot.karaokeEnabled != enabled) {
      database.setSetting('karaoke_enabled', enabled.toString());
      _snapshot = _snapshot.copyWith(karaokeEnabled: enabled);
      _clearPreload();
      notifyListeners();
      _events.add('state_sync');
    }

    final track = _snapshot.currentTrack;
    if (track == null ||
        _transitionActive ||
        !audioEngine.isHandleValid(_snapshot.activeDeck)) {
      return;
    }

    _snapshot = _snapshot.copyWith(karaokeProcessing: true);
    _swappingDeck = true;
    notifyListeners();
    _events.add('state_sync');
    try {
      final targetPath = await _resolvePlaybackPath(track);
      if (reqGen != _karaokeRequestGen ||
          _snapshot.currentTrack?.id != track.id ||
          _transitionActive) {
        return;
      }
      final slot = _snapshot.activeDeck;
      final livePos = audioEngine.getDeckPositionMs(slot);
      final posMs = livePos > 0 ? livePos : _snapshot.positionMs;
      final wasPlaying = _snapshot.isPlaying;
      await audioEngine.loadDeck(slot, targetPath);
      if (reqGen != _karaokeRequestGen ||
          _snapshot.currentTrack?.id != track.id) {
        return;
      }
      await audioEngine.playDeck(
        slot,
        volume: _preGainForTrack(track),
        startAtMs: posMs,
      );
      if (!wasPlaying) {
        audioEngine.setPaused(slot, true);
      }
      positionNotifier.value = posMs;
      _snapshot = _snapshot.copyWith(positionMs: posMs);
      if (enabled && targetPath == track.filePath) {
        noticeNotifier.value = 'Karaoke processing unavailable (check ffmpeg)';
      }
    } catch (_) {
      noticeNotifier.value = 'Could not toggle Karaoke mode for current track';
    } finally {
      if (reqGen == _karaokeRequestGen) {
        _swappingDeck = false;
        _snapshot = _snapshot.copyWith(karaokeProcessing: false);
        notifyListeners();
        _events.add('state_sync');
      }
    }
  }

  Future<void> toggleKaraokeMode() =>
      setKaraokeEnabled(!_snapshot.karaokeEnabled);

  void setWishlistEnabled(bool enabled) {
    database.setSetting('wishlist_enabled', enabled.toString());
    _snapshot = _snapshot.copyWith(wishlistEnabled: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void setWishlistAutoFetch(bool enabled) {
    database.setSetting('wishlist_auto_fetch', enabled.toString());
    _snapshot = _snapshot.copyWith(wishlistAutoFetch: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void setYtDlpPath(String path) {
    final cleaned = path.trim();
    database.setSetting('yt_dlp_path', cleaned);
    _snapshot = _snapshot.copyWith(ytDlpPath: cleaned);
    notifyListeners();
  }

  Future<({bool ok, WishListItem? item, String? message, String? error})>
      submitWishListRequest({
    required String query,
    required String guestId,
    required String guestName,
  }) async {
    if (!_snapshot.wishlistEnabled) {
      return (
        ok: false,
        item: null,
        message: null,
        error: 'Song Wish List is disabled by the host.',
      );
    }
    final cleaned = query.trim();
    if (cleaned.length < 2) {
      return (
        ok: false,
        item: null,
        message: null,
        error: 'Enter at least 2 characters for the song request.',
      );
    }
    if (WishListFetcher.looksLikeUrl(cleaned)) {
      return (
        ok: false,
        item: null,
        message: null,
        error: 'Please enter a song name or artist rather than a direct URL.',
      );
    }
    final capped = cleaned.length > 140 ? cleaned.substring(0, 140) : cleaned;
    final lower = capped.toLowerCase();
    var guestActiveCount = 0;
    for (final existing in _snapshot.wishList) {
      if (existing.status == WishListStatus.pending ||
          existing.status == WishListStatus.fetching) {
        if (existing.query.trim().toLowerCase() == lower) {
          return (
            ok: true,
            item: existing,
            message: '"$capped" is already on the Host Wish List!',
            error: null,
          );
        }
        if (existing.guestId == guestId) {
          guestActiveCount++;
        }
      }
    }
    if (guestActiveCount >= _maxPendingWishesPerGuest) {
      return (
        ok: false,
        item: null,
        message: null,
        error:
            'You already have $_maxPendingWishesPerGuest active song requests.',
      );
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastWishMs = _lastWishByGuestMs[guestId] ?? 0;
    if (nowMs - lastWishMs < _wishCooldownMs) {
      return (
        ok: false,
        item: null,
        message: null,
        error: 'Please wait a few seconds before submitting another request.',
      );
    }
    _lastWishByGuestMs[guestId] = nowMs;
    if (_lastWishByGuestMs.length > 256) {
      _lastWishByGuestMs.removeWhere((_, ts) => nowMs - ts > 60000);
    }
    final item = database.addWishListItem(
      query: capped,
      guestId: guestId,
      guestName: guestName.trim().isEmpty ? 'Guest' : guestName.trim(),
    );
    _snapshot = _snapshot.copyWith(wishList: database.listWishList());
    notifyListeners();
    _events.add('queue_updated');

    if (_snapshot.wishlistAutoFetch) {
      unawaited(approveAndFetchWishListItem(item.id));
      return (
        ok: true,
        item: item,
        message: 'Requested "$capped" — fetching now!',
        error: null,
      );
    }
    return (
      ok: true,
      item: item,
      message: 'Added "$capped" to the Host Wish List!',
      error: null,
    );
  }

  Future<({List<WishListCandidate> candidates, String? error})>
      searchWishListCandidates({
    required String query,
    int limit = 8,
  }) async {
    if (wishListFetcher == null) {
      return (
        candidates: const <WishListCandidate>[],
        error: 'Wish List fetcher is not configured.',
      );
    }
    return wishListFetcher!.searchCandidates(
      query: query,
      limit: limit,
      maxDurationSec: _snapshot.maxTrackDurationMinutes > 0
          ? _snapshot.maxTrackDurationMinutes * 60
          : 0,
      ytDlpPath: _snapshot.ytDlpPath,
    );
  }

  Future<({bool ok, String? error, Track? track})> approveAndFetchWishListItem(
    int id, {
    String? overrideQuery,
    String? selectedUrl,
    String? selectedTitle,
  }) async {
    WishListItem? item;
    for (final w in _snapshot.wishList) {
      if (w.id == id) {
        item = w;
        break;
      }
    }
    if (item == null) {
      return (ok: false, error: 'Wish list item not found.', track: null);
    }
    if (wishListFetcher == null || scanner == null) {
      const msg = 'Wish List fetcher is not configured.';
      database.updateWishListStatus(
        id,
        status: WishListStatus.failed,
        errorMessage: msg,
      );
      _snapshot = _snapshot.copyWith(wishList: database.listWishList());
      notifyListeners();
      _events.add('queue_updated');
      return (ok: false, error: msg, track: null);
    }

    final cleanOverride = overrideQuery?.trim() ?? '';
    final cleanUrl = selectedUrl?.trim() ?? '';
    if (cleanOverride.isNotEmpty && cleanOverride != item.query) {
      database.updateWishListQuery(id, cleanOverride);
    }
    final fetchTarget = cleanUrl.isNotEmpty
        ? cleanUrl
        : (cleanOverride.isNotEmpty ? cleanOverride : item.query);

    if (_activeWishFetches >= _maxConcurrentWishFetches) {
      const msg =
          'Too many song downloads running right now — try again in a moment.';
      database.updateWishListStatus(
        id,
        status: WishListStatus.failed,
        errorMessage: msg,
      );
      _snapshot = _snapshot.copyWith(wishList: database.listWishList());
      notifyListeners();
      _events.add('queue_updated');
      return (ok: false, error: msg, track: null);
    }

    database.updateWishListStatus(id, status: WishListStatus.fetching);
    _snapshot = _snapshot.copyWith(wishList: database.listWishList());
    notifyListeners();
    _events.add('queue_updated');

    _activeWishFetches++;
    final WishListFetchResult fetchRes;
    try {
      fetchRes = await wishListFetcher!.fetchAudio(
        query: fetchTarget,
        maxDurationSec: _snapshot.maxTrackDurationMinutes > 0
            ? _snapshot.maxTrackDurationMinutes * 60
            : 0,
        ytDlpPath: _snapshot.ytDlpPath,
      );
    } finally {
      _activeWishFetches = math.max(0, _activeWishFetches - 1);
    }
    if (fetchRes.file == null) {
      final err = fetchRes.error ?? 'Could not fetch requested song.';
      database.updateWishListStatus(
        id,
        status: WishListStatus.failed,
        errorMessage: err,
      );
      _snapshot = _snapshot.copyWith(wishList: database.listWishList());
      notifyListeners();
      _events.add('queue_updated');
      return (ok: false, error: err, track: null);
    }

    final track = await scanner!.indexSingleFile(
      fetchRes.file!,
      sourceType: TrackSourceType.guestSession,
    );
    if (track == null) {
      const err = 'Downloaded file could not be indexed.';
      database.updateWishListStatus(
        id,
        status: WishListStatus.failed,
        errorMessage: err,
      );
      _snapshot = _snapshot.copyWith(wishList: database.listWishList());
      notifyListeners();
      _events.add('queue_updated');
      return (ok: false, error: err, track: null);
    }

    database.updateWishListStatus(
      id,
      status: WishListStatus.queued,
      resolvedTrackId: track.id,
    );
    _snapshot = _snapshot.copyWith(wishList: database.listWishList());
    libraryVersionNotifier.value++;
    await enqueueTrack(
      track: track,
      guestId: item.guestId,
      guestName: item.guestName,
      bypassCooldown: true,
      bypassLimits: true,
    );
    final label = (selectedTitle != null && selectedTitle.trim().isNotEmpty)
        ? selectedTitle.trim()
        : track.title;
    noticeNotifier.value = 'Fetched & queued "$label"';
    notifyListeners();
    _events.add('queue_updated');
    return (ok: true, error: null, track: track);
  }

  void rejectWishListItem(int id) {
    database.deleteWishListItem(id);
    _snapshot = _snapshot.copyWith(wishList: database.listWishList());
    notifyListeners();
    _events.add('queue_updated');
  }

  void setReactionsEnabled(bool enabled) {
    database.setSetting('reactions_enabled', enabled.toString());
    _snapshot = _snapshot.copyWith(reactionsEnabled: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void setPhotoWallEnabled(bool enabled) {
    database.setSetting('photo_wall_enabled', enabled.toString());
    _snapshot = _snapshot.copyWith(photoWallEnabled: enabled);
    notifyListeners();
    _events.add('state_sync');
  }

  void emitStageReaction(StageReactionEvent event) {
    reactionNotifier.value = event;
    _reactionClearTimer?.cancel();
    _reactionClearTimer = Timer(const Duration(milliseconds: 4500), () {
      if (reactionNotifier.value?.timestampMs == event.timestampMs) {
        reactionNotifier.value = null;
      }
    });
  }

  PartyPhoto addPartyPhoto({
    required String filePath,
    required String caption,
    required String guestId,
    required String guestName,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final photo = PartyPhoto(
      id: 'ph_${now}_${guestId.hashCode.abs().toRadixString(36)}',
      filePath: filePath,
      caption: caption.trim().length > 100
          ? caption.trim().substring(0, 100)
          : caption.trim(),
      guestId: guestId,
      guestName: guestName.trim().isEmpty ? 'Guest' : guestName.trim(),
      approved: !_snapshot.requireUploadApproval,
      createdAtMs: now,
    );
    database.insertPartyPhoto(photo);
    _snapshot = _snapshot.copyWith(partyPhotos: database.listPartyPhotos());
    notifyListeners();
    _events.add('state_sync');
    return photo;
  }

  void approvePartyPhoto(String id) {
    database.approvePartyPhoto(id);
    _snapshot = _snapshot.copyWith(partyPhotos: database.listPartyPhotos());
    notifyListeners();
    _events.add('state_sync');
  }

  void deletePartyPhoto(String id) {
    final existing = database.getPartyPhotoById(id);
    if (existing != null) {
      try {
        final f = File(existing.filePath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    database.deletePartyPhoto(id);
    _snapshot = _snapshot.copyWith(partyPhotos: database.listPartyPhotos());
    notifyListeners();
    _events.add('state_sync');
  }

  Future<bool> playSoundboardJingle(
    SoundboardJingleId id, {
    bool brieflyDuck = true,
  }) async {
    if (soundboardEngine == null) return false;
    try {
      final file = await soundboardEngine!.ensureJingleFile(id);
      if (brieflyDuck && _snapshot.isPlaying) {
        if (!_snapshot.isSpeechDucked) {
          _jingleAutoDucked = true;
          setSpeechDucked(true, rampMs: 100);
          await Future<void>.delayed(const Duration(milliseconds: 90));
        }
        if (_jingleAutoDucked) {
          _jingleDuckTimer?.cancel();
          _jingleDuckTimer = Timer(const Duration(milliseconds: 2100), () {
            _jingleAutoDucked = false;
            if (_snapshot.isSpeechDucked && !_announcementAutoDucked) {
              setSpeechDucked(false, rampMs: 360);
            }
          });
        }
      }
      return await audioEngine.playOneShotFile(file.path, volume: 1.25);
    } catch (_) {
      return false;
    }
  }

  void clearStageAnnouncement() {
    _announcementTimer?.cancel();
    _announcementTimer = null;
    final hadAnnouncement = _snapshot.activeStageAnnouncement != null;
    if (_announcementAutoDucked) {
      _announcementAutoDucked = false;
      if (_snapshot.isSpeechDucked) {
        setSpeechDucked(false);
      }
    }
    if (hadAnnouncement) {
      _snapshot = _snapshot.copyWith(clearActiveStageAnnouncement: true);
      notifyListeners();
      _events.add('state_sync');
    }
  }

  void setBlendDuration(double seconds) {
    final s = seconds.clamp(2.0, 16.0);
    database.setSetting('blend_sec', s.toStringAsFixed(1));
    _snapshot = _snapshot.copyWith(blendDurationSec: s);
    _recomputeSilenceAndPlans();
    notifyListeners();
  }

  void setSilenceCutEnabled(bool enabled) {
    database.setSetting('silence_cut_enabled', enabled.toString());
    _snapshot = _snapshot.copyWith(silenceCutEnabled: enabled);
    _skippedSilenceStarts.clear();
    _recomputeSilenceAndPlans();
    notifyListeners();
  }

  void setSilenceMinDurationSec(double seconds) {
    final s = seconds.clamp(0.5, 10.0);
    database.setSetting('silence_min_sec', s.toStringAsFixed(1));
    _snapshot = _snapshot.copyWith(silenceMinDurationSec: s);
    _skippedSilenceStarts.clear();
    _recomputeSilenceAndPlans();
    notifyListeners();
  }

  void setSilenceThresholdDb(double db) {
    final clamped = db.clamp(-75.0, -20.0);
    database.setSetting('silence_threshold_db', clamped.toStringAsFixed(0));
    _snapshot = _snapshot.copyWith(silenceThresholdDb: clamped);
    _skippedSilenceStarts.clear();
    _recomputeSilenceAndPlans();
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
    if (_autoDjFollowingPreviewTrack != null &&
        removed.contains(_autoDjFollowingPreviewTrack!.id)) {
      _autoDjFollowingPreviewTrack = null;
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _persistSessionQueue();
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
    _persistSessionQueue();
    _persistSessionPlayback(force: true);
    unawaited(WindowControls.setKeepAwake(false));
    _autoDjPreviewTrack = null;
    _autoDjFollowingPreviewTrack = null;
    _currentSilenceProfile = null;
    _nextSilenceProfile = null;
    _skippedSilenceStarts.clear();
    _currentRequestedByGuestId = null;
    _incomingRequestedBy = null;
    _incomingRequestedByGuestId = null;
    _skipVoterIds.clear();
    _backHistory.clear();
    _clearPreload();
    _snapshot = _snapshot.copyWith(
      clearCurrentTrack: true,
      canSkipBack: false,
      clearPreviousTrack: true,
      clearNextTrack: true,
      clearFollowingTrack: true,
      clearCurrentLyrics: true,
      clearIncomingLyrics: true,
      clearCurrentAnalysis: true,
      clearNextAnalysis: true,
      clearFollowingAnalysis: true,
      clearBlendoverPlan: true,
      clearFollowingBlendoverPlan: true,
      currentSilenceSpans: const [],
      isPlaying: false,
      isBlending: false,
      blendProgress: 0.0,
      currentSkipVoteCount: 0,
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
    _recomputeSilenceAndPlans();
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
      _autoDjFollowingPreviewTrack = null;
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
    _autoDjFollowingPreviewTrack = null;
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
    List<Track> rawPool;
    final moodId = _snapshot.activePartyMoodId;
    PartyMood? activeMood;
    if (moodId != null) {
      for (final m in _snapshot.partyMoods) {
        if (m.id == moodId) {
          activeMood = m;
          break;
        }
      }
    }

    if (activeMood != null) {
      rawPool = database.getTracksForMood(
        activeMood,
        limit: 10000,
        excludeHiddenDuplicates: _snapshot.autoFilterDuplicates,
        exclusions: _snapshot.exclusions,
      );
    } else {
      final pref = _snapshot.autoDjPreferredGenre;
      if (pref != null && pref.trim().isNotEmpty) {
        final genreTracks = database.getAllTracks(
          genre: pref,
          limit: 10000,
          excludeHiddenDuplicates: _snapshot.autoFilterDuplicates,
          exclusions: _snapshot.exclusions,
        );
        rawPool = genreTracks.isNotEmpty
            ? genreTracks
            : database.getAllTracks(
                limit: 10000,
                excludeHiddenDuplicates: _snapshot.autoFilterDuplicates,
                exclusions: _snapshot.exclusions,
              );
      } else {
        rawPool = database.getAllTracks(
          limit: 10000,
          excludeHiddenDuplicates: _snapshot.autoFilterDuplicates,
          exclusions: _snapshot.exclusions,
        );
      }
    }

    final maxDurMs = _snapshot.maxTrackDurationMinutes * 60000;
    if (maxDurMs > 0 && rawPool.isNotEmpty) {
      final bounded = rawPool
          .where((t) => t.durationMs <= 0 || t.durationMs <= maxDurMs)
          .toList();
      if (bounded.isNotEmpty) {
        return bounded;
      }
    }
    return rawPool;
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
      if (_autoDjFollowingPreviewTrack?.id == fromTrackId) {
        _autoDjFollowingPreviewTrack = newTrack;
      }
      if (_preloadedTrack?.id == fromTrackId) {
        _preloadedTrack = null;
        _preloadedSlot = null;
        _preloadedDurationMs = 0;
      }
    }
    _snapshot = _snapshot.copyWith(queue: queueEngine.entries);
    _persistSessionQueue();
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
    _hostPinVersion++;
    if (cleaned.isEmpty) {
      _hostPinHash = null;
      database.setSetting('host_pin', '');
      _snapshot = _snapshot.copyWith(
        hostPinEnabled: false,
        hostPinUnlocked: true,
      );
    } else {
      final hashed = hashPinForStorage(cleaned);
      _hostPinHash = hashed;
      database.setSetting('host_pin', hashed);
      _snapshot = _snapshot.copyWith(
        hostPinEnabled: true,
        hostPinUnlocked: false,
      );
    }
    notifyListeners();
  }

  /// Verifies [candidate] against the configured salted Host PIN hash
  /// using a constant-time comparison without altering local unlock state.
  bool verifyHostPin(String candidate) =>
      _hostPinHash != null &&
      _hostPinHash!.isNotEmpty &&
      _verifyPinAgainstHash(candidate, _hostPinHash!);

  bool unlockHostPin(String candidate) {
    if (_hostPinHash == null || verifyHostPin(candidate)) {
      _snapshot = _snapshot.copyWith(hostPinUnlocked: true);
      notifyListeners();
      return true;
    }
    return false;
  }

  void lockHostPin() {
    if (_hostPinHash == null) return;
    _snapshot = _snapshot.copyWith(hostPinUnlocked: false);
    notifyListeners();
  }

  /// Crossfades immediately back to the previous track while keeping the queue intact
  /// (the interrupted current track is placed at slot #1 so nothing is lost).
  Future<void> blendPrevious() async {
    if (_transitionActive || _swappingDeck || _backHistory.isEmpty) return;

    while (_backHistory.isNotEmpty) {
      final prev = _backHistory.removeLast();
      if (!AudioFileValidator.isPlayableAudioFile(File(prev.track.filePath))) {
        continue;
      }

      final current = _snapshot.currentTrack;
      if (current != null) {
        queueEngine.insertNext(
          track: current,
          guestId: _currentRequestedByGuestId ?? 'kiosk',
          guestName: _snapshot.currentRequestedBy ?? 'Kiosk',
        );
        _persistSessionQueue();
        _snapshot = _snapshot.copyWith(
          queue: queueEngine.entries,
          canSkipBack: _backHistory.isNotEmpty,
        );
        _events.add('queue_updated');

        final started = await _blendIntoTrack(
          prev.track,
          requestedBy: prev.requestedBy,
          requestedByGuestId: prev.requestedByGuestId,
          isManualSkip: true,
          forceStandardCrossfade: true,
          recordBackHistory: false,
        );
        if (started) return;
      } else {
        await playTrackNow(
          prev.track,
          requestedBy: prev.requestedBy,
          requestedByGuestId: prev.requestedByGuestId,
        );
        _snapshot = _snapshot.copyWith(canSkipBack: _backHistory.isNotEmpty);
        notifyListeners();
        return;
      }
    }

    _snapshot = _snapshot.copyWith(canSkipBack: _backHistory.isNotEmpty);
    notifyListeners();
  }

  /// Manually skips or blends to the next queued (or Auto-DJ) track.
  Future<void> blendNext({bool manualSkip = true}) async {
    if (_transitionActive || _swappingDeck) return;

    var skippedCurrent = false;
    for (var attempt = 0; attempt < 5; attempt++) {
      QueueEntry? nextEntry;
      if (queueEngine.entries.isEmpty &&
          _snapshot.autoDjEnabled &&
          _autoDjPreviewTrack != null &&
          _autoDjPreviewTrack!.id != _snapshot.currentTrack?.id) {
        final preview = _autoDjPreviewTrack!;
        _autoDjPreviewTrack = _autoDjFollowingPreviewTrack;
        _autoDjFollowingPreviewTrack = null;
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
            clearFollowingTrack: true,
            clearCurrentAnalysis: true,
            clearNextAnalysis: true,
            clearFollowingAnalysis: true,
            clearBlendoverPlan: true,
            clearFollowingBlendoverPlan: true,
            currentSilenceSpans: const [],
            isPlaying: false,
            positionMs: 0,
            durationMs: 0,
            currentSkipVoteCount: 0,
            queue: queueEngine.entries,
          );
          _skipVoterIds.clear();
          positionNotifier.value = 0;
          blendProgressNotifier.value = 0.0;
          _persistSessionQueue();
          _persistSessionPlayback(force: true);
          unawaited(WindowControls.setKeepAwake(false));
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
      _persistSessionQueue();
      _events.add('queue_updated');

      final requestedBy = nextEntry.isAutoDj ? 'Auto-DJ' : nextEntry.guestName;
      final requestedByGuestId = nextEntry.isAutoDj ? null : nextEntry.guestId;
      if (_snapshot.currentTrack == null) {
        await playTrackNow(
          nextEntry.track,
          requestedBy: requestedBy,
          requestedByGuestId: requestedByGuestId,
          dedication: nextEntry.dedication,
        );
        if (_snapshot.currentTrack != null) return;
      } else {
        final started = await _blendIntoTrack(
          nextEntry.track,
          requestedBy: requestedBy,
          requestedByGuestId: requestedByGuestId,
          dedication: nextEntry.dedication,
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
    String? dedication,
    bool isManualSkip = false,
    bool forceStandardCrossfade = false,
    bool recordBackHistory = true,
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
        final playPath = await _resolvePlaybackPath(incoming);
        loadedDurationMs = await audioEngine.loadDeck(
          incomingSlot,
          playPath,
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
        : database.getTrackAnalysis(incoming.id, incoming.fileMtimeMs);
    final incomingSilence = SilenceDetector.analyze(
      incomingAnalysis,
      durationMs: loadedDurationMs,
      enabled: _snapshot.silenceCutEnabled,
      thresholdDb: _snapshot.silenceThresholdDb,
      minDurationMs: (_snapshot.silenceMinDurationSec * 1000).round(),
    );
    final startCueMs =
        math.max(incoming.fadeInCueMs, incomingSilence.effectiveStartMs);

    final outStartPosMs = audioEngine.getDeckPositionMs(outgoingSlot);
    final plan = BlendoverCurve.computeBeatAwarePlan(
      outgoingDurationMs: _snapshot.durationMs,
      baseBlendMs: baseBlendMs,
      beatDetectionEnabled:
          !forceStandardCrossfade && _snapshot.beatDetectionEnabled,
      fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
      effectiveOutgoingEndMs: _currentSilenceProfile?.effectiveEndMs,
      effectiveIncomingStartMs: incomingSilence.effectiveStartMs,
      outgoingAnalysis: _snapshot.currentAnalysis,
      incomingAnalysis: incomingAnalysis,
    );
    if (forceStandardCrossfade) {
      final remainingMs = math.max(500, _snapshot.durationMs - outStartPosMs);
      final maxInFadeMs = math.max(500, (loadedDurationMs * 0.45).round());
      _activeBlendDurationMs = math.max(
        500,
        math.min(baseBlendMs, math.min(remainingMs, maxInFadeMs)),
      );
    } else {
      _activeBlendDurationMs = isManualSkip
          ? math.max(500, math.min(plan.blendDurationMs, baseBlendMs))
          : math.max(500, plan.blendDurationMs);
    }
    final prevTrack = _snapshot.currentTrack;
    final prevAnalysis = _snapshot.currentAnalysis;
    final prevDur = _snapshot.durationMs;
    final prevBlendMs = _activeBlendDurationMs;
    final prevEndPos = prevDur > 0
        ? math.min(prevDur, outStartPosMs + prevBlendMs)
        : outStartPosMs + prevBlendMs;
    final prevEndOffsetInCurrentMs = startCueMs + prevBlendMs;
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
      startAtMs: startCueMs,
    );

    _transitionActive = true;
    _transitionStartedAt = DateTime.now();
    _skipVoterIds.clear();
    _skippedSilenceStarts.clear();

    queueEngine.markTrackPlayed(incoming.id);
    database.recordPlayHistory(trackId: incoming.id, guestName: requestedBy);
    _incomingLyrics = await lyricsResolver.resolve(
      incoming,
      allowOnlineLookup: _snapshot.onlineLyricsEnabled,
      actualDurationMs: loadedDurationMs,
    );

    // Switch Now Playing, lyrics, and timeline immediately to the new song at crossfade start.
    if (recordBackHistory &&
        prevTrack != null &&
        prevTrack.id != incoming.id) {
      if (_backHistory.isEmpty || _backHistory.last.track.id != prevTrack.id) {
        _backHistory.add((
          track: prevTrack,
          requestedBy: _snapshot.currentRequestedBy ?? 'Kiosk',
          requestedByGuestId: _currentRequestedByGuestId,
        ));
        if (_backHistory.length > 20) {
          _backHistory.removeAt(0);
        }
      }
    }
    _currentRequestedByGuestId = requestedByGuestId;
    _incomingRequestedByGuestId = null;
    if (_autoDjPreviewTrack?.id == incoming.id) {
      _autoDjPreviewTrack = _autoDjFollowingPreviewTrack;
      _autoDjFollowingPreviewTrack = null;
    } else if (_autoDjFollowingPreviewTrack?.id == incoming.id) {
      _autoDjFollowingPreviewTrack = null;
    }

    final promotedFollowingAnalysis = _snapshot.followingAnalysis;
    final nextPreviewTrack = queueEngine.entries.isNotEmpty
        ? queueEngine.entries.first.track
        : _autoDjPreviewTrack;
    final promotedNextAnalysis =
        (nextPreviewTrack != null &&
                promotedFollowingAnalysis?.trackId == nextPreviewTrack.id)
            ? promotedFollowingAnalysis
            : null;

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
      positionMs: startCueMs,
      durationMs: loadedDurationMs,
      isPlaying: true,
      isBlending: true,
      blendProgress: 0.0,
      currentDedication: (dedication != null && dedication.trim().isNotEmpty)
          ? dedication.trim()
          : null,
      clearCurrentDedication: dedication == null || dedication.trim().isEmpty,
      currentLyrics: _incomingLyrics,
      clearIncomingLyrics: true,
      currentAnalysis: incomingAnalysis,
      clearCurrentAnalysis: incomingAnalysis == null,
      nextAnalysis: promotedNextAnalysis,
      clearNextAnalysis: promotedNextAnalysis == null,
      clearFollowingAnalysis: true,
      clearFollowingBlendoverPlan: true,
      blendoverPlan: plan,
      queue: queueEngine.entries,
    );
    _preloadedSlot = null;
    _preloadedTrack = null;
    _preloadedDurationMs = 0;
    _incomingLyrics = null;
    _preloadingNext = false;

    _loadLyricsOffsetForTrack(incoming.id);
    _snapshot = _snapshot.copyWith(canSkipBack: _backHistory.isNotEmpty);
    positionNotifier.value = startCueMs;
    blendProgressNotifier.value = 0.0;
    _persistSessionQueue();
    _persistSessionPlayback(force: true);
    unawaited(WindowControls.setKeepAwake(true));
    _syncNextTrackPreview(notify: false);
    _recomputeSilenceAndPlans();
    notifyListeners();
    _events.add('track_changed');
    _events.add('transition_started');
    _prefetchUpcomingArtwork();
    unawaited(_ensureAnalysisForCurrentAndNext());
    return true;
  }

  void _onTick() {
    if (_swappingDeck ||
        _snapshot.karaokeProcessing ||
        !_snapshot.isPlaying ||
        _snapshot.currentTrack == null) {
      return;
    }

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

      final outPre = _preGainForTrack(_snapshot.previousTrack);
      final inPre = _preGainForTrack(_snapshot.currentTrack);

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

    // Skip internal silent gaps longer than the configured threshold.
    if (_snapshot.silenceCutEnabled && _currentSilenceProfile != null) {
      for (final span in _currentSilenceProfile!.midSkips) {
        if (!_skippedSilenceStarts.contains(span.startMs) &&
            posMs >= span.startMs + 300 &&
            posMs < span.endMs - 250) {
          _skippedSilenceStarts.add(span.startMs);
          final targetMs = span.endMs - 200;
          _snapshot = _snapshot.copyWith(positionMs: targetMs);
          positionNotifier.value = targetMs;
          unawaited(audioEngine.seekDeck(_snapshot.activeDeck, targetMs));
          return;
        }
      }
    }

    // Normal playback tick (updates lightweight ValueNotifier without full shell rebuild)
    _snapshot = _snapshot.copyWith(positionMs: posMs);
    positionNotifier.value = posMs;
    _persistSessionPlayback();

    final plan = _snapshot.blendoverPlan ??
        BlendoverCurve.computeBeatAwarePlan(
          outgoingDurationMs: durMs,
          baseBlendMs: (_snapshot.blendDurationSec * 1000).round(),
          beatDetectionEnabled: _snapshot.beatDetectionEnabled,
          fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
          effectiveOutgoingEndMs: _currentSilenceProfile?.effectiveEndMs,
          effectiveIncomingStartMs: _nextSilenceProfile?.effectiveStartMs,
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
        final playPath = await _resolvePlaybackPath(next);
        final dur = await audioEngine.loadDeck(targetSlot, playPath);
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

  bool _isShortLookaheadActive() {
    final curDur = _snapshot.durationMs > 0
        ? _snapshot.durationMs
        : (_snapshot.currentAnalysis?.durationMs ??
            _snapshot.currentTrack?.durationMs ??
            0);
    final nextDur = (_snapshot.nextAnalysis?.durationMs ?? 0) > 0
        ? _snapshot.nextAnalysis!.durationMs
        : (_snapshot.nextTrack?.durationMs ?? 0);
    final curShort = curDur > 0 && curDur < shortTrackThresholdMs;
    final nextShort = nextDur > 0 && nextDur < shortTrackThresholdMs;
    return curShort || nextShort;
  }

  Track? _pickOrReuseFollowingAutoDj({
    required Set<String?> excludeIds,
  }) {
    if (!_snapshot.autoDjEnabled) {
      _autoDjFollowingPreviewTrack = null;
      return null;
    }
    final existing = _autoDjFollowingPreviewTrack;
    if (existing != null &&
        !excludeIds.contains(existing.id) &&
        AudioFileValidator.isPlayableAudioFile(File(existing.filePath))) {
      return existing;
    }
    final pool = _getAutoDjLibraryPool()
        .where((t) => !excludeIds.contains(t.id))
        .toList();
    if (pool.isEmpty) {
      _autoDjFollowingPreviewTrack = null;
      return null;
    }
    final pick = queueEngine.pickAutoDjTrack(
      library: pool,
      preferredGenre: _snapshot.autoDjPreferredGenre,
    );
    _autoDjFollowingPreviewTrack = pick;
    return pick;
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
    final curDur = _snapshot.durationMs > 0
        ? _snapshot.durationMs
        : (_snapshot.currentAnalysis?.durationMs ??
            _snapshot.currentTrack?.durationMs ??
            0);
    final nextDur = (changedNextId ? 0 : (_snapshot.nextAnalysis?.durationMs ?? 0)) >
            0
        ? _snapshot.nextAnalysis!.durationMs
        : (next?.durationMs ?? 0);
    final wantFollowing = next != null &&
        ((curDur > 0 && curDur < shortTrackThresholdMs) ||
            (nextDur > 0 && nextDur < shortTrackThresholdMs));

    Track? following;
    if (wantFollowing) {
      if (queueEngine.entries.length >= 2) {
        following = queueEngine.entries[1].track;
        _autoDjFollowingPreviewTrack = null;
      } else {
        following = _pickOrReuseFollowingAutoDj(
          excludeIds: {_snapshot.currentTrack?.id, next.id},
        );
      }
    } else {
      _autoDjFollowingPreviewTrack = null;
    }
    final changedFollowingId = _snapshot.followingTrack?.id != following?.id;

    _snapshot = _snapshot.copyWith(
      nextTrack: next,
      clearNextTrack: next == null,
      clearNextAnalysis: changedNextId,
      followingTrack: following,
      clearFollowingTrack: following == null,
      clearFollowingAnalysis: changedFollowingId,
      clearFollowingBlendoverPlan: changedFollowingId || following == null,
    );
    _recomputeSilenceAndPlans();
    if (notify) {
      notifyListeners();
    }
  }

  void _recomputeSilenceAndPlans() {
    if (_snapshot.currentTrack == null || _snapshot.durationMs <= 0) {
      _currentSilenceProfile = null;
      _nextSilenceProfile = null;
      _snapshot = _snapshot.copyWith(
        clearBlendoverPlan: true,
        clearFollowingBlendoverPlan: true,
        currentSilenceSpans: const [],
      );
      return;
    }

    final minSilenceMs = (_snapshot.silenceMinDurationSec * 1000).round();
    final baseBlendMs = (_snapshot.blendDurationSec * 1000).round();

    _currentSilenceProfile = SilenceDetector.analyze(
      _snapshot.currentAnalysis,
      durationMs: _snapshot.durationMs,
      enabled: _snapshot.silenceCutEnabled,
      thresholdDb: _snapshot.silenceThresholdDb,
      minDurationMs: minSilenceMs,
    );

    final nextDur = (_snapshot.nextAnalysis?.durationMs ?? 0) > 0
        ? _snapshot.nextAnalysis!.durationMs
        : (_snapshot.nextTrack?.durationMs ?? 0);
    _nextSilenceProfile = _snapshot.nextTrack != null
        ? SilenceDetector.analyze(
            _snapshot.nextAnalysis,
            durationMs: nextDur,
            enabled: _snapshot.silenceCutEnabled,
            thresholdDb: _snapshot.silenceThresholdDb,
            minDurationMs: minSilenceMs,
          )
        : null;

    final plan = BlendoverCurve.computeBeatAwarePlan(
      outgoingDurationMs: _snapshot.durationMs,
      baseBlendMs: baseBlendMs,
      beatDetectionEnabled: _snapshot.beatDetectionEnabled,
      fadeOutCueMs: _snapshot.currentTrack?.fadeOutCueMs,
      effectiveOutgoingEndMs: _currentSilenceProfile?.effectiveEndMs,
      effectiveIncomingStartMs: _nextSilenceProfile?.effectiveStartMs,
      outgoingAnalysis: _snapshot.currentAnalysis,
      incomingAnalysis: _snapshot.nextAnalysis,
    );

    BlendoverPlan? followingPlan;
    if (_isShortLookaheadActive() &&
        _snapshot.nextTrack != null &&
        _snapshot.followingTrack != null &&
        nextDur > 0) {
      final followingDur = (_snapshot.followingAnalysis?.durationMs ?? 0) > 0
          ? _snapshot.followingAnalysis!.durationMs
          : _snapshot.followingTrack!.durationMs;
      final followingSilence = SilenceDetector.analyze(
        _snapshot.followingAnalysis,
        durationMs: followingDur,
        enabled: _snapshot.silenceCutEnabled,
        thresholdDb: _snapshot.silenceThresholdDb,
        minDurationMs: minSilenceMs,
      );
      followingPlan = BlendoverCurve.computeBeatAwarePlan(
        outgoingDurationMs: nextDur,
        baseBlendMs: baseBlendMs,
        beatDetectionEnabled: _snapshot.beatDetectionEnabled,
        fadeOutCueMs: _snapshot.nextTrack?.fadeOutCueMs,
        effectiveOutgoingEndMs: _nextSilenceProfile?.effectiveEndMs,
        effectiveIncomingStartMs: followingSilence.effectiveStartMs,
        outgoingAnalysis: _snapshot.nextAnalysis,
        incomingAnalysis: _snapshot.followingAnalysis,
      );
    }

    _snapshot = _snapshot.copyWith(
      blendoverPlan: plan,
      followingBlendoverPlan: followingPlan,
      clearFollowingBlendoverPlan: followingPlan == null,
      currentSilenceSpans: _currentSilenceProfile?.spans ?? const [],
    );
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
        final refreshed = database.getTrackById(current.id) ?? current;
        _snapshot = _snapshot.copyWith(
          currentTrack: refreshed,
          currentAnalysis: curRes,
        );
        if (!_transitionActive &&
            _snapshot.isPlaying &&
            audioEngine.isHandleValid(_snapshot.activeDeck)) {
          audioEngine.setDeckVolume(
            _snapshot.activeDeck,
            _preGainForTrack(refreshed),
          );
        }
        currentChanged = true;
        _recomputeSilenceAndPlans();
        // If playback is still sitting inside qualifying leading silence, jump past it.
        if (_snapshot.silenceCutEnabled &&
            !_transitionActive &&
            _currentSilenceProfile != null &&
            _currentSilenceProfile!.effectiveStartMs > 300) {
          final livePos = audioEngine.getDeckPositionMs(_snapshot.activeDeck);
          if (livePos < _currentSilenceProfile!.effectiveStartMs - 300) {
            final targetMs = _currentSilenceProfile!.effectiveStartMs;
            _snapshot = _snapshot.copyWith(positionMs: targetMs);
            positionNotifier.value = targetMs;
            unawaited(audioEngine.seekDeck(_snapshot.activeDeck, targetMs));
          }
        }
        notifyListeners();
      }
    }

    final isCurrentShort =
        currentDur > 0 && currentDur < shortTrackThresholdMs;

    // Phase 2: While the outgoing song is still crossfading out, defer next-song analysis
    // unless the active track is very short (< 30s) and needs immediate lookahead.
    if (_transitionActive && !isCurrentShort) {
      return;
    }

    // Phase 3: Compute the next song's waveform and crossfading plan.
    final latestNext = _snapshot.nextTrack;
    if (latestNext != null && _snapshot.nextAnalysis?.trackId != latestNext.id) {
      final nextRes = await trackAnalyzer.analyzeTrack(latestNext);
      if (gen != _analysisGen || _snapshot.nextTrack?.id != latestNext.id) {
        return;
      }
      if (nextRes != null) {
        _snapshot = _snapshot.copyWith(nextAnalysis: nextRes);
        _recomputeSilenceAndPlans();
        notifyListeners();
      } else if (currentChanged) {
        _recomputeSilenceAndPlans();
        notifyListeners();
      }
    } else if (currentChanged && current != null) {
      _recomputeSilenceAndPlans();
      notifyListeners();
    }

    // Phase 4: For very short songs (< 30s), pre-analyze the following track and compute
    // the next -> following crossfade plan in advance so it renders on the timeline.
    if (_isShortLookaheadActive()) {
      if (_snapshot.followingTrack == null) {
        _syncNextTrackPreview(notify: false);
      }
      final following = _snapshot.followingTrack;
      if (following != null &&
          _snapshot.followingAnalysis?.trackId != following.id) {
        final folRes = await trackAnalyzer.analyzeTrack(following);
        if (gen != _analysisGen || _snapshot.followingTrack?.id != following.id) {
          return;
        }
        if (folRes != null) {
          _snapshot = _snapshot.copyWith(followingAnalysis: folRes);
          _recomputeSilenceAndPlans();
          notifyListeners();
        }
      } else if (_snapshot.followingBlendoverPlan == null && following != null) {
        _recomputeSilenceAndPlans();
        notifyListeners();
      }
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
    _duckRampTimer?.cancel();
    _pauseFadeTimer?.cancel();
    _announcementTimer?.cancel();
    _jingleDuckTimer?.cancel();
    _persistSessionPlayback(force: true);
    _persistSessionQueue();
    unawaited(WindowControls.setKeepAwake(false));
    positionNotifier.dispose();
    blendProgressNotifier.dispose();
    lyricsOffsetNotifier.dispose();
    libraryVersionNotifier.dispose();
    noticeNotifier.dispose();
    _reactionClearTimer?.cancel();
    _jingleDuckTimer?.cancel();
    reactionNotifier.dispose();
    await _events.close();
    await audioEngine.dispose();
    super.dispose();
  }
}
