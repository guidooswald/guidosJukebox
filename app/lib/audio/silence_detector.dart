import 'dart:math' as math;

import '../core/models/track_analysis.dart';

/// Classification of a detected silent span inside a track.
enum SilenceSpanKind { leading, middle, trailing }

/// A contiguous silent region (in milliseconds) exceeding the configured threshold.
class SilenceSpan {
  const SilenceSpan({
    required this.startMs,
    required this.endMs,
    required this.kind,
  });

  final int startMs;
  final int endMs;
  final SilenceSpanKind kind;

  int get durationMs => math.max(0, endMs - startMs);
}

/// Result of silence analysis for a single track.
class SilenceProfile {
  const SilenceProfile({
    required this.effectiveStartMs,
    required this.effectiveEndMs,
    this.spans = const [],
    this.midSkips = const [],
  });

  /// Playback start cue (advanced past qualifying leading silence, minus small pre-roll).
  final int effectiveStartMs;

  /// Effective playback end (pulled earlier before qualifying trailing silence, plus small tail).
  final int effectiveEndMs;

  /// All qualifying silent spans (used for waveform overlay rendering).
  final List<SilenceSpan> spans;

  /// Internal silent gaps to skip automatically during playback.
  final List<SilenceSpan> midSkips;

  bool get hasCuts => spans.isNotEmpty;
}

/// Detects leading, internal, and trailing silence using per-bin dBFS loudness.
class SilenceDetector {
  SilenceDetector._();

  static const int defaultMinDurationMs = 2000;
  static const double defaultThresholdDb = -60.0;

  /// Analyzes [analysis] for contiguous silent regions at or below [thresholdDb]
  /// lasting at least [minDurationMs].
  ///
  /// Returns an untrimmed profile when [enabled] is false, analysis data is
  /// unavailable, or the entire track falls below [thresholdDb] (safety guard).
  static SilenceProfile analyze(
    TrackAnalysis? analysis, {
    required int durationMs,
    required bool enabled,
    double thresholdDb = defaultThresholdDb,
    int minDurationMs = defaultMinDurationMs,
  }) {
    if (!enabled ||
        analysis == null ||
        analysis.binCount == 0 ||
        durationMs <= 0) {
      return SilenceProfile(
        effectiveStartMs: 0,
        effectiveEndMs: math.max(0, durationMs),
      );
    }

    final binCount = analysis.binCount;
    final minRunMs = math.max(500, minDurationMs);
    final binDurMs = analysis.binDurationMs > 0
        ? analysis.binDurationMs
        : math.max(1, (durationMs / binCount).round());

    final rawRuns = <({int startMs, int endMs})>[];
    int? runStartBin;

    for (var i = 0; i < binCount; i++) {
      final isSilent = analysis.dbAtBin(i) <= thresholdDb;
      if (isSilent) {
        runStartBin ??= i;
      } else if (runStartBin != null) {
        final startMs = ((runStartBin / binCount) * durationMs).round();
        final endMs = ((i / binCount) * durationMs).round().clamp(0, durationMs);
        if (endMs - startMs >= minRunMs) {
          rawRuns.add((startMs: startMs, endMs: endMs));
        }
        runStartBin = null;
      }
    }
    if (runStartBin != null) {
      final startMs = ((runStartBin / binCount) * durationMs).round();
      final endMs = durationMs;
      if (endMs - startMs >= minRunMs) {
        rawRuns.add((startMs: startMs, endMs: endMs));
      }
    }

    if (rawRuns.isEmpty) {
      return SilenceProfile(
        effectiveStartMs: 0,
        effectiveEndMs: durationMs,
      );
    }

    // Safety guard: if cutting would leave less than 1 second of audible audio,
    // leave the track untouched so quiet ambient/spoken tracks still play.
    var totalSilentMs = 0;
    for (final r in rawRuns) {
      totalSilentMs += r.endMs - r.startMs;
    }
    if (durationMs - totalSilentMs < 1000) {
      return SilenceProfile(
        effectiveStartMs: 0,
        effectiveEndMs: durationMs,
      );
    }

    var effectiveStartMs = 0;
    var effectiveEndMs = durationMs;
    final spans = <SilenceSpan>[];
    final midSkips = <SilenceSpan>[];

    for (final r in rawRuns) {
      if (r.startMs <= binDurMs) {
        final span = SilenceSpan(
          startMs: r.startMs,
          endMs: r.endMs,
          kind: SilenceSpanKind.leading,
        );
        spans.add(span);
        effectiveStartMs = math.max(effectiveStartMs, math.max(0, r.endMs - 150));
      } else if (r.endMs >= durationMs - binDurMs) {
        final span = SilenceSpan(
          startMs: r.startMs,
          endMs: r.endMs,
          kind: SilenceSpanKind.trailing,
        );
        spans.add(span);
        effectiveEndMs = math.min(
          effectiveEndMs,
          math.min(durationMs, r.startMs + 250),
        );
      } else {
        final span = SilenceSpan(
          startMs: r.startMs,
          endMs: r.endMs,
          kind: SilenceSpanKind.middle,
        );
        spans.add(span);
        if (r.endMs - 200 > r.startMs + 400) {
          midSkips.add(span);
        }
      }
    }

    if (effectiveStartMs >= effectiveEndMs - 500) {
      return SilenceProfile(
        effectiveStartMs: 0,
        effectiveEndMs: durationMs,
      );
    }

    return SilenceProfile(
      effectiveStartMs: effectiveStartMs,
      effectiveEndMs: effectiveEndMs,
      spans: spans,
      midSkips: midSkips,
    );
  }
}
