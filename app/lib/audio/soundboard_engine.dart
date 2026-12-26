import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/models/party_curation.dart';

/// Pure-Dart stereo 44.1 kHz 16-bit PCM WAV synthesizer for Host Soundboard jingles.
class SoundboardEngine {
  SoundboardEngine({required this.cacheDirectory});

  final Directory cacheDirectory;
  static const int sampleRate = 44100;

  File jingleFileFor(SoundboardJingleId id) =>
      File(p.join(cacheDirectory.path, 'jingle_${id.name}_v2.wav'));

  /// Generates (once) and returns the cached WAV file for [id].
  Future<File> ensureJingleFile(SoundboardJingleId id) async {
    final file = jingleFileFor(id);
    if (file.existsSync() && file.lengthSync() > 44) {
      return file;
    }
    if (!cacheDirectory.existsSync()) {
      cacheDirectory.createSync(recursive: true);
    }
    final pcm = _synthesize(id);
    final wav = buildWavBytes(pcm, sampleRate: sampleRate);
    await file.writeAsBytes(wav, flush: true);
    return file;
  }

  /// Wraps interleaved stereo signed 16-bit PCM samples in a valid RIFF/WAVE header.
  static Uint8List buildWavBytes(
    Int16List interleavedStereo, {
    int sampleRate = 44100,
  }) {
    final dataBytes = interleavedStereo.length * 2;
    final header = ByteData(44);
    void writeStr(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        header.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeStr(0, 'RIFF');
    header.setUint32(4, 36 + dataBytes, Endian.little);
    writeStr(8, 'WAVE');
    writeStr(12, 'fmt ');
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // audio format = PCM
    header.setUint16(22, 2, Endian.little); // stereo
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 4, Endian.little); // byte rate
    header.setUint16(32, 4, Endian.little); // block align
    header.setUint16(34, 16, Endian.little); // bits per sample
    writeStr(36, 'data');
    header.setUint32(40, dataBytes, Endian.little);

    final out = Uint8List(44 + dataBytes);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataBytes, interleavedStereo.buffer.asUint8List());
    return out;
  }

  Int16List _synthesize(SoundboardJingleId id) {
    final raw = switch (id) {
      SoundboardJingleId.chime => _synthChime(),
      SoundboardJingleId.fanfare => _synthFanfare(),
      SoundboardJingleId.drumroll => _synthDrumroll(),
      SoundboardJingleId.airhorn => _synthAirhorn(),
    };
    return _normalizeAndWarm(raw, drive: 1.45, targetPeak: 0.94);
  }

  /// Normalizes and softly saturates synthesized PCM for strong perceived loudness without clipping.
  static Int16List _normalizeAndWarm(
    Int16List pcm, {
    double drive = 1.45,
    double targetPeak = 0.94,
  }) {
    var peak = 0;
    for (var i = 0; i < pcm.length; i++) {
      final a = pcm[i].abs();
      if (a > peak) peak = a;
    }
    if (peak == 0) return pcm;
    final norm = math.atan(drive);
    final scale = targetPeak * 32767.0;
    final out = Int16List(pcm.length);
    for (var i = 0; i < pcm.length; i++) {
      final x = pcm[i] / peak;
      final warm = math.atan(x * drive) / norm;
      out[i] = (warm * scale).round().clamp(-32767, 32767);
    }
    return out;
  }

  Int16List _synthChime() {
    const durSec = 1.25;
    final frames = (sampleRate * durSec).round();
    final out = Int16List(frames * 2);
    const notes = [(0.0, 523.25), (0.12, 659.25), (0.24, 783.99)];
    for (var i = 0; i < frames; i++) {
      final t = i / sampleRate;
      double l = 0.0;
      double r = 0.0;
      for (var n = 0; n < notes.length; n++) {
        final (start, freq) = notes[n];
        final dt = t - start;
        if (dt < 0) continue;
        final env = math.min(1.0, dt * 80.0) * math.exp(-dt * 4.2);
        final sig = (math.sin(2 * math.pi * freq * dt) * 0.65 +
                math.sin(4 * math.pi * freq * dt) * 0.22 +
                math.sin(6 * math.pi * freq * dt) * 0.13) *
            env *
            0.42;
        final pan = 0.3 + n * 0.2;
        l += sig * (1.0 - pan * 0.45);
        r += sig * (0.55 + pan * 0.45);
      }
      out[i * 2] = (l.clamp(-1.0, 1.0) * 30000).round();
      out[i * 2 + 1] = (r.clamp(-1.0, 1.0) * 30000).round();
    }
    return out;
  }

  Int16List _synthFanfare() {
    const durSec = 1.5;
    final frames = (sampleRate * durSec).round();
    final out = Int16List(frames * 2);
    const notes = [
      (0.0, 523.25),
      (0.11, 659.25),
      (0.22, 783.99),
      (0.35, 1046.50),
    ];
    for (var i = 0; i < frames; i++) {
      final t = i / sampleRate;
      double sum = 0.0;
      for (final (start, freq) in notes) {
        final dt = t - start;
        if (dt < 0) continue;
        final env = math.min(1.0, dt * 90.0) * math.exp(-dt * 3.1);
        final wave = math.sin(2 * math.pi * freq * dt) * 0.55 +
            math.sin(4 * math.pi * freq * dt) * 0.25 +
            math.sin(6 * math.pi * freq * dt) * 0.12;
        sum += wave * env * 0.33;
      }
      final s = (sum.clamp(-1.0, 1.0) * 30000).round();
      out[i * 2] = s;
      out[i * 2 + 1] = s;
    }
    return out;
  }

  Int16List _synthDrumroll() {
    const durSec = 1.8;
    final frames = (sampleRate * durSec).round();
    final out = Int16List(frames * 2);
    final rng = math.Random(42);
    double prevL = 0.0;
    double prevR = 0.0;
    for (var i = 0; i < frames; i++) {
      final t = i / sampleRate;
      double l = 0.0;
      double r = 0.0;
      if (t < 1.15) {
        final crescendo = (t / 1.15) * (t / 1.15);
        final hitPhase = (t * 20.0) % 1.0;
        final pulse = math.exp(-hitPhase * 7.5);
        final nL = rng.nextDouble() * 2.0 - 1.0;
        final nR = rng.nextDouble() * 2.0 - 1.0;
        prevL = prevL * 0.65 + nL * 0.35;
        prevR = prevR * 0.65 + nR * 0.35;
        final tone = math.sin(2 * math.pi * 190.0 * t) * 0.35;
        final amp = crescendo * pulse * 0.68;
        l = (prevL + tone) * amp;
        r = (prevR + tone) * amp;
      } else {
        final dt = t - 1.15;
        final crashEnv = math.exp(-dt * 4.5);
        final nL = rng.nextDouble() * 2.0 - 1.0;
        final nR = rng.nextDouble() * 2.0 - 1.0;
        final punch = math.sin(2 * math.pi * 110.0 * dt) * math.exp(-dt * 14.0);
        l = (nL * 0.55 + punch * 0.45) * crashEnv * 0.8;
        r = (nR * 0.55 + punch * 0.45) * crashEnv * 0.8;
      }
      out[i * 2] = (l.clamp(-1.0, 1.0) * 29000).round();
      out[i * 2 + 1] = (r.clamp(-1.0, 1.0) * 29000).round();
    }
    return out;
  }

  Int16List _synthAirhorn() {
    const durSec = 1.45;
    final frames = (sampleRate * durSec).round();
    final out = Int16List(frames * 2);
    const bursts = [(0.0, 0.16), (0.20, 0.16), (0.40, 0.85)];
    const freqs = [349.23, 355.0, 440.0, 523.25];
    for (var i = 0; i < frames; i++) {
      final t = i / sampleRate;
      double env = 0.0;
      for (final (start, len) in bursts) {
        final dt = t - start;
        if (dt >= 0 && dt <= len) {
          final atk = math.min(1.0, dt * 120.0);
          final rel = dt > len - 0.08 ? ((len - dt) / 0.08).clamp(0.0, 1.0) : 1.0;
          env = math.max(env, atk * rel);
        }
      }
      if (env <= 0) continue;
      double sum = 0.0;
      for (final f in freqs) {
        // Soft saw-like brass waveform (harmonics damped so it's fun, not harsh).
        sum += math.sin(2 * math.pi * f * t) * 0.50 +
            math.sin(4 * math.pi * f * t) * 0.25 +
            math.sin(6 * math.pi * f * t) * 0.14 +
            math.sin(8 * math.pi * f * t) * 0.08;
      }
      final sig = (sum / freqs.length) * env * 0.88;
      final s = (sig.clamp(-1.0, 1.0) * 29000).round();
      out[i * 2] = s;
      out[i * 2 + 1] = s;
    }
    return out;
  }
}
