import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

typedef WishListProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Search candidate returned by `yt-dlp` so the host can pick the right track.
class WishListCandidate {
  const WishListCandidate({
    required this.id,
    required this.title,
    required this.channel,
    required this.durationSec,
    required this.url,
  });

  final String id;
  final String title;
  final String channel;
  final int durationSec;
  final String url;

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'channel': channel,
        'durationSec': durationSec,
        'url': url,
      };
}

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

  static const Set<String> _allowedHosts = {
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
  };

  static final RegExp _urlSchemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  /// Returns `true` if [input] begins with a URL scheme (e.g. `http://`, `file://`).
  static bool looksLikeUrl(String input) =>
      _urlSchemePattern.hasMatch(input.trim());

  /// Returns `true` only for `https://` URLs targeting allowlisted YouTube hosts.
  static bool isAllowedMediaUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    return _allowedHosts.contains(host);
  }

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

    if (Platform.isWindows && processRunner == null) {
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

  /// Searches YouTube via `yt-dlp --dump-json --flat-playlist` so the host can choose the right song.
  Future<({List<WishListCandidate> candidates, String? error})> searchCandidates({
    required String query,
    int limit = 8,
    int maxDurationSec = 0,
    String? ytDlpPath,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return (candidates: const <WishListCandidate>[], error: 'Enter a search query first.');
    }
    final exe = await findYtDlpExecutable(configuredPath: ytDlpPath);
    if (exe == null) {
      return (
        candidates: const <WishListCandidate>[],
        error:
            'yt-dlp is not installed on this PC. Install via "winget install yt-dlp.yt-dlp" or set the yt-dlp path in Settings.',
      );
    }

    final isUrl = looksLikeUrl(cleanQuery);
    if (isUrl && !isAllowedMediaUrl(cleanQuery)) {
      return (
        candidates: const <WishListCandidate>[],
        error: 'Only YouTube HTTPS URLs or search keywords are allowed.',
      );
    }
    final target = isUrl ? cleanQuery : 'ytsearch$limit:$cleanQuery';
    final args = [
      '--no-playlist',
      '--no-warnings',
      '--dump-json',
      if (!isUrl) '--flat-playlist',
      '--',
      target,
    ];

    try {
      final runner = processRunner ?? Process.run;
      final res = await runner(exe, args).timeout(const Duration(seconds: 30));
      if (res.exitCode != 0) {
        final stderrText = (res.stderr?.toString() ?? '').trim();
        final shortErr =
            stderrText.length > 200 ? '${stderrText.substring(0, 200)}...' : stderrText;
        return (
          candidates: const <WishListCandidate>[],
          error: shortErr.isNotEmpty
              ? 'yt-dlp search failed: $shortErr'
              : 'yt-dlp search exited with code ${res.exitCode}.',
        );
      }

      final out = (res.stdout?.toString() ?? '').trim();
      final results = <WishListCandidate>[];
      for (final rawLine in out.split(RegExp(r'\r?\n'))) {
        final line = rawLine.trim();
        if (line.isEmpty || !line.startsWith('{')) continue;
        try {
          final json = jsonDecode(line) as Map<String, dynamic>;
          final id = (json['id'] as String?)?.trim() ?? '';
          final title = (json['title'] as String?)?.trim() ?? '';
          if (title.isEmpty) continue;
          final durRaw = json['duration'];
          final durSec = durRaw is num ? durRaw.round() : 0;
          if (maxDurationSec > 0 && durSec > maxDurationSec) {
            continue;
          }
          final channel = (json['channel'] as String?)?.trim() ??
              (json['uploader'] as String?)?.trim() ??
              '';
          final rawUrl = (json['webpage_url'] as String?)?.trim() ??
              (json['url'] as String?)?.trim() ??
              '';
          final url = rawUrl.startsWith('http')
              ? rawUrl
              : (id.isNotEmpty
                  ? 'https://www.youtube.com/watch?v=$id'
                  : '');
          if (url.isEmpty) continue;
          results.add(
            WishListCandidate(
              id: id.isNotEmpty ? id : url,
              title: title,
              channel: channel,
              durationSec: durSec,
              url: url,
            ),
          );
        } catch (_) {}
      }
      if (results.isEmpty) {
        return (
          candidates: const <WishListCandidate>[],
          error: maxDurationSec > 0
              ? 'No matching songs found under ${(maxDurationSec / 60).round()}m. Try editing the search query.'
              : 'No matching results found. Try editing the search query.',
        );
      }
      return (candidates: results, error: null);
    } catch (e) {
      return (
        candidates: const <WishListCandidate>[],
        error: 'yt-dlp search error: $e',
      );
    }
  }

  /// Downloads audio matching [query] (or exact URL) as MP3 into [outputDirectory].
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

    final isUrl = looksLikeUrl(cleanQuery);
    if (isUrl && !isAllowedMediaUrl(cleanQuery)) {
      return const WishListFetchResult(
        error: 'Only YouTube HTTPS URLs or search keywords are allowed.',
      );
    }
    final target = isUrl ? cleanQuery : 'ytsearch1:$cleanQuery';
    final prefix = 'wish_${DateTime.now().millisecondsSinceEpoch}_';
    final template = p.join(outputDirectory.path, '$prefix%(title).70s.%(ext)s');

    final args = [
      '--no-playlist',
      '--max-filesize',
      '50M',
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
      '--',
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
