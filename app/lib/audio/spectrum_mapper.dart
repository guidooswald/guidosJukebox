import 'dart:math' as math;

/// Maps linear FFT bins into perceptually balanced logarithmic frequency bands.
class SpectrumMapper {
  /// Maps linear [fft] magnitudes (`[0.0, 1.0]`) into [barCount] log-spaced bands
  /// with pink-noise treble tilt and logarithmic dB-like amplitude compression so
  /// bass frequencies do not overpower mids and highs.
  static List<double> mapLogSpectrum(List<double> fft, int barCount) {
    if (barCount <= 0) return const [];
    if (fft.isEmpty) return List<double>.filled(barCount, 0.0);

    const minBin = 1;
    final maxBin = math.max(minBin + 1, math.min(235, fft.length - 1));
    final ratio = maxBin / minBin;
    final out = List<double>.filled(barCount, 0.0);

    for (var i = 0; i < barCount; i++) {
      final f0 = minBin * math.pow(ratio, i / barCount);
      final f1 = minBin * math.pow(ratio, (i + 1) / barCount);
      final start = f0.floor().clamp(0, fft.length - 1);
      final end = math.max(start + 1, f1.ceil()).clamp(1, fft.length);

      var sumSq = 0.0;
      var peak = 0.0;
      final count = end - start;
      for (var b = start; b < end; b++) {
        final v = fft[b].clamp(0.0, 1.0);
        sumSq += v * v;
        if (v > peak) peak = v;
      }
      final rms = math.sqrt(sumSq / math.max(1, count));
      final combined = rms * 0.55 + peak * 0.45;

      // Perceptual tilt attenuates low-end rumble and lifts upper mids/highs.
      final normIdx = barCount == 1 ? 0.5 : i / (barCount - 1);
      final tilt = 0.58 + 1.55 * normIdx;
      final tilted = (combined * tilt).clamp(0.0, 1.0);

      // Logarithmic dB-like compression keeps soft upper harmonics visible.
      final compressed = math.log(1.0 + 11.0 * tilted) / math.log(12.0);
      out[i] = compressed.clamp(0.0, 1.0);
    }

    return out;
  }
}
