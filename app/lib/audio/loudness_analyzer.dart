import 'dart:math' as math;
import 'dart:typed_data';

/// Pure-Dart ITU-R BS.1770-4 / EBU R128 integrated loudness estimator.
class LoudnessAnalyzer {
  static const double defaultTargetLufs = -14.0;
  static const double _absGateLufs = -70.0;

  /// Measures integrated loudness in LUFS from signed 16-bit LE PCM samples.
  /// Returns `null` when input is empty or pure digital silence below `-70 LUFS`.
  static double? measureIntegratedLufsPcm16(
    Uint8List pcm16Bytes, {
    required int sampleRate,
    required bool isStereo,
  }) {
    final bytesPerFrame = isStereo ? 4 : 2;
    final frameCount = pcm16Bytes.length ~/ bytesPerFrame;
    if (frameCount < 16 || sampleRate <= 0) return null;

    final sr = sampleRate.toDouble();
    final shelfL = _Biquad.kWeightHighShelf(sr);
    final hpL = _Biquad.kWeightHighPass(sr);
    final shelfR = _Biquad.kWeightHighShelf(sr);
    final hpR = _Biquad.kWeightHighPass(sr);

    // 400 ms block, 100 ms hop per ITU-R BS.1770-4.
    final hopFrames = math.max(1, (sampleRate * 100) ~/ 1000);
    final hopCount = (frameCount + hopFrames - 1) ~/ hopFrames;
    final hopSumSq = Float64List(hopCount);
    final hopLen = Int32List(hopCount);

    final view = ByteData.sublistView(pcm16Bytes);
    const norm = 1.0 / 32768.0;

    for (var i = 0; i < frameCount; i++) {
      final offset = i * bytesPerFrame;
      final rawL = view.getInt16(offset, Endian.little) * norm;
      final filtL = hpL.process(shelfL.process(rawL));
      double energy = filtL * filtL;
      if (isStereo) {
        final rawR = view.getInt16(offset + 2, Endian.little) * norm;
        final filtR = hpR.process(shelfR.process(rawR));
        energy += filtR * filtR;
      }
      final h = i ~/ hopFrames;
      hopSumSq[h] += energy;
      hopLen[h]++;
    }

    // Assemble overlapping 400 ms gating blocks (4 consecutive 100 ms hops).
    final blockPowers = <double>[];
    if (hopCount < 4) {
      var sum = 0.0;
      var len = 0;
      for (var h = 0; h < hopCount; h++) {
        sum += hopSumSq[h];
        len += hopLen[h];
      }
      if (len > 0) blockPowers.add(sum / len);
    } else {
      for (var h = 0; h <= hopCount - 4; h++) {
        var sum = 0.0;
        var len = 0;
        for (var k = 0; k < 4; k++) {
          sum += hopSumSq[h + k];
          len += hopLen[h + k];
        }
        if (len > 0) blockPowers.add(sum / len);
      }
    }

    if (blockPowers.isEmpty) return null;

    // 1. Absolute gate at -70 LUFS.
    final absGated = <double>[];
    for (final z in blockPowers) {
      if (z <= 1e-12) continue;
      final l = -0.691 + 10.0 * (math.log(z) / math.ln10);
      if (l > _absGateLufs) {
        absGated.add(z);
      }
    }
    if (absGated.isEmpty) return null;

    // 2. Relative gate at (ungated mean loudness - 10 LU).
    var absSum = 0.0;
    for (final z in absGated) {
      absSum += z;
    }
    final gammaR =
        -0.691 + 10.0 * (math.log(absSum / absGated.length) / math.ln10) - 10.0;

    var relSum = 0.0;
    var relCount = 0;
    for (final z in absGated) {
      final l = -0.691 + 10.0 * (math.log(z) / math.ln10);
      if (l > gammaR) {
        relSum += z;
        relCount++;
      }
    }
    if (relCount == 0) return null;

    final integrated =
        -0.691 + 10.0 * (math.log(relSum / relCount) / math.ln10);
    return integrated.isFinite ? integrated : null;
  }

  /// Computes a safe ReplayGain dB offset targeting [targetLufs] (`-14 LUFS` default).
  static double computeReplayGainDb(
    double integratedLufs, {
    double targetLufs = defaultTargetLufs,
  }) {
    final diff = targetLufs - integratedLufs;
    return diff.clamp(-12.0, 9.0);
  }
}

class _Biquad {
  _Biquad(this.b0, this.b1, this.b2, this.a1, this.a2);

  final double b0;
  final double b1;
  final double b2;
  final double a1;
  final double a2;
  double _x1 = 0.0;
  double _x2 = 0.0;
  double _y1 = 0.0;
  double _y2 = 0.0;

  double process(double x) {
    final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }

  /// ITU-R BS.1770 Stage 1: +4 dB high-shelf acoustic head model.
  factory _Biquad.kWeightHighShelf(double sampleRate) {
    const db = 3.999843853973347;
    const f0 = 1681.974450955533;
    const q = 0.7071752369554196;
    final k = math.tan(math.pi * f0 / sampleRate);
    final vh = math.pow(10.0, db / 20.0).toDouble();
    final vb = math.pow(vh, 0.4996667741545416).toDouble();
    final a0 = 1.0 + k / q + k * k;
    return _Biquad(
      (vh + vb * k / q + k * k) / a0,
      2.0 * (k * k - vh) / a0,
      (vh - vb * k / q + k * k) / a0,
      2.0 * (k * k - 1.0) / a0,
      (1.0 - k / q + k * k) / a0,
    );
  }

  /// ITU-R BS.1770 Stage 2: ~38 Hz RLB high-pass weighting filter.
  factory _Biquad.kWeightHighPass(double sampleRate) {
    const f0 = 38.13547087602444;
    const q = 0.5003270373238773;
    final k = math.tan(math.pi * f0 / sampleRate);
    final k2 = k * k;
    final a0 = 1.0 + k / q + k2;
    return _Biquad(
      1.0 / a0,
      -2.0 / a0,
      1.0 / a0,
      2.0 * (k2 - 1.0) / a0,
      (1.0 - k / q + k2) / a0,
    );
  }
}
