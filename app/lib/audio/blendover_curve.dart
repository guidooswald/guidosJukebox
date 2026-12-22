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
  ///
  /// When silence cutting trims trailing silence on the outgoing track or
  /// leading silence on the incoming track, pass [effectiveOutgoingEndMs] and
  /// [effectiveIncomingStartMs] so the blend triggers cleanly against audible audio.
  static BlendoverPlan computeBeatAwarePlan({
    required int outgoingDurationMs,
    required int baseBlendMs,
    required bool beatDetectionEnabled,
    int? fadeOutCueMs,
    int? effectiveOutgoingEndMs,
    int? effectiveIncomingStartMs,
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

    final effectiveDur = (effectiveOutgoingEndMs != null &&
            effectiveOutgoingEndMs > 500 &&
            effectiveOutgoingEndMs <= outgoingDurationMs)
        ? effectiveOutgoingEndMs
        : outgoingDurationMs;

    final safeBaseMs = math.max(500, baseBlendMs);
    final maxAllowedByTrack = math.max(500, (effectiveDur * 0.45).round());
    final standardBlendMs = math.min(safeBaseMs, maxAllowedByTrack);

    if (!beatDetectionEnabled ||
        (outgoingAnalysis == null && incomingAnalysis == null)) {
      final trigger = computeTriggerPositionMs(
        durationMs: effectiveDur,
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

    final outBeatEnd = outgoingAnalysis != null
        ? math.min(outgoingAnalysis.beatEndMs, effectiveDur)
        : effectiveDur;
    final outTail = (outgoingAnalysis != null
            ? math.max(0, effectiveDur - outBeatEnd)
            : 0)
        .clamp(0, (effectiveDur * 0.40).round());

    final trimInStart = math.max(0, effectiveIncomingStartMs ?? 0);
    final inIntro = (incomingAnalysis != null
            ? math.max(0, incomingAnalysis.beatStartMs - trimInStart)
            : 0)
        .clamp(
          0,
          incomingAnalysis != null
              ? (incomingAnalysis.durationMs * 0.40).round()
              : safeBaseMs,
        );

    final corridorMs = outTail + inIntro;
    final effectiveBlendMs = corridorMs.clamp(minSafeFadeMs, maxBlendMs);

    var triggerPositionMs = math.max(0, effectiveDur - effectiveBlendMs);
    if (fadeOutCueMs != null &&
        fadeOutCueMs > 0 &&
        fadeOutCueMs < effectiveDur) {
      triggerPositionMs = math.min(triggerPositionMs, fadeOutCueMs);
    }

    return BlendoverPlan(
      triggerPositionMs: triggerPositionMs,
      blendDurationMs: effectiveBlendMs,
      isBeatAware: true,
      outgoingBeatEndMs: outgoingAnalysis != null ? outBeatEnd : null,
      incomingBeatStartMs: incomingAnalysis != null ? inIntro : null,
      summary: 'Beat-Safe ${(effectiveBlendMs / 1000).toStringAsFixed(1)}s',
    );
  }

  /// Subtle high-pass sweep factor `[0.0, 1.0]` applied to the outgoing deck during the final 40% of a blend.
  static double outgoingFilterSweepAmount(double t) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0.6) return 0.0;
    return ((clamped - 0.6) / 0.4).clamp(0.0, 1.0);
  }

  /// Computes the 75th-percentile perceived energy (`0.50*bass + 0.35*vocals + 0.15*inst`)
  /// of [analysis] as its normal full-body loudness reference.
  static double referenceEnergy(TrackAnalysis analysis) {
    final n = analysis.binCount;
    if (n <= 0) return 0.5;
    final hasMulti = analysis.isMultiBand;
    final values = List<double>.generate(n, (i) {
      final b = analysis.bassBins[i] / 255.0;
      final v = hasMulti ? analysis.vocalBins[i] / 255.0 : b;
      final h = hasMulti ? analysis.instrumentBins[i] / 255.0 : b;
      return 0.50 * b + 0.35 * v + 0.15 * h;
    })
      ..sort();
    final idx = ((n - 1) * 0.75).round();
    return math.max(0.15, values[idx]);
  }

  /// Samples outgoing relative loudness `[0.0, 1.2]` at [posMs] using a 3-bin
  /// moving average smoothed against [cachedRefEnergy] (or [referenceEnergy]).
  static double sampleRelativeEnergy(
    TrackAnalysis analysis,
    int posMs, {
    double? cachedRefEnergy,
  }) {
    final n = analysis.binCount;
    if (n <= 0 || analysis.durationMs <= 0) return 1.0;
    final ref = math.max(0.15, cachedRefEnergy ?? referenceEnergy(analysis));
    final hasMulti = analysis.isMultiBand;
    final center = ((posMs / analysis.durationMs) * (n - 1))
        .round()
        .clamp(0, n - 1);
    final lo = math.max(0, center - 1);
    final hi = math.min(n - 1, center + 1);
    var sum = 0.0;
    var count = 0;
    for (var i = lo; i <= hi; i++) {
      final b = analysis.bassBins[i] / 255.0;
      final v = hasMulti ? analysis.vocalBins[i] / 255.0 : b;
      final h = hasMulti ? analysis.instrumentBins[i] / 255.0 : b;
      sum += 0.50 * b + 0.35 * v + 0.15 * h;
      count++;
    }
    return ((sum / count) / ref).clamp(0.0, 1.2);
  }

  /// Constant-100%-volume adaptive incoming gain: keeps equal-power `sin` curve
  /// when the outgoing track stays loud, and ramps the incoming track in faster
  /// when the outgoing track fades or drops quickly (e.g., bassdrum stops).
  static double computeAdaptiveIncomingGain({
    required double t,
    required TrackAnalysis? outgoingAnalysis,
    required int outgoingPosMs,
    double? cachedOutRefEnergy,
  }) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0.0) return 0.0;
    if (clamped >= 1.0) return 1.0;

    final baseOut = outgoingGain(clamped);
    final baseIn = incomingGain(clamped);
    if (outgoingAnalysis == null || outgoingAnalysis.binCount == 0) {
      return baseIn;
    }

    final outRel = sampleRelativeEnergy(
      outgoingAnalysis,
      outgoingPosMs,
      cachedRefEnergy: cachedOutRefEnergy,
    );
    final effOut = (baseOut * outRel).clamp(0.0, 1.0);
    final compensatedIn = math.sqrt(math.max(0.0, 1.0 - effOut * effOut));
    // Smooth anti-click attack ramp over the first 12% of the crossfade.
    final attackGate = math.sin((math.pi / 2.0) * (clamped / 0.12).clamp(0.0, 1.0));
    return math.max(baseIn, compensatedIn * attackGate).clamp(0.0, 1.0);
  }

  /// Precomputes a monotonic non-decreasing adaptive incoming gain curve across
  /// `[0..steps]` for rendering and consistent envelope previews.
  static List<double> buildAdaptiveIncomingCurve({
    required int steps,
    required int triggerMs,
    required int blendDurationMs,
    required TrackAnalysis? outgoingAnalysis,
  }) {
    final safeSteps = math.max(1, steps);
    final outRef =
        outgoingAnalysis != null ? referenceEnergy(outgoingAnalysis) : null;
    final curve = List<double>.filled(safeSteps + 1, 0.0);
    var runningMax = 0.0;
    for (var i = 0; i <= safeSteps; i++) {
      final t = i / safeSteps;
      final posMs = triggerMs + (t * blendDurationMs).round();
      final g = computeAdaptiveIncomingGain(
        t: t,
        outgoingAnalysis: outgoingAnalysis,
        outgoingPosMs: posMs,
        cachedOutRefEnergy: outRef,
      );
      if (g > runningMax) runningMax = g;
      curve[i] = runningMax;
    }
    curve[0] = 0.0;
    curve[safeSteps] = 1.0;
    return curve;
  }
}
