import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/models/track.dart';
import '../core/models/track_analysis.dart';
import '../data/jukebox_database.dart';
import 'loudness_analyzer.dart';

/// Analyzes full-song audio into clearly separated bands:
/// - **Bass** (< 180 Hz, 4th-order Butterworth low-pass)
/// - **Vocals** (multi-feature Singing Voice Detection: stereo center-channel extraction,
///   HPSS horizontal median filtering, spectral flatness / tonality, dual-formant balance,
///   3–8 Hz syllable modulation, and phrase-level confidence gating)
/// - **Instruments** (non-bass > 180 Hz wide stereo + upper mids/highs damped during active vocals)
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
  static const int _analysisSampleRate = 16000;
  static const int _defaultBinDurationMs = 150;
  static const int _fftSize = 512; // 31.25 Hz / bin at 16 kHz
  static const int _vocalHopMs = 50; // 20 Hz frame rate (3 frames per 150 ms bin)

  final LinkedHashMap<String, TrackAnalysis> _memoryCache =
      LinkedHashMap<String, TrackAnalysis>();
  final Map<String, Future<TrackAnalysis?>> _inFlight = {};
  Future<void> _serialQueue = Future<void>.value();

  Future<T> _enqueueSerial<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _serialQueue = _serialQueue.then((_) async {
      try {
        completer.complete(await task());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<TrackAnalysis?> analyzeTrack(
    Track track, {
    int? knownDurationMs,
  }) async {
    final cachedMem = _memoryCache[track.id];
    if (cachedMem != null && cachedMem.fileMtimeMs == track.fileMtimeMs) {
      _memoryCache.remove(track.id);
      _memoryCache[track.id] = cachedMem;
      return cachedMem;
    }

    final cachedDb = database.getTrackAnalysis(track.id, track.fileMtimeMs);
    if (cachedDb != null) {
      _putMemoryCache(track.id, cachedDb);
      return cachedDb;
    }

    final existingFuture = _inFlight[track.id];
    if (existingFuture != null) {
      return existingFuture;
    }

    final future = _enqueueSerial(
      () => _runAnalysis(track, knownDurationMs: knownDurationMs),
    );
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
          '-threads',
          '1',
          '-i',
          track.filePath,
          '-ac',
          '2',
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
        if (raw.length >= 8) {
          final pcmBytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
          final id = track.id;
          final mtime = track.fileMtimeMs;
          analysis = await Isolate.run(
            () => analyzePcm16Stereo(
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
      if (analysis.integratedLufs != null) {
        final gainDb = LoudnessAnalyzer.computeReplayGainDb(
          analysis.integratedLufs!,
        );
        database.updateTrackReplayGain(track.id, gainDb);
      }
    }
    return analysis;
  }

  /// Pure-Dart multi-feature Singing Voice Detection + Bass/Instruments separation
  /// on little-endian signed 16-bit interleaved **stereo** PCM bytes.
  static TrackAnalysis analyzePcm16Stereo(
    Uint8List pcm16Bytes, {
    required int sampleRate,
    required String trackId,
    required int fileMtimeMs,
    int binDurationMs = 150,
  }) =>
      _analyzePcm16(
        pcm16Bytes,
        sampleRate: sampleRate,
        trackId: trackId,
        fileMtimeMs: fileMtimeMs,
        binDurationMs: binDurationMs,
        isStereo: true,
      );

  /// Pure-Dart multi-feature Singing Voice Detection + Bass/Instruments separation
  /// on little-endian signed 16-bit **mono** PCM bytes.
  static TrackAnalysis analyzePcm16Mono(
    Uint8List pcm16Bytes, {
    required int sampleRate,
    required String trackId,
    required int fileMtimeMs,
    int binDurationMs = 150,
  }) =>
      _analyzePcm16(
        pcm16Bytes,
        sampleRate: sampleRate,
        trackId: trackId,
        fileMtimeMs: fileMtimeMs,
        binDurationMs: binDurationMs,
        isStereo: false,
      );

  static TrackAnalysis _analyzePcm16(
    Uint8List pcm16Bytes, {
    required int sampleRate,
    required String trackId,
    required int fileMtimeMs,
    required int binDurationMs,
    required bool isStereo,
  }) {
    final bytesPerFrame = isStereo ? 4 : 2;
    final sampleCount = pcm16Bytes.length ~/ bytesPerFrame;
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

    final midBuf = Float32List(sampleCount);
    final sideBuf = Float32List(sampleCount);
    final bassSumSq = Float64List(binCount);
    final sideHighSumSq = Float64List(binCount);
    final midHighSumSq = Float64List(binCount);
    final midBandSumSq = Float64List(binCount);
    final fullSumSq = Float64List(binCount);
    final binHits = Int32List(binCount);

    final hopBassSq = Float64List(hopCount);
    final hopMidHighSq = Float64List(hopCount);
    final hopHits = Int32List(hopCount);

    // 4th-order Butterworth filters (two cascaded 2nd-order stages) for crisp bass/non-bass split.
    final sr = sampleRate.toDouble();
    final bassLp1 = _Biquad.lowPass(sr, 180.0, 0.7071);
    final bassLp2 = _Biquad.lowPass(sr, 180.0, 0.7071);
    final sideHp1 = _Biquad.highPass(sr, 180.0, 0.7071);
    final sideHp2 = _Biquad.highPass(sr, 180.0, 0.7071);
    final midBandHp1 = _Biquad.highPass(sr, 180.0, 0.7071);
    final midBandHp2 = _Biquad.highPass(sr, 180.0, 0.7071);
    final midBandLp = _Biquad.lowPass(sr, math.min(3600.0, sr * 0.45), 0.7071);
    final midHighHp = _Biquad.highPass(sr, math.min(3600.0, sr * 0.45), 0.7071);

    final data = ByteData.sublistView(pcm16Bytes);
    const inv32768 = 1.0 / 32768.0;
    var totalMidSq = 0.0;
    var totalSideSq = 0.0;

    for (var i = 0; i < sampleCount; i++) {
      final double mid;
      final double side;
      final double framePower;
      if (isStereo) {
        final l = data.getInt16(i * 4, Endian.little) * inv32768;
        final r = data.getInt16(i * 4 + 2, Endian.little) * inv32768;
        mid = 0.5 * (l + r);
        side = 0.5 * (l - r);
        framePower = 0.5 * (l * l + r * r);
      } else {
        mid = data.getInt16(i * 2, Endian.little) * inv32768;
        side = 0.0;
        framePower = mid * mid;
      }
      midBuf[i] = mid;
      sideBuf[i] = side;
      totalMidSq += mid * mid;
      totalSideSq += side * side;

      final b = bassLp2.process(bassLp1.process(mid));
      final sh = sideHp2.process(sideHp1.process(side));
      final mb = midBandLp.process(midBandHp2.process(midBandHp1.process(mid)));
      final mh = midHighHp.process(mid);

      final binIdx = i ~/ binSamples;
      bassSumSq[binIdx] += b * b;
      sideHighSumSq[binIdx] += sh * sh;
      midBandSumSq[binIdx] += mb * mb;
      midHighSumSq[binIdx] += mh * mh;
      fullSumSq[binIdx] += framePower;
      binHits[binIdx]++;

      final hopIdx = i ~/ hopSamples;
      hopBassSq[hopIdx] += b * b;
      hopMidHighSq[hopIdx] += mb * mb + mh * mh;
      hopHits[hopIdx]++;
    }

    final isEffectivelyMono =
        !isStereo || math.sqrt(totalSideSq) < 0.02 * math.sqrt(totalMidSq);

    final bassRms = Float64List(binCount);
    final sideHighRms = Float64List(binCount);
    final midBandRms = Float64List(binCount);
    final midHighRms = Float64List(binCount);
    final rmsDbBins = Uint8List(binCount);
    for (var i = 0; i < binCount; i++) {
      final n = math.max(1, binHits[i]);
      bassRms[i] = math.sqrt(bassSumSq[i] / n);
      sideHighRms[i] = math.sqrt(sideHighSumSq[i] / n);
      midBandRms[i] = math.sqrt(midBandSumSq[i] / n);
      midHighRms[i] = math.sqrt(midHighSumSq[i] / n);
      final fullRms = math.sqrt(fullSumSq[i] / n);
      final db = fullRms <= 1e-5
          ? TrackAnalysis.minDb
          : (20.0 * math.log(fullRms) / math.ln10);
      rmsDbBins[i] = TrackAnalysis.encodeDb(db);
    }

    // Multi-feature Singing Voice Detection via 512-pt Hann STFT at 50 ms hops.
    final vocalActivity = _detectVocalActivity(
      midBuf: midBuf,
      sideBuf: sideBuf,
      sampleRate: sampleRate,
      binDurationMs: binDurationMs,
      binCount: binCount,
      isEffectivelyMono: isEffectivelyMono,
    );

    // Clear separation: Instruments = wide stereo (>180 Hz) + highs (>3.6 kHz)
    // + mid non-bass damped during active singing.
    final instRms = Float64List(binCount);
    for (var i = 0; i < binCount; i++) {
      final vocFrac = vocalActivity[i] / 255.0;
      final midDamped = midBandRms[i] * (1.0 - 0.75 * vocFrac);
      instRms[i] = math.sqrt(
        sideHighRms[i] * sideHighRms[i] +
            midHighRms[i] * midHighRms[i] +
            midDamped * midDamped,
      );
    }

    final bassBins = _normalizeToUint8(bassRms);
    final instrumentBins = _normalizeToUint8(instRms);

    // Rhythmic energy envelope at 50 Hz (20 ms hops) for beat-aware blendover.
    final energy = Float64List(hopCount);
    for (var k = 0; k < hopCount; k++) {
      final n = math.max(1, hopHits[k]);
      final br = math.sqrt(hopBassSq[k] / n);
      final mr = math.sqrt(hopMidHighSq[k] / n);
      energy[k] = 0.72 * br + 0.28 * mr;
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
    final integratedLufs = LoudnessAnalyzer.measureIntegratedLufsPcm16(
      pcm16Bytes,
      sampleRate: sampleRate,
      isStereo: isStereo,
    );

    return TrackAnalysis(
      trackId: trackId,
      fileMtimeMs: fileMtimeMs,
      durationMs: durationMs,
      binDurationMs: binDurationMs,
      bpm: bpm,
      beatStartMs: beatStartMs,
      beatEndMs: beatEndMs,
      bassBins: bassBins,
      vocalBins: vocalActivity,
      instrumentBins: instrumentBins,
      rmsDbBins: rmsDbBins,
      integratedLufs: integratedLufs,
      beatTimesMs: beatTimesMs,
    );
  }

  /// Multi-feature Singing Voice Detection:
  /// 1. Stereo center-channel spectral extraction (`max(0, |X_mid|^2 - 1.15 * |X_side|^2)`)
  /// 2. HPSS temporal horizontal median filtering across 7 frames (~350 ms)
  /// 3. Spectral flatness measure (Wiener entropy) to isolate tonal harmonic singing
  /// 4. Dual-formant balance (300–1300 Hz vs 1300–3400 Hz) + bass dominance rejection
  /// 5. 3–8 Hz syllable modulation envelope fluctuation boost
  /// 6. Phrase-level smoothing (5-bin median + 3-bin average) & strict confidence gate
  static Uint8List _detectVocalActivity({
    required Float32List midBuf,
    required Float32List sideBuf,
    required int sampleRate,
    required int binDurationMs,
    required int binCount,
    required bool isEffectivelyMono,
  }) {
    final sampleCount = midBuf.length;
    final fftHop = math.max(1, (sampleRate * _vocalHopMs) ~/ 1000);
    final frameCount = math.max(1, (sampleCount + fftHop - 1) ~/ fftHop);
    final binHz = sampleRate / _fftSize;

    final kBassHigh = math.max(1, (180.0 / binHz).round()).clamp(1, _fftSize ~/ 2);
    final kVocLow = math.max(2, (300.0 / binHz).round()).clamp(2, _fftSize ~/ 2 - 2);
    final kFormantSplit =
        (1300.0 / binHz).round().clamp(kVocLow + 1, _fftSize ~/ 2 - 1);
    final kVocHigh =
        (3400.0 / binHz).round().clamp(kFormantSplit + 1, _fftSize ~/ 2);
    final nVocBins = math.max(1, kVocHigh - kVocLow + 1);
    final splitOffset = kFormantSplit - kVocLow;

    final window = Float64List(_fftSize);
    for (var i = 0; i < _fftSize; i++) {
      window[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (_fftSize - 1)));
    }

    final midReal = Float64List(_fftSize);
    final midImag = Float64List(_fftSize);
    final sideReal = Float64List(_fftSize);
    final sideImag = Float64List(_fftSize);

    // Center-channel power spectrogram stored flat: frame * nVocBins + binOffset.
    final centerSpec = Float32List(frameCount * nVocBins);
    final frameMidVocE = Float64List(frameCount);
    final frameSideVocE = Float64List(frameCount);
    final frameBassE = Float64List(frameCount);

    for (var f = 0; f < frameCount; f++) {
      final start = f * fftHop - (_fftSize ~/ 2) + (fftHop ~/ 2);
      for (var i = 0; i < _fftSize; i++) {
        final idx = start + i;
        final w = window[i];
        if (idx >= 0 && idx < sampleCount) {
          midReal[i] = midBuf[idx] * w;
          sideReal[i] = isEffectivelyMono ? 0.0 : sideBuf[idx] * w;
        } else {
          midReal[i] = 0.0;
          sideReal[i] = 0.0;
        }
        midImag[i] = 0.0;
        sideImag[i] = 0.0;
      }

      _fftInPlace(midReal, midImag);
      if (!isEffectivelyMono) {
        _fftInPlace(sideReal, sideImag);
      }

      var bassE = 0.0;
      for (var k = 1; k <= kBassHigh; k++) {
        bassE += midReal[k] * midReal[k] + midImag[k] * midImag[k];
      }
      frameBassE[f] = bassE;

      var midVocE = 0.0;
      var sideVocE = 0.0;
      final base = f * nVocBins;
      for (var b = 0; b < nVocBins; b++) {
        final k = kVocLow + b;
        final pm = midReal[k] * midReal[k] + midImag[k] * midImag[k];
        final ps = isEffectivelyMono
            ? 0.0
            : sideReal[k] * sideReal[k] + sideImag[k] * sideImag[k];
        midVocE += pm;
        sideVocE += ps;
        final pc = isEffectivelyMono ? pm : math.max(0.0, pm - 1.15 * ps);
        centerSpec[base + b] = pc.toDouble();
      }
      frameMidVocE[f] = midVocE;
      frameSideVocE[f] = sideVocE;
    }

    // 2. HPSS horizontal median filtering across 7 frames (~350 ms) per bin.
    const medianRadius = 3;
    final scratch = List<double>.filled(medianRadius * 2 + 1, 0.0);
    final frameHarmE = Float64List(frameCount);
    final frameHarmAmp = Float64List(frameCount);
    final frameTonality = Float64List(frameCount);
    final frameFormantBal = Float64List(frameCount);
    final harmRow = Float64List(nVocBins);
    const eps = 1e-12;

    for (var f = 0; f < frameCount; f++) {
      var eLow = 0.0;
      var eHigh = 0.0;
      var logSum = 0.0;
      var linSum = 0.0;
      final fStart = math.max(0, f - medianRadius);
      final fEnd = math.min(frameCount - 1, f + medianRadius);
      final winLen = fEnd - fStart + 1;

      for (var b = 0; b < nVocBins; b++) {
        var count = 0;
        for (var j = fStart; j <= fEnd; j++) {
          scratch[count++] = centerSpec[j * nVocBins + b];
        }
        // Simple insertion sort on small 7-element window.
        for (var a = 1; a < count; a++) {
          final key = scratch[a];
          var j = a - 1;
          while (j >= 0 && scratch[j] > key) {
            scratch[j + 1] = scratch[j];
            j--;
          }
          scratch[j + 1] = key;
        }
        final h = scratch[winLen ~/ 2];
        harmRow[b] = h;
        linSum += h;
        logSum += math.log(h + eps);
        if (b < splitOffset) {
          eLow += h;
        } else {
          eHigh += h;
        }
      }

      final eTotal = linSum;
      frameHarmE[f] = eTotal;
      frameHarmAmp[f] = math.sqrt(eTotal / nVocBins);

      // 3. Spectral flatness measure (Wiener entropy).
      final arithMean = (linSum / nVocBins) + eps;
      final geoMean = math.exp(logSum / nVocBins);
      final sfm = (geoMean / arithMean).clamp(0.0, 1.0);
      frameTonality[f] = (1.0 - sfm / 0.48).clamp(0.0, 1.0);

      // 4. Dual-formant balance between 300–1300 Hz and 1300–3400 Hz.
      frameFormantBal[f] =
          ((2.0 * math.sqrt(eLow * eHigh)) / (eLow + eHigh + eps))
              .clamp(0.0, 1.0);
    }

    // 5. Syllable modulation (3–8 Hz envelope fluctuation over ~0.6 s window).
    const modHalfWin = 6; // ±300 ms at 20 Hz frame rate
    final rawFrameScore = Float64List(frameCount);
    for (var f = 0; f < frameCount; f++) {
      final start = math.max(0, f - modHalfWin);
      final end = math.min(frameCount - 1, f + modHalfWin);
      final count = end - start + 1;
      var mean = 0.0;
      for (var j = start; j <= end; j++) {
        mean += frameHarmAmp[j];
      }
      mean /= count;
      var varSum = 0.0;
      for (var j = start; j <= end; j++) {
        final d = frameHarmAmp[j] - mean;
        varSum += d * d;
      }
      final stdDev = math.sqrt(varSum / count);
      final cv = mean > 1e-6 ? (stdDev / mean) : 0.0;
      final modScore = 0.25 + 0.75 * (cv / 0.22).clamp(0.0, 1.0);

      final bassRatio = frameBassE[f] / (frameBassE[f] + frameHarmE[f] + eps);
      final notBassOnly =
          (1.0 - math.max(0.0, (bassRatio - 0.65) / 0.30)).clamp(0.0, 1.0);

      final centerRatio = isEffectivelyMono
          ? 1.0
          : (((frameMidVocE[f] /
                          (frameMidVocE[f] + 1.5 * frameSideVocE[f] + eps)) -
                      0.30) /
                  0.50)
              .clamp(0.0, 1.0);

      rawFrameScore[f] = frameHarmAmp[f] *
          frameTonality[f] *
          (0.25 + 0.75 * frameFormantBal[f]) *
          centerRatio *
          notBassOnly *
          modScore;
    }

    // Aggregate frames to timeline bins (default 150 ms).
    final binScores = Float64List(binCount);
    final binCounts = Int32List(binCount);
    for (var f = 0; f < frameCount; f++) {
      final tMs = f * _vocalHopMs;
      final b = (tMs ~/ binDurationMs).clamp(0, binCount - 1);
      binScores[b] += rawFrameScore[f];
      binCounts[b]++;
    }
    for (var i = 0; i < binCount; i++) {
      if (binCounts[i] > 0) {
        binScores[i] /= binCounts[i];
      }
    }

    // 6. Phrase-level smoothing: 5-bin (750 ms) median + 3-bin moving average.
    final medSmoothed = Float64List(binCount);
    final medWin = <double>[];
    for (var i = 0; i < binCount; i++) {
      medWin.clear();
      final s = math.max(0, i - 2);
      final e = math.min(binCount - 1, i + 2);
      for (var j = s; j <= e; j++) {
        medWin.add(binScores[j]);
      }
      medWin.sort();
      medSmoothed[i] = medWin[medWin.length ~/ 2];
    }

    final smoothed = Float64List(binCount);
    for (var i = 0; i < binCount; i++) {
      final a = medSmoothed[math.max(0, i - 1)];
      final b = medSmoothed[i];
      final c = medSmoothed[math.min(binCount - 1, i + 1)];
      smoothed[i] = 0.25 * a + 0.50 * b + 0.25 * c;
    }

    // Absolute floor suppresses pure-instrumental tracks; relative gate drops quiet bleed.
    final p98 = _percentile(smoothed, 0.98);
    final out = Uint8List(binCount);
    if (p98 < 0.008) {
      return out;
    }
    final ref = p98;
    for (var i = 0; i < binCount; i++) {
      final norm = (smoothed[i] / ref).clamp(0.0, 1.0);
      if (smoothed[i] < 0.008 || norm < 0.14) {
        out[i] = 0;
      } else {
        final scaled = ((norm - 0.14) / 0.86).clamp(0.0, 1.0);
        final curved = math.pow(scaled, 0.72).toDouble();
        out[i] = (24 + curved * 231.0).round().clamp(0, 255);
      }
    }
    return out;
  }

  /// Iterative radix-2 Cooley-Tukey in-place complex FFT (`n` must be power of 2).
  static void _fftInPlace(Float64List real, Float64List imag) {
    final n = real.length;
    var j = 0;
    for (var i = 0; i < n; i++) {
      if (i < j) {
        final tr = real[i];
        real[i] = real[j];
        real[j] = tr;
        final ti = imag[i];
        imag[i] = imag[j];
        imag[j] = ti;
      }
      var m = n >> 1;
      while (m >= 1 && j >= m) {
        j -= m;
        m >>= 1;
      }
      j += m;
    }

    for (var len = 2; len <= n; len <<= 1) {
      final halfLen = len >> 1;
      final angle = -2.0 * math.pi / len;
      final wLenR = math.cos(angle);
      final wLenI = math.sin(angle);
      for (var i = 0; i < n; i += len) {
        var wR = 1.0;
        var wI = 0.0;
        for (var k = 0; k < halfLen; k++) {
          final uR = real[i + k];
          final uI = imag[i + k];
          final idx2 = i + k + halfLen;
          final vR = real[idx2] * wR - imag[idx2] * wI;
          final vI = real[idx2] * wI + imag[idx2] * wR;
          real[i + k] = uR + vR;
          imag[i + k] = uI + vI;
          real[idx2] = uR - vR;
          imag[idx2] = uI - vI;
          final nextWR = wR * wLenR - wI * wLenI;
          wI = wR * wLenI + wI * wLenR;
          wR = nextWR;
        }
      }
    }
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
    final rmsDb = Uint8List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      final n = (rms[i] / ref).clamp(0.0, 1.0);
      final v = (math.pow(n, 0.75) * 255.0).round().clamp(0, 255);
      bass[i] = v;
      vocal[i] = 0; // Do not fake vocal presence without spectral/stereo analysis.
      inst[i] = (v * 0.65).round().clamp(0, 255);
      final amp = rms[i];
      final db = amp <= 1e-5
          ? TrackAnalysis.minDb
          : (20.0 * math.log(amp) / math.ln10);
      rmsDb[i] = TrackAnalysis.encodeDb(db);
    }

    const thresh = 0.28;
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
      beatEndMs:
          (endIdx * binDurMs).clamp((durationMs * 0.55).round(), durationMs),
      bassBins: bass,
      vocalBins: vocal,
      instrumentBins: inst,
      rmsDbBins: rmsDb,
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
