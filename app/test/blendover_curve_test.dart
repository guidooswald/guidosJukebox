import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/blendover_curve.dart';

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
  });
}
