import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/models/track.dart';

typedef KaraokeProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// 3-band Linkwitz-Riley phase-coherent vocal reducer backed by `ffmpeg`
/// with a bounded LRU disk cache.
///
/// Preserves bass (`< 200 Hz`) and high frequencies/air (`> 4000 Hz`) untouched
/// while attenuating center-panned lead vocals in the `200 Hz – 4 kHz` band.
class KaraokeProcessor {
  KaraokeProcessor({
    required this.cacheDirectory,
    this.maxCachedFiles = 8,
    this.processRunner,
  });

  final Directory cacheDirectory;
  final int maxCachedFiles;
  final KaraokeProcessRunner? processRunner;

  static const String ffmpegFilter =
      'acrossover=split=200 4000:order=4th[lo][mid][hi];'
      '[mid]stereotools=mlev=0.015625:slev=1.0[mid_vc];'
      '[lo][mid_vc][hi]amix=inputs=3:normalize=0';

  String cachePathForTrack(Track track) {
    final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return p.join(cacheDirectory.path, '${safeId}_${track.fileMtimeMs}_v2.wav');
  }

  /// Returns a cached or freshly processed Karaoke WAV path, or `null` if ffmpeg fails.
  Future<String?> getOrCreateKaraokeFile(Track track) async {
    final outPath = cachePathForTrack(track);
    final outFile = File(outPath);
    if (outFile.existsSync()) {
      try {
        if (outFile.lengthSync() > 4096) {
          return outPath;
        }
      } catch (_) {}
    }

    if (!cacheDirectory.existsSync()) {
      cacheDirectory.createSync(recursive: true);
    }
    final tempOutPath = '$outPath.tmp.wav';
    final args = [
      '-y',
      '-v',
      'error',
      '-i',
      track.filePath,
      '-filter_complex',
      ffmpegFilter,
      '-ar',
      '44100',
      '-ac',
      '2',
      '-f',
      'wav',
      tempOutPath,
    ];

    try {
      final runner = processRunner ?? Process.run;
      final res =
          await runner('ffmpeg', args).timeout(const Duration(seconds: 25));
      if (res.exitCode != 0) {
        _safeDelete(File(tempOutPath));
        return null;
      }
      final tmpFile = File(tempOutPath);
      if (!tmpFile.existsSync()) return null;
      if (outFile.existsSync()) {
        _safeDelete(outFile);
      }
      tmpFile.renameSync(outPath);
      _pruneOldCacheFiles();
      return outPath;
    } catch (_) {
      _safeDelete(File(tempOutPath));
      return null;
    }
  }

  void _pruneOldCacheFiles() {
    if (maxCachedFiles <= 0 || !cacheDirectory.existsSync()) return;
    try {
      final files = cacheDirectory
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.wav'))
          .toList();
      if (files.length <= maxCachedFiles) return;
      files.sort((a, b) {
        final am = a.statSync().modified;
        final bm = b.statSync().modified;
        return am.compareTo(bm);
      });
      final removeCount = files.length - maxCachedFiles;
      for (var i = 0; i < removeCount; i++) {
        _safeDelete(files[i]);
      }
    } catch (_) {}
  }

  static void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
