import '../../audio/blendover_curve.dart';
import '../../audio/silence_detector.dart';
import 'lyrics_data.dart';
import 'party_curation.dart';
import 'queue_entry.dart';
import 'track.dart';
import 'track_analysis.dart';

/// Active playback deck slot.
enum DeckSlot { deckA, deckB }

/// Built-in 60fps visualizer presets.
enum VisualizerPreset {
  studioSpectrum('Studio Spectrum'),
  oscilloscopeWave('Oscilloscope'),
  turntableHalo('Turntable Halo');

  const VisualizerPreset(this.label);
  final String label;
}

/// Curated click-to-cycle color palettes for all 3 visualizer presets.
enum VisualizerColorScheme {
  themeMatch('Theme Match'),
  studioVu('Studio VU'),
  warmTube('Warm Tube'),
  nordicIce('Nordic Ice'),
  emeraldTape('Emerald Tape'),
  monochrome('Monochrome');

  const VisualizerColorScheme(this.label);
  final String label;
}

/// Curated click-to-cycle color palettes for the multi-band waveform timeline.
enum WaveformColorScheme {
  studioBand('Studio 3-Band'),
  warmAnalog('Warm Analog'),
  arcticPulse('Arctic Pulse'),
  vinylSunset('Vinyl Sunset'),
  emeraldStudio('Emerald Studio'),
  monochrome('Monochrome');

  const WaveformColorScheme(this.label);
  final String label;
}

