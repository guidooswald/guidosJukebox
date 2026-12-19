import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/track_analyzer.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';

Uint8List _synthesizeTestTrack({
  required int sampleRate,
  required double totalSec,
  required double beatStartSec,
  required double beatEndSec,
  required double bpm,
}) {
  final totalSamples = (sampleRate * totalSec).round();
  final byteData = ByteData(totalSamples * 2);
  final beatPeriod = 60.0 / bpm;

  for (var i = 0; i < totalSamples; i++) {
    final t = i / sampleRate;
    var sample = 0.0;

    // Gentle beatless ambient pad across the entire track.
    sample += 0.04 * math.sin(2 * math.pi * 440.0 * t);

    if (t >= beatStartSec && t <= beatEndSec) {
      // Rhythmic 100 Hz bass kick pulses at the specified BPM.
      final phase = (t - beatStartSec) % beatPeriod;
      if (phase < 0.14) {
        final env = math.exp(-phase * 22.0);
        sample += 0.65 * env * math.sin(2 * math.pi * 100.0 * phase);
      }
      // Mid-range vocal-band tone (800 Hz).
      sample += 0.28 * math.sin(2 * math.pi * 800.0 * t);
      // High-range instrument tone (3500 Hz).
      sample += 0.18 * math.sin(2 * math.pi * 3500.0 * t);
    }

    final pcm = (sample.clamp(-1.0, 1.0) * 32767.0).round();
    byteData.setInt16(i * 2, pcm, Endian.little);
  }
  return byteData.buffer.asUint8List();
}

void main() {
  group('TrackAnalyzer.analyzePcm16Mono', () {
    test('separates 3 bands and detects beat boundaries and BPM', () {
      const sr = 11025;
      final pcm = _synthesizeTestTrack(
        sampleRate: sr,
        totalSec: 19.0,
        beatStartSec: 4.0,
        beatEndSec: 14.0,
        bpm: 120.0,
      );

      final analysis = TrackAnalyzer.analyzePcm16Mono(
        pcm,
        sampleRate: sr,
        trackId: 'synth_1',
        fileMtimeMs: 12345,
        binDurationMs: 150,
      );

      expect(analysis.durationMs, closeTo(19000, 50));
      expect(analysis.isMultiBand, isTrue);
      expect(analysis.bpm, closeTo(120.0, 8.0));
      expect(analysis.beatStartMs, inInclusiveRange(3500, 4600));
      expect(analysis.beatEndMs, inInclusiveRange(13000, 14500));

      // Verify all three frequency bands carry distinct active energy during the beat section
      // compared to the quiet ambient intro.
      final introIdx = (1500 / analysis.binDurationMs).round();
      final bodyIdx = (9000 / analysis.binDurationMs).round();
      expect(analysis.bassBins[bodyIdx], greaterThan(analysis.bassBins[introIdx]));
      expect(analysis.vocalBins[bodyIdx], greaterThan(analysis.vocalBins[introIdx]));
      expect(
        analysis.instrumentBins[bodyIdx],
        greaterThan(analysis.instrumentBins[introIdx]),
      );
    });
  });

  group('JukeboxDatabase track_analysis cache', () {
    test('round-trips TrackAnalysis and invalidates on mtime change', () {
      final db = JukeboxDatabase.inMemory();
      addTearDown(db.close);

      final sample = TrackAnalyzer.analyzePcm16Mono(
        _synthesizeTestTrack(
          sampleRate: 11025,
          totalSec: 8.0,
          beatStartSec: 1.5,
          beatEndSec: 6.5,
          bpm: 120.0,
        ),
        sampleRate: 11025,
        trackId: 't_cache',
        fileMtimeMs: 999,
      );

      db.saveTrackAnalysis(sample);

      final hit = db.getTrackAnalysis('t_cache', 999);
      expect(hit, isNotNull);
      expect(hit!.trackId, 't_cache');
      expect(hit.durationMs, sample.durationMs);
      expect(hit.bpm, closeTo(sample.bpm, 0.001));
      expect(hit.beatStartMs, sample.beatStartMs);
      expect(hit.beatEndMs, sample.beatEndMs);
      expect(hit.bassBins, sample.bassBins);
      expect(hit.vocalBins, sample.vocalBins);
      expect(hit.instrumentBins, sample.instrumentBins);
      expect(hit.beatTimesMs, sample.beatTimesMs);

      final stale = db.getTrackAnalysis('t_cache', 1000);
      expect(stale, isNull);
    });
  });
}
