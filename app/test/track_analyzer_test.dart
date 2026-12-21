import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/track_analyzer.dart';
import 'package:guidos_jukebox/core/models/track.dart';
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

Uint8List _synthesizeStereoTestTrack({
  required int sampleRate,
  required double totalSec,
  required double vocalStartSec,
  required double vocalEndSec,
}) {
  final totalSamples = (sampleRate * totalSec).round();
  final byteData = ByteData(totalSamples * 4);
  const beatPeriod = 0.5; // 120 BPM

  for (var i = 0; i < totalSamples; i++) {
    final t = i / sampleRate;
    var left = 0.0;
    var right = 0.0;

    // 80 Hz center bass kick drum across the whole track.
    final phase = t % beatPeriod;
    if (phase < 0.14) {
      final kick = 0.48 * math.exp(-phase * 22.0) * math.sin(2 * math.pi * 80.0 * phase);
      left += kick;
      right += kick;
    }

    // Wide-panned stereo instruments (opposite phase/frequencies so Mid cancels out).
    final instL = 0.18 * math.sin(2 * math.pi * 520.0 * t) +
        0.14 * math.sin(2 * math.pi * 4100.0 * t);
    final instR = 0.18 * math.sin(2 * math.pi * 780.0 * t) +
        0.14 * math.sin(2 * math.pi * 4300.0 * t);
    left += instL;
    right += instR;

    // Center-panned harmonic singing voice with 5 Hz syllable modulation during vocal window.
    if (t >= vocalStartSec && t <= vocalEndSec) {
      final env = 0.45 + 0.55 * math.sin(2 * math.pi * 5.0 * t).abs();
      final voice = env *
          (0.16 * math.sin(2 * math.pi * 320.0 * t) +
              0.15 * math.sin(2 * math.pi * 640.0 * t) +
              0.12 * math.sin(2 * math.pi * 960.0 * t) +
              0.12 * math.sin(2 * math.pi * 1550.0 * t) +
              0.10 * math.sin(2 * math.pi * 2250.0 * t) +
              0.08 * math.sin(2 * math.pi * 2850.0 * t));
      left += voice;
      right += voice;
    }

    byteData.setInt16(
      i * 4,
      (left.clamp(-1.0, 1.0) * 32767.0).round(),
      Endian.little,
    );
    byteData.setInt16(
      i * 4 + 2,
      (right.clamp(-1.0, 1.0) * 32767.0).round(),
      Endian.little,
    );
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

      final introIdx = (1500 / analysis.binDurationMs).round();
      final bodyIdx = (9000 / analysis.binDurationMs).round();
      expect(analysis.bassBins[bodyIdx], greaterThan(analysis.bassBins[introIdx]));
      expect(
        analysis.instrumentBins[bodyIdx],
        greaterThan(analysis.instrumentBins[introIdx]),
      );
    });
  });

  group('TrackAnalyzer.analyzePcm16Stereo', () {
    test(
        'rejects wide stereo instruments and kick drum while detecting center singing voice',
        () {
      const sr = 16000;
      final pcm = _synthesizeStereoTestTrack(
        sampleRate: sr,
        totalSec: 12.0,
        vocalStartSec: 5.0,
        vocalEndSec: 10.0,
      );

      final analysis = TrackAnalyzer.analyzePcm16Stereo(
        pcm,
        sampleRate: sr,
        trackId: 'stereo_svd',
        fileMtimeMs: 54321,
        binDurationMs: 150,
      );

      expect(analysis.isMultiBand, isTrue);

      double meanRange(Uint8List bins, int startMs, int endMs) {
        final s = (startMs / analysis.binDurationMs).round().clamp(0, bins.length - 1);
        final e = (endMs / analysis.binDurationMs).round().clamp(s + 1, bins.length);
        var sum = 0.0;
        for (var i = s; i < e; i++) {
          sum += bins[i];
        }
        return sum / (e - s);
      }

      final instVocal = meanRange(analysis.vocalBins, 1200, 4000);
      final singVocal = meanRange(analysis.vocalBins, 5800, 9200);
      final instBass = meanRange(analysis.bassBins, 1200, 4000);
      final instRest = meanRange(analysis.instrumentBins, 1200, 4000);

      // Kick pulses 140 ms per 500 ms beat so mean energy is ~95 while peak bins approach 255.
      expect(instBass, greaterThan(60));
      expect(instRest, greaterThan(100));
      expect(instVocal, lessThan(20));
      expect(singVocal, greaterThan(120));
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

  group('TrackAnalyzer serial queue', () {
    test('executes concurrent analyzeTrack calls strictly one at a time',
        () async {
      final db = JukeboxDatabase.inMemory();
      addTearDown(db.close);

      var activeRuns = 0;
      var maxConcurrent = 0;
      final events = <String>[];

      final analyzer = TrackAnalyzer(
        database: db,
        fallbackSampleReader: (path, bins) async {
          activeRuns++;
          if (activeRuns > maxConcurrent) {
            maxConcurrent = activeRuns;
          }
          events.add('start:$path');
          await Future<void>.delayed(const Duration(milliseconds: 25));
          events.add('end:$path');
          activeRuns--;
          return Float32List.fromList(List<double>.filled(16, 0.5));
        },
      );

      final t1 = const Track(
        id: 'seq_1',
        filePath: '__nonexistent_seq_1.mp3',
        title: 'One',
        artist: 'A',
        album: '',
        genre: '',
        durationMs: 10000,
        addedAtMs: 1,
      );
      final t2 = const Track(
        id: 'seq_2',
        filePath: '__nonexistent_seq_2.mp3',
        title: 'Two',
        artist: 'B',
        album: '',
        genre: '',
        durationMs: 10000,
        addedAtMs: 2,
      );

      final results = await Future.wait([
        analyzer.analyzeTrack(t1),
        analyzer.analyzeTrack(t2),
      ]);

      expect(results[0], isNotNull);
      expect(results[1], isNotNull);
      expect(maxConcurrent, 1);
      expect(events, [
        'start:__nonexistent_seq_1.mp3',
        'end:__nonexistent_seq_1.mp3',
        'start:__nonexistent_seq_2.mp3',
        'end:__nonexistent_seq_2.mp3',
      ]);
    });
  });
}
