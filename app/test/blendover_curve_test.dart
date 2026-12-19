import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/blendover_curve.dart';
import 'package:guidos_jukebox/core/models/track_analysis.dart';

TrackAnalysis _analysis({
  required String id,
  required int durationMs,
  required int beatStartMs,
  required int beatEndMs,
}) =>
    TrackAnalysis(
      trackId: id,
      fileMtimeMs: 1,
      durationMs: durationMs,
      bpm: 120,
      beatStartMs: beatStartMs,
      beatEndMs: beatEndMs,
      bassBins: Uint8List(10),
      vocalBins: Uint8List(10),
      instrumentBins: Uint8List(10),
      beatTimesMs: const [],
    );

void main() {
  group('BlendoverCurve', () {
    test('satisfies equal-power identity out^2 + in^2 == 1', () {
      for (var i = 0; i <= 20; i++) {
        final t = i / 20.0;
        final gOut = BlendoverCurve.outgoingGain(t);
        final gIn = BlendoverCurve.incomingGain(t);
        expect(gOut * gOut + gIn * gIn, closeTo(1.0, 1e-9));
      }
      expect(BlendoverCurve.outgoingGain(0.0), closeTo(1.0, 1e-9));
      expect(BlendoverCurve.incomingGain(0.0), closeTo(0.0, 1e-9));
      expect(BlendoverCurve.outgoingGain(1.0), closeTo(0.0, 1e-9));
      expect(BlendoverCurve.incomingGain(1.0), closeTo(1.0, 1e-9));
    });

    test('computes trigger position respecting outro cue and duration limits', () {
      expect(
        BlendoverCurve.computeTriggerPositionMs(
          durationMs: 200000,
          blendDurationMs: 6000,
        ),
        194000,
      );

      expect(
        BlendoverCurve.computeTriggerPositionMs(
          durationMs: 200000,
          blendDurationMs: 6000,
          fadeOutCueMs: 188000,
        ),
        188000,
      );
    });

    test('computeBeatAwarePlan honors disabled toggle', () {
      final plan = BlendoverCurve.computeBeatAwarePlan(
        outgoingDurationMs: 200000,
        baseBlendMs: 6000,
        beatDetectionEnabled: false,
        outgoingAnalysis: _analysis(
          id: 'a',
          durationMs: 200000,
          beatStartMs: 0,
          beatEndMs: 190000,
        ),
        incomingAnalysis: _analysis(
          id: 'b',
          durationMs: 200000,
          beatStartMs: 10000,
          beatEndMs: 195000,
        ),
      );
      expect(plan.isBeatAware, isFalse);
      expect(plan.blendDurationMs, 6000);
      expect(plan.triggerPositionMs, 194000);
    });

    test('computeBeatAwarePlan extends crossfade within beatless corridor', () {
      final plan = BlendoverCurve.computeBeatAwarePlan(
        outgoingDurationMs: 200000,
        baseBlendMs: 6000,
        beatDetectionEnabled: true,
        outgoingAnalysis: _analysis(
          id: 'a',
          durationMs: 200000,
          beatStartMs: 0,
          beatEndMs: 195000, // 5s tail
        ),
        incomingAnalysis: _analysis(
          id: 'b',
          durationMs: 200000,
          beatStartMs: 5000, // 5s intro
          beatEndMs: 198000,
        ),
      );
      expect(plan.isBeatAware, isTrue);
      expect(plan.blendDurationMs, 10000);
      expect(plan.triggerPositionMs, 190000);
    });

    test('computeBeatAwarePlan caps increase at +100% max', () {
      final plan = BlendoverCurve.computeBeatAwarePlan(
        outgoingDurationMs: 200000,
        baseBlendMs: 6000,
        beatDetectionEnabled: true,
        outgoingAnalysis: _analysis(
          id: 'a',
          durationMs: 200000,
          beatStartMs: 0,
          beatEndMs: 188000, // 12s tail
        ),
        incomingAnalysis: _analysis(
          id: 'b',
          durationMs: 200000,
          beatStartMs: 12000, // 12s intro -> 24s corridor
          beatEndMs: 198000,
        ),
      );
      expect(plan.isBeatAware, isTrue);
      expect(plan.blendDurationMs, 12000); // Strictly <= 2 * 6000
      expect(plan.triggerPositionMs, 188000);
    });

    test('computeBeatAwarePlan tightens fade when beats are tight', () {
      final plan = BlendoverCurve.computeBeatAwarePlan(
        outgoingDurationMs: 200000,
        baseBlendMs: 6000,
        beatDetectionEnabled: true,
        outgoingAnalysis: _analysis(
          id: 'a',
          durationMs: 200000,
          beatStartMs: 0,
          beatEndMs: 199500, // 0.5s tail
        ),
        incomingAnalysis: _analysis(
          id: 'b',
          durationMs: 200000,
          beatStartMs: 500, // 0.5s intro -> 1.0s corridor
          beatEndMs: 199500,
        ),
      );
      expect(plan.isBeatAware, isTrue);
      expect(plan.blendDurationMs, 1500); // Safe minimum floor
      expect(plan.triggerPositionMs, 198500);
    });
  });
}
