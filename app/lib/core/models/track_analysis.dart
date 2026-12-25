import 'dart:math' as math;
import 'dart:typed_data';

/// Cached full-song 3-band waveform envelope (bass / vocals / instruments),
/// true per-bin RMS loudness in dBFS, and rhythmic beat boundary analysis used
/// for beat-aware blendovers, silence cutting, and the scrolling mix timeline.
class TrackAnalysis {
  TrackAnalysis({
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
    Uint8List? rmsDbBins,
    this.integratedLufs,
    required this.beatTimesMs,
  }) : rmsDbBins = rmsDbBins ?? Uint8List(0);

  static const double minDb = -96.0;
  static const double maxDb = 0.0;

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

  /// Per-bin full-band RMS loudness encoded from `[-96.0, 0.0]` dBFS to `0..255`.
  final Uint8List rmsDbBins;

  /// ITU-R BS.1770 / EBU R128 integrated loudness in LUFS, when computed.
  final double? integratedLufs;

  final List<int> beatTimesMs;

  int get binCount => bassBins.length;
  int get beatlessIntroMs => beatStartMs.clamp(0, durationMs);
  int get beatlessOutroMs => (durationMs - beatEndMs).clamp(0, durationMs);
  bool get isMultiBand =>
      vocalBins.length == bassBins.length &&
      instrumentBins.length == bassBins.length;
  bool get hasRmsDb => rmsDbBins.length == bassBins.length && bassBins.isNotEmpty;

  /// Encodes a dBFS loudness value in `[-96.0, 0.0]` into an unsigned byte `0..255`.
  static int encodeDb(double db) {
    final clamped = db.clamp(minDb, maxDb);
    return (((clamped - minDb) / (maxDb - minDb)) * 255.0).round().clamp(0, 255);
  }

  /// Decodes the full-band RMS loudness in dBFS at [index].
  ///
  /// Falls back to an approximate amplitude estimate from the 3-band bins if
  /// `rmsDbBins` is empty (e.g., legacy cache entries or synthetic test fixtures).
  double dbAtBin(int index) {
    if (binCount == 0 || index < 0 || index >= binCount) return minDb;
    if (hasRmsDb) {
      return (rmsDbBins[index] / 255.0) * (maxDb - minDb) + minDb;
    }
    var peak = bassBins[index];
    if (isMultiBand) {
      if (vocalBins[index] > peak) peak = vocalBins[index];
      if (instrumentBins[index] > peak) peak = instrumentBins[index];
    }
    final amp = peak / 255.0;
    if (amp <= 1e-4) return minDb;
    return (20.0 * math.log(amp) / math.ln10).clamp(minDb, maxDb);
  }
}
