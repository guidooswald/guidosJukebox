import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/blendover_curve.dart';
import 'package:guidos_jukebox/audio/silence_detector.dart';
import 'package:guidos_jukebox/audio/track_analyzer.dart';
import 'package:guidos_jukebox/core/models/playback_state.dart';
import 'package:guidos_jukebox/core/models/track_analysis.dart';

Uint8List _synthesizeWithSilence({
  required int sampleRate,
  required List<({double startSec, double endSec, double amp})> segments,
}) {
  final totalSec = segments.last.endSec;
  final totalSamples = (sampleRate * totalSec).round();
  final bd = ByteData(totalSamples * 2);
  for (var i = 0; i < totalSamples; i++) {
    final t = i / sampleRate;
    var amp = 0.0;
    for (final seg in segments) {
      if (t >= seg.startSec && t < seg.endSec) {
        amp = seg.amp;
        break;
      }
    }
    final sample = amp * math.sin(2 * math.pi * 440.0 * t);
    bd.setInt16(i * 2, (sample.clamp(-1.0, 1.0) * 32767.0).round(), Endian.little);
  }
  return bd.buffer.asUint8List();
}

void main() {
  group('TrackAnalysis rmsDbBins & SilenceDetector', () {
    test('TrackAnalyzer computes true dBFS bins distinguishing silence vs tone', () {
      const sr = 8000;
      final pcm = _synthesizeWithSilence(
        sampleRate: sr,
        segments: const [
          (startSec: 0.0, endSec: 3.0, amp: 0.0), // Leading silence (3s)
          (startSec: 3.0, endSec: 6.0, amp: 0.6), // Loud tone (3s)
          (startSec: 6.0, endSec: 9.0, amp: 0.0), // Middle silence (3s)
          (startSec: 9.0, endSec: 12.0, amp: 0.6), // Loud tone (3s)
          (startSec: 12.0, endSec: 15.0, amp: 0.0), // Trailing silence (3s)
        ],
      );

      final analysis = TrackAnalyzer.analyzePcm16Mono(
        pcm,
        sampleRate: sr,
        trackId: 'sil_test',
        fileMtimeMs: 1,
        binDurationMs: 150,
      );

      expect(analysis.hasRmsDb, isTrue);
      // First bin (~0s) is silent (-96 dB), middle loud bin (~4.5s) is ~ -7.5 dB.
      expect(analysis.dbAtBin(0), lessThan(-80.0));
      final loudBin = (4500 / 150).round();
      expect(analysis.dbAtBin(loudBin), greaterThan(-15.0));

      final profile = SilenceDetector.analyze(
        analysis,
        durationMs: analysis.durationMs,
        enabled: true,
        thresholdDb: -45.0,
        minDurationMs: 2000,
      );

      expect(profile.hasCuts, isTrue);
      expect(profile.spans.length, 3);
      expect(profile.spans[0].kind, SilenceSpanKind.leading);
      expect(profile.spans[1].kind, SilenceSpanKind.middle);
      expect(profile.spans[2].kind, SilenceSpanKind.trailing);
      expect(profile.effectiveStartMs, greaterThan(2500));
      expect(profile.effectiveStartMs, lessThan(3100));
      expect(profile.effectiveEndMs, greaterThan(11900));
      expect(profile.effectiveEndMs, lessThan(12600));
      expect(profile.midSkips.length, 1);
    });

    test('SilenceDetector ignores short gaps, honors disabled flag, and protects all-quiet tracks', () {
      const binCount = 100; // 100 bins * 200ms = 20s
      final dbBins = Uint8List(binCount);
      for (var i = 0; i < binCount; i++) {
        // Loud (-10 dB) everywhere except a 1.6s (8-bin) gap at bins 40..47.
        final silent = i >= 40 && i < 48;
        dbBins[i] = TrackAnalysis.encodeDb(silent ? -70.0 : -10.0);
      }
      final shortGapAnalysis = TrackAnalysis(
        trackId: 'short_gap',
        fileMtimeMs: 1,
        durationMs: 20000,
        binDurationMs: 200,
        bpm: 120,
        beatStartMs: 0,
        beatEndMs: 20000,
        bassBins: Uint8List.fromList(List<int>.filled(binCount, 180)),
        vocalBins: Uint8List.fromList(List<int>.filled(binCount, 100)),
        instrumentBins: Uint8List.fromList(List<int>.filled(binCount, 100)),
        rmsDbBins: dbBins,
        beatTimesMs: const [],
      );

      // 1.6s gap is ignored when minDurationMs = 2000.
      final ignored = SilenceDetector.analyze(
        shortGapAnalysis,
        durationMs: 20000,
        enabled: true,
        thresholdDb: -45.0,
        minDurationMs: 2000,
      );
      expect(ignored.hasCuts, isFalse);

      // Lowering minDurationMs to 1000 detects the 1.6s internal gap.
      final caught = SilenceDetector.analyze(
        shortGapAnalysis,
        durationMs: 20000,
        enabled: true,
        thresholdDb: -45.0,
        minDurationMs: 1000,
      );
      expect(caught.midSkips.length, 1);

      // Disabled returns untrimmed.
      final off = SilenceDetector.analyze(
        shortGapAnalysis,
        durationMs: 20000,
        enabled: false,
        thresholdDb: -45.0,
        minDurationMs: 1000,
      );
      expect(off.hasCuts, isFalse);
      expect(off.effectiveStartMs, 0);
      expect(off.effectiveEndMs, 20000);

      // All-quiet track safety guard leaves track untouched.
      final allQuiet = TrackAnalysis(
        trackId: 'quiet',
        fileMtimeMs: 1,
        durationMs: 10000,
        binDurationMs: 200,
        bpm: 0,
        beatStartMs: 0,
        beatEndMs: 10000,
        bassBins: Uint8List.fromList(List<int>.filled(50, 10)),
        vocalBins: Uint8List.fromList(List<int>.filled(50, 0)),
        instrumentBins: Uint8List.fromList(List<int>.filled(50, 10)),
        rmsDbBins: Uint8List.fromList(
          List<int>.filled(50, TrackAnalysis.encodeDb(-60.0)),
        ),
        beatTimesMs: const [],
      );
      final safe = SilenceDetector.analyze(
        allQuiet,
        durationMs: 10000,
        enabled: true,
        thresholdDb: -45.0,
        minDurationMs: 2000,
      );
      expect(safe.hasCuts, isFalse);
      expect(safe.effectiveEndMs, 10000);
    });

    test('BlendoverCurve.computeBeatAwarePlan shifts trigger earlier when trailing silence is trimmed', () {
      final plan = BlendoverCurve.computeBeatAwarePlan(
        outgoingDurationMs: 200000,
        effectiveOutgoingEndMs: 185000, // 15s trailing silence trimmed
        baseBlendMs: 8000,
        beatDetectionEnabled: false,
      );
      expect(plan.blendDurationMs, 8000);
      expect(plan.triggerPositionMs, 177000);
    });

    test('Default silence threshold is -60 dB across detector and playback snapshot', () {
      expect(SilenceDetector.defaultThresholdDb, -60.0);
      expect(const PlaybackSnapshot().silenceThresholdDb, -60.0);
    });
  });
}
