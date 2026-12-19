import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/models/track.dart';
import '../core/models/track_analysis.dart';
import '../data/jukebox_database.dart';

/// Analyzes full-song audio into 3 frequency bands (bass / vocals / instruments)
/// plus rhythmic beat boundaries for beat-aware crossfade planning.
class TrackAnalyzer {
  TrackAnalyzer({
    required this.database,
    this.fallbackSampleReader,
  });

  final JukeboxDatabase database;
  final Future<Float32List> Function(String path, int bins)?
      fallbackSampleReader;

  static const int _maxMemoryCache = 16;
  static const int _analysisSampleRate = 11025;
  static const int _defaultBinDurationMs = 150;

  final LinkedHashMap<String, TrackAnalysis> _memoryCache =
      LinkedHashMap<String, TrackAnalysis>();
  final Map<String, Future<TrackAnalysis?>> _inFlight = {};

  Future<TrackAnalysis?> analyzeTrack(
    Track track, {
    int? knownDurationMs,
  }) async {
    final cachedMem = _memoryCache[track.id];
    if (cachedMem != null && cachedMem.fileMtimeMs == track.fileMtimeMs) {
      // Refresh LRU ordering.
      _memoryCache.remove(track.id);
      _memoryCache[track.id] = cachedMem;
      return cachedMem;
    }

    final existingFuture = _inFlight[track.id];
    if (existingFuture != null) {
      return existingFuture;
    }

    final future = _runAnalysis(track, knownDurationMs: knownDurationMs);
    _inFlight[track.id] = future;
    try {
      final result = await future;
      if (result != null) {
        _putMemoryCache(track.id, result);
      }
      return result;
    } finally {
      _inFlight.remove(track.id);
    }
  }

