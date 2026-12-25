import 'dart:io';

import 'package:path/path.dart' as p;

typedef WishListProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Result of attempting to fetch a missing Wish List song via `yt-dlp`.
class WishListFetchResult {
  const WishListFetchResult({this.file, this.error});

  final File? file;
  final String? error;
}

/// Fetches requested songs not in the local library via local `yt-dlp` + `ffmpeg`
/// into a temporary session folder so SoLoud plays them natively with crossfade & lyrics.
class WishListFetcher {
  WishListFetcher({
    required this.outputDirectory,
    this.processRunner,
  });

  final Directory outputDirectory;
  final WishListProcessRunner? processRunner;

  Future<String?> findYtDlpExecutable({String? configuredPath}) async {
    final trimmed = configuredPath?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      if (File(trimmed).existsSync() || processRunner != null) {
        return trimmed;
      }
      return null;
    }

    final runner = processRunner ?? Process.run;
    try {
      final cmd = Platform.isWindows ? 'where' : 'which';
      final res = await runner(cmd, ['yt-dlp']);
      if (res.exitCode == 0) {
        final out = (res.stdout?.toString() ?? '').trim();
        final firstLine = out
            .split(RegExp(r'\r?\n'))
            .map((s) => s.trim())
            .firstWhere((s) => s.isNotEmpty, orElse: () => '');
        if (firstLine.isNotEmpty) return firstLine;
      }
    } catch (_) {}

    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
      final userProfile = Platform.environment['USERPROFILE'] ?? '';
      final candidates = [
        if (localAppData.isNotEmpty)
          p.join(localAppData, 'Microsoft', 'WinGet', 'Links', 'yt-dlp.exe'),
        if (userProfile.isNotEmpty)
          p.join(userProfile, 'scoop', 'shims', 'yt-dlp.exe'),
      ];
      for (final c in candidates) {
        if (File(c).existsSync()) return c;
      }
    }
    return null;
  }

  /// Downloads audio matching [query] (or URL) as MP3 into [outputDirectory].
  Future<WishListFetchResult> fetchAudio({
    required String query,
    int maxDurationSec = 0,
    String? ytDlpPath,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return const WishListFetchResult(error: 'Empty song request.');
    }

    final exe = await findYtDlpExecutable(configuredPath: ytDlpPath);
    if (exe == null) {
      return const WishListFetchResult(
        error:
            'yt-dlp is not installed on this PC. Install via "winget install yt-dlp.yt-dlp" or set the yt-dlp path in Settings.',
      );
    }

    if (!outputDirectory.existsSync()) {
      outputDirectory.createSync(recursive: true);
    }

    final isUrl =
        cleanQuery.startsWith('http://') || cleanQuery.startsWith('https://');
    final target = isUrl ? cleanQuery : 'ytsearch1:$cleanQuery';
    final prefix = 'wish_${DateTime.now().millisecondsSinceEpoch}_';
    final template = p.join(outputDirectory.path, '$prefix%(title).70s.%(ext)s');

    final args = [
      '--no-playlist',
      '-x',
      '--audio-format',
      'mp3',
      '--audio-quality',
      '192K',
      '--add-metadata',
      '--embed-thumbnail',
      if (maxDurationSec > 0) ...['--match-filter', 'duration <= $maxDurationSec'],
      '-o',
      template,
      target,
    ];

    try {
      final runner = processRunner ?? Process.run;
      final res = await runner(exe, args).timeout(const Duration(seconds: 90));
      if (res.exitCode != 0) {
        final stderrText = (res.stderr?.toString() ?? '').trim();
        final stdoutText = (res.stdout?.toString() ?? '').trim();
        final detail = stderrText.isNotEmpty ? stderrText : stdoutText;
        final shortDetail =
            detail.length > 220 ? '${detail.substring(0, 220)}...' : detail;
        return WishListFetchResult(
          error: shortDetail.isNotEmpty
              ? 'yt-dlp failed: $shortDetail'
              : 'yt-dlp exited with code ${res.exitCode}.',
        );
      }

      final matches = outputDirectory
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith(prefix))
          .toList()
        ..sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
      if (matches.isEmpty) {
        return const WishListFetchResult(
          error:
              'No audio file was downloaded (it may exceed the max duration limit or have no match).',
        );
      }
      return WishListFetchResult(file: matches.first);
    } catch (e) {
      return WishListFetchResult(error: 'yt-dlp error: $e');
    }
  }
}
