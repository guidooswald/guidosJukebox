import '../../audio/blendover_curve.dart';
import 'lyrics_data.dart';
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
    this.previousTrack,
    this.previousAnalysis,
    this.previousEndedAtPosMs = 0,
    this.previousEndOffsetInCurrentMs = 0,
    this.previousBlendDurationMs = 0,
    this.introAdaptiveCurve,
    this.nextTrack,
    this.positionMs = 0,
    this.durationMs = 0,
    this.isPlaying = false,
    this.isBlending = false,
    this.blendProgress = 0.0,
    this.volume = 0.85,
    this.blendDurationSec = 8.0,
    this.beatDetectionEnabled = true,
    this.eqSweepEnabled = true,
    this.loudnessEnhancerEnabled = false,
    this.autoDjEnabled = true,
    this.autoDjPreferredGenre,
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
    this.blendoverPlan,
    this.queue = const [],
  });

  final DeckSlot activeDeck;
  final Track? currentTrack;
  final String? currentRequestedBy;
  final Track? previousTrack;
  final TrackAnalysis? previousAnalysis;
  final int previousEndedAtPosMs;
  final int previousEndOffsetInCurrentMs;
  final int previousBlendDurationMs;
  final List<double>? introAdaptiveCurve;
  final Track? nextTrack;
  final int positionMs;
  final int durationMs;
  final bool isPlaying;
  final bool isBlending;
  final double blendProgress;
  final double volume;
  final double blendDurationSec;
  final bool beatDetectionEnabled;
  final bool eqSweepEnabled;
  final bool loudnessEnhancerEnabled;
  final bool autoDjEnabled;
  final String? autoDjPreferredGenre;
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
  final BlendoverPlan? blendoverPlan;
  final List<QueueEntry> queue;

  bool get canHostControl => !hostPinEnabled || hostPinUnlocked;

  PlaybackSnapshot copyWith({
    DeckSlot? activeDeck,
    Track? currentTrack,
    bool clearCurrentTrack = false,
    String? currentRequestedBy,
    Track? previousTrack,
    TrackAnalysis? previousAnalysis,
    int? previousEndedAtPosMs,
    int? previousEndOffsetInCurrentMs,
    int? previousBlendDurationMs,
    List<double>? introAdaptiveCurve,
    bool clearPreviousTrack = false,
    Track? nextTrack,
    bool clearNextTrack = false,
    int? positionMs,
    int? durationMs,
    bool? isPlaying,
    bool? isBlending,
    double? blendProgress,
    double? volume,
    double? blendDurationSec,
    bool? beatDetectionEnabled,
    bool? eqSweepEnabled,
    bool? loudnessEnhancerEnabled,
    bool? autoDjEnabled,
    String? autoDjPreferredGenre,
    bool clearAutoDjPreferredGenre = false,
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
    BlendoverPlan? blendoverPlan,
    bool clearBlendoverPlan = false,
    List<QueueEntry>? queue,
  }) {
    return PlaybackSnapshot(
      activeDeck: activeDeck ?? this.activeDeck,
      currentTrack:
          clearCurrentTrack ? null : (currentTrack ?? this.currentTrack),
      currentRequestedBy: clearCurrentTrack
          ? null
          : (currentRequestedBy ?? this.currentRequestedBy),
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
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      isPlaying: isPlaying ?? this.isPlaying,
      isBlending: isBlending ?? this.isBlending,
      blendProgress: blendProgress ?? this.blendProgress,
      volume: volume ?? this.volume,
      blendDurationSec: blendDurationSec ?? this.blendDurationSec,
      beatDetectionEnabled: beatDetectionEnabled ?? this.beatDetectionEnabled,
      eqSweepEnabled: eqSweepEnabled ?? this.eqSweepEnabled,
      loudnessEnhancerEnabled:
          loudnessEnhancerEnabled ?? this.loudnessEnhancerEnabled,
      autoDjEnabled: autoDjEnabled ?? this.autoDjEnabled,
      autoDjPreferredGenre: clearAutoDjPreferredGenre
          ? null
          : (autoDjPreferredGenre ?? this.autoDjPreferredGenre),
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
      blendoverPlan:
          clearBlendoverPlan ? null : (blendoverPlan ?? this.blendoverPlan),
      queue: queue ?? this.queue,
    );
  }
}