  void _putMemoryCache(String id, TrackAnalysis analysis) {
    _memoryCache.remove(id);
    _memoryCache[id] = analysis;
    while (_memoryCache.length > _maxMemoryCache) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  Future<TrackAnalysis?> _runAnalysis(
    Track track, {
    int? knownDurationMs,
  }) async {
    final cachedDb = database.getTrackAnalysis(track.id, track.fileMtimeMs);
    if (cachedDb != null) {
      return cachedDb;
    }

    TrackAnalysis? analysis;
    try {
      final proc = await Process.run(
        'ffmpeg',
        [
          '-v',
          'error',
          '-i',
          track.filePath,
          '-ac',
          '1',
          '-ar',
          '$_analysisSampleRate',
          '-f',
          's16le',
          'pipe:1',
        ],
        stdoutEncoding: null,
      ).timeout(const Duration(seconds: 15));

      if (proc.exitCode == 0 && proc.stdout is List<int>) {
        final raw = proc.stdout as List<int>;
        if (raw.length >= 4) {
          final pcmBytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
          final id = track.id;
          final mtime = track.fileMtimeMs;
          analysis = await Isolate.run(
            () => analyzePcm16Mono(
              pcmBytes,
              sampleRate: _analysisSampleRate,
              trackId: id,
              fileMtimeMs: mtime,
              binDurationMs: _defaultBinDurationMs,
            ),
          );
        }
      }
    } catch (_) {
      // Fall back to SoLoud RMS envelope when ffmpeg is missing or fails.
    }

    if (analysis == null && fallbackSampleReader != null) {
      try {
        final samples = await fallbackSampleReader!(track.filePath, 600);
        if (samples.isNotEmpty) {
          final dur = (knownDurationMs != null && knownDurationMs > 0)
              ? knownDurationMs
              : track.durationMs;
          analysis = _buildFallbackAnalysis(
            trackId: track.id,
            fileMtimeMs: track.fileMtimeMs,
            durationMs: dur > 0 ? dur : samples.length * 150,
            samples: samples,
          );
        }
      } catch (_) {}
    }

    if (analysis != null) {
      database.saveTrackAnalysis(analysis);
    }
    return analysis;
  }

  /// Pure-Dart 3-band biquad RMS + onset-flux beat detector operating on
  /// little-endian signed 16-bit mono PCM bytes.
  static TrackAnalysis analyzePcm16Mono(
    Uint8List pcm16Bytes, {
    required int sampleRate,
    required String trackId,
    required int fileMtimeMs,
    int binDurationMs = 150,
  }) {
    final sampleCount = pcm16Bytes.length ~/ 2;
    if (sampleCount == 0 || sampleRate <= 0) {
      return TrackAnalysis(
        trackId: trackId,
        fileMtimeMs: fileMtimeMs,
        durationMs: 0,
        binDurationMs: binDurationMs,
        bpm: 0,
        beatStartMs: 0,
        beatEndMs: 0,
        bassBins: Uint8List(0),
        vocalBins: Uint8List(0),
        instrumentBins: Uint8List(0),
        beatTimesMs: const [],
      );
    }

    final durationMs = ((sampleCount * 1000) / sampleRate).round();
    final binSamples = math.max(1, (sampleRate * binDurationMs) ~/ 1000);
    final binCount = math.max(1, (sampleCount + binSamples - 1) ~/ binSamples);

    final hopSamples = math.max(1, (sampleRate * 20) ~/ 1000); // 20 ms / 50 Hz
    final hopCount = math.max(1, (sampleCount + hopSamples - 1) ~/ hopSamples);

    final bassSumSq = Float64List(binCount);
    final vocalSumSq = Float64List(binCount);
    final instSumSq = Float64List(binCount);
    final binHits = Int32List(binCount);

    final hopBassSq = Float64List(hopCount);
    final hopVocalSq = Float64List(hopCount);
    final hopHits = Int32List(hopCount);

    // 2nd-order Butterworth biquad filters at analysis sampleRate.
    final bassFilter = _Biquad.lowPass(sampleRate.toDouble(), 250.0, 0.7071);
    final vocalHp = _Biquad.highPass(sampleRate.toDouble(), 250.0, 0.7071);
    final vocalLp = _Biquad.lowPass(sampleRate.toDouble(), 2500.0, 0.7071);
    final instHp = _Biquad.highPass(sampleRate.toDouble(), 2500.0, 0.7071);

    final data = ByteData.sublistView(pcm16Bytes);
    const inv32768 = 1.0 / 32768.0;

    for (var i = 0; i < sampleCount; i++) {
      final raw = data.getInt16(i * 2, Endian.little);
      final x = raw * inv32768;

      final b = bassFilter.process(x);
      final v = vocalLp.process(vocalHp.process(x));
      final h = instHp.process(x);

      final binIdx = i ~/ binSamples;
      bassSumSq[binIdx] += b * b;
      vocalSumSq[binIdx] += v * v;
      instSumSq[binIdx] += h * h;
      binHits[binIdx]++;

      final hopIdx = i ~/ hopSamples;
      hopBassSq[hopIdx] += b * b;
      hopVocalSq[hopIdx] += v * v;
      hopHits[hopIdx]++;
    }

    final bassRms = Float64List(binCount);
    final vocalRms = Float64List(binCount);
    final instRms = Float64List(binCount);

    for (var i = 0; i < binCount; i++) {
      final n = math.max(1, binHits[i]);
      bassRms[i] = math.sqrt(bassSumSq[i] / n);
      vocalRms[i] = math.sqrt(vocalSumSq[i] / n);
      instRms[i] = math.sqrt(instSumSq[i] / n);
    }

    final bassBins = _normalizeToUint8(bassRms);
    final vocalBins = _normalizeToUint8(vocalRms);
    final instrumentBins = _normalizeToUint8(instRms);

    // Rhythmic energy envelope at 50 Hz (20 ms hops).
    final energy = Float64List(hopCount);
    for (var k = 0; k < hopCount; k++) {
      final n = math.max(1, hopHits[k]);
      final br = math.sqrt(hopBassSq[k] / n);
      final vr = math.sqrt(hopVocalSq[k] / n);
      energy[k] = 0.72 * br + 0.28 * vr;
    }

    final flux = Float64List(hopCount);
    for (var k = 1; k < hopCount; k++) {
      final diff = energy[k] - energy[k - 1];
      flux[k] = diff > 0 ? diff : 0.0;
    }

    final p90Flux = _percentile(flux, 0.90);
    final minFloor = math.max(0.008, p90Flux * 0.35);

    const halfWindow = 25; // ±500 ms
    const refractoryMs = 280;
    final hopMs = (hopSamples * 1000.0) / sampleRate;
    final beatTimesMs = <int>[];
    var lastBeatMs = -refractoryMs;

    for (var k = 1; k < hopCount - 1; k++) {
      final fk = flux[k];
      if (fk < flux[k - 1] || fk <= flux[k + 1]) continue;
      if (fk <= minFloor) continue;

      final start = math.max(0, k - halfWindow);
      final end = math.min(hopCount, k + halfWindow + 1);
      final count = end - start;
      var sum = 0.0;
      for (var j = start; j < end; j++) {
        sum += flux[j];
      }
      final mean = sum / count;
      var varSum = 0.0;
      for (var j = start; j < end; j++) {
        final d = flux[j] - mean;
        varSum += d * d;
      }
      final stdDev = math.sqrt(varSum / count);
      if (fk <= mean + 1.35 * stdDev) continue;

      final tMs = (k * hopMs).round();
      if (tMs - lastBeatMs >= refractoryMs) {
        beatTimesMs.add(tMs);
        lastBeatMs = tMs;
      }
    }

    final bpm = _estimateBpm(beatTimesMs);
    final (beatStartMs, beatEndMs) =
        _computeBeatBoundaries(beatTimesMs, durationMs);

    return TrackAnalysis(
      trackId: trackId,
      fileMtimeMs: fileMtimeMs,
      durationMs: durationMs,
      binDurationMs: binDurationMs,
      bpm: bpm,
      beatStartMs: beatStartMs,
      beatEndMs: beatEndMs,
      bassBins: bassBins,
      vocalBins: vocalBins,
      instrumentBins: instrumentBins,
      beatTimesMs: beatTimesMs,
    );
  }

  static double _estimateBpm(List<int> beatTimesMs) {
    if (beatTimesMs.length < 5) return 0.0;
    final intervals = <double>[];
    for (var i = 1; i < beatTimesMs.length; i++) {
      final ibi = beatTimesMs[i] - beatTimesMs[i - 1];
      if (ibi >= 333 && ibi <= 1000) {
        intervals.add(ibi.toDouble());
      }
    }
    if (intervals.length < 4) return 0.0;
    intervals.sort();
    final mid = intervals.length ~/ 2;
    final medianIbi = intervals.length.isOdd
        ? intervals[mid]
        : (intervals[mid - 1] + intervals[mid]) / 2.0;
    return (60000.0 / medianIbi).clamp(60.0, 180.0);
  }

  static (int, int) _computeBeatBoundaries(
    List<int> beatTimesMs,
    int durationMs,
  ) {
    if (beatTimesMs.isEmpty || durationMs <= 0) {
      return (0, math.max(0, durationMs));
    }

    // First sustained rhythmic beat: >= 2 follow-up beats within [280ms, 3500ms].
    int? startCandidate;
    for (var i = 0; i < beatTimesMs.length; i++) {
      final t = beatTimesMs[i];
      var followers = 0;
      for (var j = i + 1; j < beatTimesMs.length; j++) {
        final dt = beatTimesMs[j] - t;
        if (dt > 3500) break;
        if (dt >= 280) followers++;
      }
      if (followers >= 2) {
        startCandidate = t;
        break;
      }
    }
    final maxStart = (durationMs * 0.45).round();
    final beatStartMs = (startCandidate ?? beatTimesMs.first).clamp(0, maxStart);

    // Last sustained rhythmic beat: >= 2 prior beats within [280ms, 3500ms].
    int? endCandidate;
    for (var i = beatTimesMs.length - 1; i >= 0; i--) {
      final t = beatTimesMs[i];
      var priors = 0;
      for (var j = i - 1; j >= 0; j--) {
        final dt = t - beatTimesMs[j];
        if (dt > 3500) break;
        if (dt >= 280) priors++;
      }
      if (priors >= 2) {
        endCandidate = t;
        break;
      }
    }
    final minEnd = (durationMs * 0.55).round();
    final beatEndMs = (endCandidate ?? beatTimesMs.last).clamp(minEnd, durationMs);

    return (beatStartMs, beatEndMs);
  }

  static Uint8List _normalizeToUint8(Float64List rms) {
    if (rms.isEmpty) return Uint8List(0);
    final ref = math.max(0.02, _percentile(rms, 0.98));
    final out = Uint8List(rms.length);
    for (var i = 0; i < rms.length; i++) {
      final norm = (rms[i] / ref).clamp(0.0, 1.0);
      final curved = math.pow(norm, 0.72).toDouble();
      out[i] = (curved * 255.0).round().clamp(0, 255);
    }
    return out;
  }

  static double _percentile(Float64List values, double p) {
    if (values.isEmpty) return 0.0;
    final copy = List<double>.from(values)..sort();
    final idx = ((copy.length - 1) * p.clamp(0.0, 1.0)).round();
    return copy[idx];
  }

  static TrackAnalysis _buildFallbackAnalysis({
    required String trackId,
    required int fileMtimeMs,
    required int durationMs,
    required Float32List samples,
  }) {
    final rms = Float64List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      rms[i] = samples[i].abs().toDouble();
    }
    final ref = math.max(0.02, _percentile(rms, 0.98));
    final bass = Uint8List(samples.length);
    final vocal = Uint8List(samples.length);
    final inst = Uint8List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      final n = (rms[i] / ref).clamp(0.0, 1.0);
      final v = (math.pow(n, 0.75) * 255.0).round().clamp(0, 255);
      bass[i] = v;
      vocal[i] = (v * 0.72).round().clamp(0, 255);
      inst[i] = (v * 0.45).round().clamp(0, 255);
    }

