import 'dart:math' as math;

import '../core/models/track_analysis.dart';

/// Calculated transition window combining user crossfade preference with
/// optional beat-boundary avoidance (extending crossfade up to +100% max).
class BlendoverPlan {
  const BlendoverPlan({
    required this.triggerPositionMs,
    required this.blendDurationMs,
    required this.isBeatAware,
    this.outgoingBeatEndMs,
    this.incomingBeatStartMs,
    required this.summary,
  });

  final int triggerPositionMs;
  final int blendDurationMs;
  final bool isBeatAware;
  final int? outgoingBeatEndMs;
  final int? incomingBeatStartMs;
  final String summary;
}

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

  /// Computes a beat-aware crossfade plan that avoids beat-on-beat clashes and
  /// dynamically adjusts crossfade time up to +100% (`baseBlendMs * 2`) max.
  static BlendoverPlan computeBeatAwarePlan({
    required int outgoingDurationMs,
    required int baseBlendMs,
    required bool beatDetectionEnabled,
    int? fadeOutCueMs,
    TrackAnalysis? outgoingAnalysis,
    TrackAnalysis? incomingAnalysis,
  }) {
    if (outgoingDurationMs <= 0) {
      return const BlendoverPlan(
        triggerPositionMs: 0,
        blendDurationMs: 0,
        isBeatAware: false,
        summary: 'Standard 0.0s',
      );
    }

    final safeBaseMs = math.max(500, baseBlendMs);
    final maxAllowedByTrack = math.max(500, (outgoingDurationMs * 0.45).round());
    final standardBlendMs = math.min(safeBaseMs, maxAllowedByTrack);

    if (!beatDetectionEnabled ||
        (outgoingAnalysis == null && incomingAnalysis == null)) {
      final trigger = computeTriggerPositionMs(
        durationMs: outgoingDurationMs,
        blendDurationMs: standardBlendMs,
        fadeOutCueMs: fadeOutCueMs,
      );
      return BlendoverPlan(
        triggerPositionMs: trigger,
        blendDurationMs: standardBlendMs,
        isBeatAware: false,
        summary: 'Standard ${(standardBlendMs / 1000).toStringAsFixed(1)}s',
      );
    }

    final maxBlendMs = math.min(safeBaseMs * 2, maxAllowedByTrack);
    final minSafeFadeMs = math.min(1500, maxAllowedByTrack);

    final outTail = (outgoingAnalysis != null
            ? math.max(0, outgoingDurationMs - outgoingAnalysis.beatEndMs)
            : 0)
        .clamp(0, (outgoingDurationMs * 0.40).round());

    final inIntro = (incomingAnalysis != null
            ? incomingAnalysis.beatStartMs
            : 0)
        .clamp(
          0,
          incomingAnalysis != null
              ? (incomingAnalysis.durationMs * 0.40).round()
              : safeBaseMs,
        );

    final corridorMs = outTail + inIntro;
    final effectiveBlendMs = corridorMs.clamp(minSafeFadeMs, maxBlendMs);

    var triggerPositionMs = math.max(0, outgoingDurationMs - effectiveBlendMs);
    if (fadeOutCueMs != null &&
        fadeOutCueMs > 0 &&
        fadeOutCueMs < outgoingDurationMs) {
      triggerPositionMs = math.min(triggerPositionMs, fadeOutCueMs);
    }

    return BlendoverPlan(
      triggerPositionMs: triggerPositionMs,
      blendDurationMs: effectiveBlendMs,
      isBeatAware: true,
      outgoingBeatEndMs: outgoingAnalysis?.beatEndMs,
      incomingBeatStartMs: incomingAnalysis?.beatStartMs,
      summary: 'Beat-Safe ${(effectiveBlendMs / 1000).toStringAsFixed(1)}s',
    );
  }

  /// Subtle high-pass sweep factor `[0.0, 1.0]` applied to the outgoing deck during the final 40% of a blend.
  static double outgoingFilterSweepAmount(double t) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0.6) return 0.0;
    return ((clamped - 0.6) / 0.4).clamp(0.0, 1.0);
  }
}
