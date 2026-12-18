import 'dart:math' as math;

/// Maps dB-scaled FFT bins from SoLoud into perceptually balanced logarithmic frequency bands.
class SpectrumMapper {
  /// Maps [fft] magnitudes (`[0.0, 1.0]`, already dB-scaled by SoLoud) into [barCount]
  /// logarithmically spaced frequency bands with balanced treble tilt and crisp dynamics.
  static List<double> mapLogSpectrum(List<double> fft, int barCount) {
    if (barCount <= 0) return const [];
    if (fft.isEmpty) return List<double>.filled(barCount, 0.0);

    const minBin = 1;
    final maxBin = math.max(
      minBin + 2,
      math.min((fft.length * 0.85).round(), fft.length - 1),
    );
    final ratio = maxBin / minBin;
    final out = List<double>.filled(barCount, 0.0);

    for (var i = 0; i < barCount; i++) {
      final f0 = minBin * math.pow(ratio, i / barCount);
      final f1 = minBin * math.pow(ratio, (i + 1) / barCount);
      final start = f0.floor().clamp(0, fft.length - 1);
      final end = math.max(start + 1, f1.ceil()).clamp(1, fft.length);

      var sum = 0.0;
      var peak = 0.0;
      final count = end - start;
      for (var b = start; b < end; b++) {
        final v = fft[b].clamp(0.0, 1.0);
        sum += v;
        if (v > peak) peak = v;
      }
      final avg = sum / math.max(1, count);
      final combined = avg * 0.25 + peak * 0.75;

      // Balanced bass-to-treble tilt (0.85 -> 1.20) + light noise-floor gate.
      final normIdx = barCount == 1 ? 0.5 : i / (barCount - 1);
      final tilt = 0.85 + 0.35 * normIdx;
      final gated = ((combined * tilt) - 0.03).clamp(0.0, 1.0);

      // Gentle contrast curve preserves full height on beats without squashing mids.
      out[i] = math.pow(gated, 1.15).toDouble().clamp(0.0, 1.0);
    }

    return out;
  }
}