/// Immutable UI & server snapshot of the jukebox playback state.
class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.activeDeck = DeckSlot.deckA,
    this.currentTrack,
    this.currentRequestedBy,
    this.currentDedication,
    this.reactionsEnabled = true,
    this.photoWallEnabled = true,
    this.partyPhotos = const [],
    this.previousTrack,
    this.previousAnalysis,
    this.previousEndedAtPosMs = 0,
    this.previousEndOffsetInCurrentMs = 0,
    this.previousBlendDurationMs = 0,
    this.introAdaptiveCurve,
    this.nextTrack,
    this.followingTrack,
    this.positionMs = 0,
    this.durationMs = 0,
    this.isPlaying = false,
    this.isBlending = false,
    this.canSkipBack = false,
    this.blendProgress = 0.0,
    this.volume = 0.85,
    this.maxVolumeCeiling = 1.0,
    this.isSpeechDucked = false,
    this.preferredAudioDeviceName,
    this.wifiSsid = '',
    this.wifiPassword = '',
    this.wifiSecurity = 'WPA',
    this.activeStageAnnouncement,
    this.stageAnnouncementExpiresAtMs,
    this.blendDurationSec = 8.0,
    this.beatDetectionEnabled = true,
    this.silenceCutEnabled = true,
    this.silenceMinDurationSec = 2.0,
    this.silenceThresholdDb = -45.0,
    this.currentSilenceSpans = const [],
    this.eqSweepEnabled = true,
    this.loudnessEnhancerEnabled = false,
    this.loudnessNormEnabled = true,
    this.karaokeEnabled = false,
    this.karaokeProcessing = false,
    this.wishlistEnabled = true,
    this.wishlistAutoFetch = false,
    this.ytDlpPath = '',
    this.wishList = const [],
    this.autoDjEnabled = true,
    this.autoDjPreferredGenre,
    this.partyMoods = const [],
    this.activePartyMoodId,
    this.exclusions = const [],
    this.maxTrackDurationMinutes = 8,
    this.maxGuestQueueSize = 4,
    this.voteToSkipThreshold = 0,
    this.currentSkipVoteCount = 0,
    this.requireUploadApproval = false,
    this.pendingUploads = const [],
    this.partySessionStartedAtMs = 0,
    this.autoFilterDuplicates = false,
    this.replayCooldownMinutes = 120,
    this.onlineLyricsEnabled = true,
    this.alwaysFetchOnlineArtwork = false,
    this.strictCoverArtMatching = true,
    this.showQrInStageView = true,
    this.guestUploadsEnabled = true,
    this.activePreset = VisualizerPreset.studioSpectrum,
    this.activeColorScheme = VisualizerColorScheme.themeMatch,
    this.waveformColorScheme = WaveformColorScheme.studioBand,
    this.isStageMode = false,
    this.hostPinEnabled = false,
    this.hostPinUnlocked = true,
    this.currentLyrics,
    this.incomingLyrics,
    this.currentAnalysis,
    this.nextAnalysis,
    this.followingAnalysis,
    this.blendoverPlan,
    this.followingBlendoverPlan,
    this.queue = const [],
  });

  final DeckSlot activeDeck;
  final Track? currentTrack;
  final String? currentRequestedBy;
  final String? currentDedication;
  final bool reactionsEnabled;
  final bool photoWallEnabled;
  final List<PartyPhoto> partyPhotos;
  final Track? previousTrack;
  final TrackAnalysis? previousAnalysis;
  final int previousEndedAtPosMs;
  final int previousEndOffsetInCurrentMs;
  final int previousBlendDurationMs;
  final List<double>? introAdaptiveCurve;
  final Track? nextTrack;
  final Track? followingTrack;
  final int positionMs;
  final int durationMs;
  final bool isPlaying;
  final bool isBlending;
  final bool canSkipBack;
  final double blendProgress;
  final double volume;
  final double maxVolumeCeiling;
  final bool isSpeechDucked;
  final String? preferredAudioDeviceName;
  final String wifiSsid;
  final String wifiPassword;
  final String wifiSecurity;
  final String? activeStageAnnouncement;
  final int? stageAnnouncementExpiresAtMs;
  final double blendDurationSec;
  final bool beatDetectionEnabled;
  final bool silenceCutEnabled;
  final double silenceMinDurationSec;
  final double silenceThresholdDb;
  final List<SilenceSpan> currentSilenceSpans;
  final bool eqSweepEnabled;
  final bool loudnessEnhancerEnabled;
  final bool loudnessNormEnabled;
  final bool karaokeEnabled;
  final bool karaokeProcessing;
  final bool wishlistEnabled;
  final bool wishlistAutoFetch;
  final String ytDlpPath;
  final List<WishListItem> wishList;
  final bool autoDjEnabled;
  final String? autoDjPreferredGenre;
  final List<PartyMood> partyMoods;
  final String? activePartyMoodId;
  final List<ExclusionRule> exclusions;
  final int maxTrackDurationMinutes;
  final int maxGuestQueueSize;
  final int voteToSkipThreshold;
  final int currentSkipVoteCount;
  final bool requireUploadApproval;
  final List<PendingGuestUpload> pendingUploads;
  final int partySessionStartedAtMs;
  final bool autoFilterDuplicates;
  final int replayCooldownMinutes;
  final bool onlineLyricsEnabled;
  final bool alwaysFetchOnlineArtwork;
  final bool strictCoverArtMatching;
  final bool showQrInStageView;
  final bool guestUploadsEnabled;
  final VisualizerPreset activePreset;
  final VisualizerColorScheme activeColorScheme;
  final WaveformColorScheme waveformColorScheme;
  final bool isStageMode;
  final bool hostPinEnabled;
  final bool hostPinUnlocked;
  final LyricsData? currentLyrics;
  final LyricsData? incomingLyrics;
  final TrackAnalysis? currentAnalysis;
  final TrackAnalysis? nextAnalysis;
  final TrackAnalysis? followingAnalysis;
  final BlendoverPlan? blendoverPlan;
  final BlendoverPlan? followingBlendoverPlan;
  final List<QueueEntry> queue;

  bool get canHostControl => !hostPinEnabled || hostPinUnlocked;

  PlaybackSnapshot copyWith({
    DeckSlot? activeDeck,
    Track? currentTrack,
    bool clearCurrentTrack = false,
    String? currentRequestedBy,
    String? currentDedication,
    bool clearCurrentDedication = false,
    bool? reactionsEnabled,
    bool? photoWallEnabled,
    List<PartyPhoto>? partyPhotos,
    Track? previousTrack,
    TrackAnalysis? previousAnalysis,
    int? previousEndedAtPosMs,
    int? previousEndOffsetInCurrentMs,
    int? previousBlendDurationMs,
    List<double>? introAdaptiveCurve,
    bool clearPreviousTrack = false,
    Track? nextTrack,
    bool clearNextTrack = false,
    Track? followingTrack,
    bool clearFollowingTrack = false,
    int? positionMs,
    int? durationMs,
    bool? isPlaying,
    bool? isBlending,
    bool? canSkipBack,
    double? blendProgress,
    double? volume,
    double? maxVolumeCeiling,
    bool? isSpeechDucked,
    String? preferredAudioDeviceName,
    bool clearPreferredAudioDeviceName = false,
    String? wifiSsid,
    String? wifiPassword,
    String? wifiSecurity,
    String? activeStageAnnouncement,
    bool clearActiveStageAnnouncement = false,
    int? stageAnnouncementExpiresAtMs,
    bool clearStageAnnouncementExpiry = false,
    double? blendDurationSec,
    bool? beatDetectionEnabled,
    bool? silenceCutEnabled,
    double? silenceMinDurationSec,
    double? silenceThresholdDb,
    List<SilenceSpan>? currentSilenceSpans,
    bool? eqSweepEnabled,
    bool? loudnessEnhancerEnabled,
    bool? loudnessNormEnabled,
    bool? karaokeEnabled,
    bool? karaokeProcessing,
    bool? wishlistEnabled,
    bool? wishlistAutoFetch,
    String? ytDlpPath,
    List<WishListItem>? wishList,
    bool? autoDjEnabled,
    String? autoDjPreferredGenre,
    bool clearAutoDjPreferredGenre = false,
    List<PartyMood>? partyMoods,
    String? activePartyMoodId,
    bool clearActivePartyMoodId = false,
    List<ExclusionRule>? exclusions,
    int? maxTrackDurationMinutes,
    int? maxGuestQueueSize,
    int? voteToSkipThreshold,
    int? currentSkipVoteCount,
    bool? requireUploadApproval,
    List<PendingGuestUpload>? pendingUploads,
    int? partySessionStartedAtMs,
    bool? autoFilterDuplicates,
    int? replayCooldownMinutes,
    bool? onlineLyricsEnabled,
    bool? alwaysFetchOnlineArtwork,
    bool? strictCoverArtMatching,
    bool? showQrInStageView,
    bool? guestUploadsEnabled,
    VisualizerPreset? activePreset,
    VisualizerColorScheme? activeColorScheme,
    WaveformColorScheme? waveformColorScheme,
    bool? isStageMode,
    bool? hostPinEnabled,
    bool? hostPinUnlocked,
    LyricsData? currentLyrics,
    bool clearCurrentLyrics = false,
    LyricsData? incomingLyrics,
    bool clearIncomingLyrics = false,
    TrackAnalysis? currentAnalysis,
    bool clearCurrentAnalysis = false,
    TrackAnalysis? nextAnalysis,
    bool clearNextAnalysis = false,
    TrackAnalysis? followingAnalysis,
    bool clearFollowingAnalysis = false,
    BlendoverPlan? blendoverPlan,
    bool clearBlendoverPlan = false,
    BlendoverPlan? followingBlendoverPlan,
    bool clearFollowingBlendoverPlan = false,
    List<QueueEntry>? queue,
  }) {
    return PlaybackSnapshot(
      activeDeck: activeDeck ?? this.activeDeck,
      currentTrack:
          clearCurrentTrack ? null : (currentTrack ?? this.currentTrack),
      currentRequestedBy: clearCurrentTrack
          ? null
          : (currentRequestedBy ?? this.currentRequestedBy),
      currentDedication: (clearCurrentTrack || clearCurrentDedication)
          ? null
          : (currentDedication ?? this.currentDedication),
      reactionsEnabled: reactionsEnabled ?? this.reactionsEnabled,
      photoWallEnabled: photoWallEnabled ?? this.photoWallEnabled,
      partyPhotos: partyPhotos ?? this.partyPhotos,
      previousTrack: clearPreviousTrack
          ? null
          : (previousTrack ?? this.previousTrack),
      previousAnalysis: clearPreviousTrack
          ? null
          : (previousAnalysis ?? this.previousAnalysis),
      previousEndedAtPosMs: clearPreviousTrack
          ? 0
          : (previousEndedAtPosMs ?? this.previousEndedAtPosMs),
      previousEndOffsetInCurrentMs: clearPreviousTrack
          ? 0
          : (previousEndOffsetInCurrentMs ?? this.previousEndOffsetInCurrentMs),
      previousBlendDurationMs: clearPreviousTrack
          ? 0
          : (previousBlendDurationMs ?? this.previousBlendDurationMs),
      introAdaptiveCurve: clearPreviousTrack
          ? null
          : (introAdaptiveCurve ?? this.introAdaptiveCurve),
      nextTrack: clearNextTrack ? null : (nextTrack ?? this.nextTrack),
      followingTrack: clearFollowingTrack
          ? null
          : (followingTrack ?? this.followingTrack),
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      isPlaying: isPlaying ?? this.isPlaying,
      isBlending: isBlending ?? this.isBlending,
      canSkipBack: canSkipBack ?? this.canSkipBack,
      blendProgress: blendProgress ?? this.blendProgress,
      volume: volume ?? this.volume,
      maxVolumeCeiling: maxVolumeCeiling ?? this.maxVolumeCeiling,
      isSpeechDucked: isSpeechDucked ?? this.isSpeechDucked,
      preferredAudioDeviceName: clearPreferredAudioDeviceName
          ? null
          : (preferredAudioDeviceName ?? this.preferredAudioDeviceName),
      wifiSsid: wifiSsid ?? this.wifiSsid,
      wifiPassword: wifiPassword ?? this.wifiPassword,
      wifiSecurity: wifiSecurity ?? this.wifiSecurity,
      activeStageAnnouncement: clearActiveStageAnnouncement
          ? null
          : (activeStageAnnouncement ?? this.activeStageAnnouncement),
      stageAnnouncementExpiresAtMs:
          (clearActiveStageAnnouncement || clearStageAnnouncementExpiry)
              ? null
              : (stageAnnouncementExpiresAtMs ??
                  this.stageAnnouncementExpiresAtMs),
      blendDurationSec: blendDurationSec ?? this.blendDurationSec,
      beatDetectionEnabled: beatDetectionEnabled ?? this.beatDetectionEnabled,
      silenceCutEnabled: silenceCutEnabled ?? this.silenceCutEnabled,
      silenceMinDurationSec:
          silenceMinDurationSec ?? this.silenceMinDurationSec,
      silenceThresholdDb: silenceThresholdDb ?? this.silenceThresholdDb,
      currentSilenceSpans: currentSilenceSpans ?? this.currentSilenceSpans,
      eqSweepEnabled: eqSweepEnabled ?? this.eqSweepEnabled,
      loudnessEnhancerEnabled:
          loudnessEnhancerEnabled ?? this.loudnessEnhancerEnabled,
      loudnessNormEnabled: loudnessNormEnabled ?? this.loudnessNormEnabled,
      karaokeEnabled: karaokeEnabled ?? this.karaokeEnabled,
      karaokeProcessing: karaokeProcessing ?? this.karaokeProcessing,
      wishlistEnabled: wishlistEnabled ?? this.wishlistEnabled,
      wishlistAutoFetch: wishlistAutoFetch ?? this.wishlistAutoFetch,
      ytDlpPath: ytDlpPath ?? this.ytDlpPath,
      wishList: wishList ?? this.wishList,
      autoDjEnabled: autoDjEnabled ?? this.autoDjEnabled,
      autoDjPreferredGenre: clearAutoDjPreferredGenre
          ? null
          : (autoDjPreferredGenre ?? this.autoDjPreferredGenre),
      partyMoods: partyMoods ?? this.partyMoods,
      activePartyMoodId: clearActivePartyMoodId
          ? null
          : (activePartyMoodId ?? this.activePartyMoodId),
      exclusions: exclusions ?? this.exclusions,
      maxTrackDurationMinutes:
          maxTrackDurationMinutes ?? this.maxTrackDurationMinutes,
      maxGuestQueueSize: maxGuestQueueSize ?? this.maxGuestQueueSize,
      voteToSkipThreshold: voteToSkipThreshold ?? this.voteToSkipThreshold,
      currentSkipVoteCount: currentSkipVoteCount ?? this.currentSkipVoteCount,
      requireUploadApproval:
          requireUploadApproval ?? this.requireUploadApproval,
      pendingUploads: pendingUploads ?? this.pendingUploads,
      partySessionStartedAtMs:
          partySessionStartedAtMs ?? this.partySessionStartedAtMs,
      autoFilterDuplicates: autoFilterDuplicates ?? this.autoFilterDuplicates,
      replayCooldownMinutes:
          replayCooldownMinutes ?? this.replayCooldownMinutes,
      onlineLyricsEnabled: onlineLyricsEnabled ?? this.onlineLyricsEnabled,
      alwaysFetchOnlineArtwork:
          alwaysFetchOnlineArtwork ?? this.alwaysFetchOnlineArtwork,
      strictCoverArtMatching:
          strictCoverArtMatching ?? this.strictCoverArtMatching,
      showQrInStageView: showQrInStageView ?? this.showQrInStageView,
      guestUploadsEnabled: guestUploadsEnabled ?? this.guestUploadsEnabled,
      activePreset: activePreset ?? this.activePreset,
      activeColorScheme: activeColorScheme ?? this.activeColorScheme,
      waveformColorScheme: waveformColorScheme ?? this.waveformColorScheme,
      isStageMode: isStageMode ?? this.isStageMode,
      hostPinEnabled: hostPinEnabled ?? this.hostPinEnabled,
      hostPinUnlocked: hostPinUnlocked ?? this.hostPinUnlocked,
      currentLyrics:
          clearCurrentLyrics ? null : (currentLyrics ?? this.currentLyrics),
      incomingLyrics:
          clearIncomingLyrics ? null : (incomingLyrics ?? this.incomingLyrics),
      currentAnalysis: clearCurrentAnalysis
          ? null
          : (currentAnalysis ?? this.currentAnalysis),
      nextAnalysis:
          clearNextAnalysis ? null : (nextAnalysis ?? this.nextAnalysis),
      followingAnalysis: clearFollowingAnalysis
          ? null
          : (followingAnalysis ?? this.followingAnalysis),
      blendoverPlan:
          clearBlendoverPlan ? null : (blendoverPlan ?? this.blendoverPlan),
      followingBlendoverPlan: clearFollowingBlendoverPlan
          ? null
          : (followingBlendoverPlan ?? this.followingBlendoverPlan),
      queue: queue ?? this.queue,
    );
  }
}
