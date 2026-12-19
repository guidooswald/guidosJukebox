import 'dart:typed_data';

/// Cached full-song 3-band waveform envelope (bass / vocals / instruments)
/// and rhythmic beat boundary analysis used for beat-aware blendovers and the
/// scrolling mix timeline.
class TrackAnalysis {
  const TrackAnalysis({
    required this.trackId,
    required this.fileMtimeMs,
    required this.durationMs,
    this.binDurationMs = 150,
    required this.bpm,
    required this.beatStartMs,
    required this.beatEndMs,
    required this.bassBins,
    required this.vocalBins,
    required this.instrumentBins,
    required this.beatTimesMs,
  });

  final String trackId;
  final int fileMtimeMs;
  final int durationMs;
  final int binDurationMs;
  final double bpm;
  final int beatStartMs;
  final int beatEndMs;

  /// Normalized 0..255 RMS energy for bass (20-250 Hz).
  final Uint8List bassBins;

  /// Normalized 0..255 RMS energy for vocals / mids (250-2500 Hz).
  final Uint8List vocalBins;

  /// Normalized 0..255 RMS energy for instruments / highs (2500-5500 Hz).
  final Uint8List instrumentBins;

  final List<int> beatTimesMs;

  int get binCount => bassBins.length;
  int get beatlessIntroMs => beatStartMs.clamp(0, durationMs);
  int get beatlessOutroMs => (durationMs - beatEndMs).clamp(0, durationMs);
  bool get isMultiBand =>
      vocalBins.length == bassBins.length &&
      instrumentBins.length == bassBins.length;
}