    // Approximate rhythmic boundaries from RMS rise/fall thresholds.
    final thresh = 0.28;
    final binDurMs =
        samples.isNotEmpty ? math.max(1, durationMs ~/ samples.length) : 150;
    var startIdx = 0;
    for (var i = 0; i < samples.length; i++) {
      if ((rms[i] / ref) >= thresh) {
        startIdx = i;
        break;
      }
    }
    var endIdx = samples.length - 1;
    for (var i = samples.length - 1; i >= 0; i--) {
      if ((rms[i] / ref) >= thresh) {
        endIdx = i;
        break;
      }
    }

    return TrackAnalysis(
      trackId: trackId,
      fileMtimeMs: fileMtimeMs,
      durationMs: durationMs,
      binDurationMs: binDurMs,
      bpm: 0.0,
      beatStartMs: (startIdx * binDurMs).clamp(0, (durationMs * 0.45).round()),
      beatEndMs: (endIdx * binDurMs).clamp((durationMs * 0.55).round(), durationMs),
      bassBins: bass,
      vocalBins: vocal,
      instrumentBins: inst,
      beatTimesMs: const [],
    );
  }
}

class _Biquad {
  _Biquad(this.b0, this.b1, this.b2, this.a1, this.a2);

  factory _Biquad.lowPass(double sampleRate, double cutoffHz, double q) {
    final w0 = 2.0 * math.pi * cutoffHz / sampleRate;
    final cosW0 = math.cos(w0);
    final sinW0 = math.sin(w0);
    final alpha = sinW0 / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _Biquad(
      ((1.0 - cosW0) * 0.5) / a0,
      (1.0 - cosW0) / a0,
      ((1.0 - cosW0) * 0.5) / a0,
      (-2.0 * cosW0) / a0,
      (1.0 - alpha) / a0,
    );
  }

  factory _Biquad.highPass(double sampleRate, double cutoffHz, double q) {
    final w0 = 2.0 * math.pi * cutoffHz / sampleRate;
    final cosW0 = math.cos(w0);
    final sinW0 = math.sin(w0);
    final alpha = sinW0 / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _Biquad(
      ((1.0 + cosW0) * 0.5) / a0,
      (-(1.0 + cosW0)) / a0,
      ((1.0 + cosW0) * 0.5) / a0,
      (-2.0 * cosW0) / a0,
      (1.0 - alpha) / a0,
    );
  }

  final double b0;
  final double b1;
  final double b2;
  final double a1;
  final double a2;
  double _z1 = 0.0;
  double _z2 = 0.0;

  double process(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }
}
