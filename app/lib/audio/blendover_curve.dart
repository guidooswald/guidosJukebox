import 'dart:math' as math;

/// Equal-power crossfade & dynamic cue calculation helpers (ADR-005).
class BlendoverCurve {
  /// Gain for the outgoing deck at normalized progress [t] in `[0.0, 1.0]`.
  /// Follows `cos(pi / 2 * t)` to preserve constant acoustic power.
  static double outgoingGain(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return math.cos((math.pi / 2.0) * clamped);
  }

  /// Gain for the incoming deck at normalized progress [t] in `[0.0, 1.0]`.
  /// Follows `sin(pi / 2 * t)` so `out^2 + in^2 = 1`.
  static double incomingGain(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return math.sin((math.pi / 2.0) * clamped);
  }

  /// Converts ReplayGain dB offset into linear multiplier normalized to `-14 LUFS` target.
  /// Clamped safely between `0.35` and `1.65` to avoid digital clipping or over-amplification.
  static double linearPreGainFromDb(double replayGainDb) {
    final linear = math.pow(10.0, replayGainDb / 20.0).toDouble();
    return linear.clamp(0.35, 1.65);
  }

  /// Computes the millisecond timestamp when the outgoing track should begin blending.
  static int computeTriggerPositionMs({
    required int durationMs,
    required int blendDurationMs,
    int? fadeOutCueMs,
  }) {
    if (durationMs <= 0) return 0;
    final effectiveFade = math.min(blendDurationMs, (durationMs * 0.45).round());
    final fallbackTrigger = math.max(0, durationMs - effectiveFade);
    if (fadeOutCueMs != null && fadeOutCueMs > 0 && fadeOutCueMs < durationMs) {
      return math.min(fadeOutCueMs, fallbackTrigger);
    }
    return fallbackTrigger;
  }

  /// Subtle high-pass sweep factor `[0.0, 1.0]` applied to the outgoing deck during the final 40% of a blend.
  static double outgoingFilterSweepAmount(double t) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0.6) return 0.0;
    return ((clamped - 0.6) / 0.4).clamp(0.0, 1.0);
  }
}
