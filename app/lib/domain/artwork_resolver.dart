import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../data/jukebox_database.dart';
import 'track_metadata_parser.dart';

/// A single online cover art candidate for manual selection.
class ArtworkCandidate {
  const ArtworkCandidate({
    required this.title,
    required this.artist,
    required this.album,
    required this.previewUrl,
    required this.fullUrl,
    required this.source,
    this.matchScore = 0.0,
  });

  final String title;
  final String artist;
  final String album;
  final String previewUrl;
  final String fullUrl;
  final String source;

  /// Normalized fuzzy metadata match score (`0.0..1.0`).
  final double matchScore;
}

/// Result of a manual cover art search with either candidates or an error message.
class ArtworkSearchResult {
  const ArtworkSearchResult({
    this.candidates = const [],
    this.error,
    this.notice,
  });

  final List<ArtworkCandidate> candidates;
  final String? error;

  /// Optional informational banner shown when a fallback query (title-only or artist-only) was used.
  final String? notice;
}

typedef _CleanedMeta = ({
  String artist,
  String title,
  String rawTitle,
  String album,
  ({String artist, String title})? altFromTitle,
});

typedef _MatchEvaluation = ({
  double score,
  double normalizedScore,
  double artistScore,
  double titleScore,
  double albumScore,
  double combinedBagScore,
  bool isNoise,
});

/// Fetches and caches album cover art locally (either as fallback or overriding embedded art),
/// using fuzzy metadata matching to handle artist-in-title tags, typos, diacritics,
/// and partial or wrong album names.
class ArtworkResolver {
  ArtworkResolver({
    required this.database,
    required this.artworkDirectory,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final JukeboxDatabase database;
  final Directory artworkDirectory;
  final http.Client _http;
  final Set<String> _attemptedFallbackIds = <String>{};
  final Set<String> _attemptedFuzzyOnlineIds = <String>{};
  final Set<String> _attemptedStrictOnlineIds = <String>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  static const Map<String, String> _headers = {
    'User-Agent':
        'GuidosJukebox/1.0 (https://github.com/guidooswald/guidosJukebox)',
  };

  static const List<String> _noiseKeywords = [
    'karaoke',
    'tribute',
    'made famous',
    'in the style of',
    'lullaby',
    '8-bit',
    'ringtone',
    'piano cover',
    'cover band',
    'originally performed',
  ];

  static const Set<String> _stopWords = {
    'the',
    'a',
    'an',
    'feat',
    'ft',
    'featuring',
    'and',
    'of',
    'vs',
    'with',
  };

  static const Map<String, String> _diacriticMap = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'ā': 'a',
    'ă': 'a',
    'ą': 'a',
    'æ': 'ae',
    'ç': 'c',
    'ć': 'c',
    'č': 'c',
    'ď': 'd',
    'đ': 'd',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'ė': 'e',
    'ę': 'e',
    'ě': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'į': 'i',
    'ł': 'l',
    'ñ': 'n',
    'ń': 'n',
    'ň': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ø': 'o',
    'ō': 'o',
    'ő': 'o',
    'œ': 'oe',
    'ř': 'r',
    'ś': 's',
    'š': 's',
    'ş': 's',
    'ß': 'ss',
    'ť': 't',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ů': 'u',
    'ű': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ź': 'z',
    'ż': 'z',
    'ž': 'z',
  };

  /// Returns true when [path] points to a manually chosen cover (`*_manual_*`),
  /// including pinned embedded covers (`*_manual_embedded_*`).
  static bool isManualArtworkPath(String? path) =>
      path != null &&
      path.isNotEmpty &&
      p.basenameWithoutExtension(path).contains('_manual_');

  /// Returns a human-readable source label for the metadata dialog.
  static String describeArtworkSource(String? path) {
    if (path == null || path.isEmpty) return 'None';
    final base = p.basenameWithoutExtension(path);
    if (base.contains('_manual_embedded_')) return 'Embedded (Pinned)';
    if (base.contains('_manual_')) return 'Online (Manual)';
    if (base.endsWith('_online_strict')) return 'Online (Strict)';
    if (base.endsWith('_online')) return 'Online';
    return 'Embedded';
  }

  /// Returns true if an embedded artwork image exists either in the local
  /// artwork cache (`<trackId>.jpg/.png`) or inside the audio file tags.
  bool hasEmbeddedArtwork(Track track) {
    if (_findEmbeddedArtworkFile(track.id) != null) return true;
    try {
      final file = File(track.filePath);
      if (!file.existsSync()) return false;
      final meta = readMetadata(file, getImage: true);
      return meta.pictures.any((pic) => pic.bytes.length >= 128);
    } catch (_) {
      return false;
    }
  }

  static bool _isPngBytes(List<int> bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;

  static String? _detectCoverImageExtension(List<int> bytes) {
    if (bytes.length < 12) return null;
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return '.jpg';
    }
    if (_isPngBytes(bytes)) {
      return '.png';
    }
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return '.webp';
    }
    return null;
  }

  /// Extracts/pins the track's embedded artwork as `${trackId}_manual_embedded_<ts>.<ext>`
  /// so `Always Fetch Online Cover Art` preserves it.
  Future<({String? path, String? error})> useEmbeddedArtwork(Track track) async {
    try {
      if (!artworkDirectory.existsSync()) {
        artworkDirectory.createSync(recursive: true);
      }

      List<int>? imageBytes;
      String? mime;

      final audioFile = File(track.filePath);
      if (audioFile.existsSync()) {
        try {
          final meta = readMetadata(audioFile, getImage: true);
          for (final pic in meta.pictures) {
            if (pic.bytes.length >= 128) {
              imageBytes = pic.bytes;
              mime = pic.mimetype;
              break;
            }
          }
        } catch (_) {
          // Fall back to cached baseline embedded image below.
        }
      }

      final cachedEmbedded = _findEmbeddedArtworkFile(track.id);
      if (imageBytes == null && cachedEmbedded != null) {
        final f = File(cachedEmbedded);
        if (f.existsSync()) {
          final bytes = await f.readAsBytes();
          if (bytes.length >= 128) {
            imageBytes = bytes;
            mime = cachedEmbedded.toLowerCase().endsWith('.png')
                ? 'image/png'
                : 'image/jpeg';
          }
        }
      }

      if (imageBytes == null || imageBytes.length < 128) {
        return (
          path: null,
          error: 'No embedded artwork found in this audio file.',
        );
      }

      final isPng = (mime?.toLowerCase().contains('png') ?? false) ||
          _isPngBytes(imageBytes);
      final ext = isPng ? '.png' : '.jpg';

      // Clean up prior manual/pinned covers for this track.
      try {
        for (final entity in artworkDirectory.listSync()) {
          if (entity is File &&
              p.basename(entity.path).startsWith('${track.id}_manual_')) {
            entity.deleteSync();
          }
        }
      } catch (_) {}

      // Ensure baseline cached embedded file exists for future reuse.
      if (cachedEmbedded == null) {
        final baselineFile =
            File(p.join(artworkDirectory.path, '${track.id}$ext'));
        await baselineFile.writeAsBytes(imageBytes, flush: true);
      }

      final ts = DateTime.now().millisecondsSinceEpoch;
      final pinnedFile = File(
        p.join(artworkDirectory.path, '${track.id}_manual_embedded_$ts$ext'),
      );
      await pinnedFile.writeAsBytes(imageBytes, flush: true);
      database.updateTrackArtwork(track.id, pinnedFile.path);
      return (path: pinnedFile.path, error: null);
    } catch (e) {
      return (
        path: null,
        error: 'Failed to apply embedded artwork: $e',
      );
    }
  }

  /// Returns true when [path] points to a strictly matched online cover (`*_online_strict.*`).
  static bool isStrictOnlineArtworkPath(String? path) =>
      path != null &&
      path.isNotEmpty &&
      p.basenameWithoutExtension(path).endsWith('_online_strict');

  /// Returns true when [path] points to any downloaded online cover (`*_online.*` or `*_online_strict.*`).
  static bool isOnlineArtworkPath(String? path) {
    if (path == null || path.isEmpty) return false;
    final base = p.basenameWithoutExtension(path);
    return base.endsWith('_online') || base.endsWith('_online_strict');
  }

  String? _findEmbeddedArtworkFile(String trackId) {
    for (final ext in const ['.jpg', '.png']) {
      final candidate = File(p.join(artworkDirectory.path, '$trackId$ext'));
      if (candidate.existsSync()) {
        return candidate.path;
      }
    }
    return null;
  }

  String? _findCachedOnlineFile(String trackId, {required bool strictMatch}) {
    final suffixes = strictMatch
        ? const ['_online_strict']
        : const ['_online_strict', '_online'];
    for (final suffix in suffixes) {
      for (final ext in const ['.jpg', '.png']) {
        final candidate =
            File(p.join(artworkDirectory.path, '$trackId$suffix$ext'));
        if (candidate.existsSync()) {
          return candidate.path;
        }
      }
    }
    return null;
  }

  static String _foldDiacritics(String input) {
    final buf = StringBuffer();
    final lower = input.toLowerCase();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      buf.write(_diacriticMap[ch] ?? ch);
    }
    return buf.toString();
  }

  static String _stripTrackPrefix(String input) =>
      TrackMetadataParser.stripTrackPrefix(input);

  static String _stripFeatSuffix(String input) {
    return input
        .replaceAll(
          RegExp(r'\s+(feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false),
          '',
        )
        .trim();
  }

  static String _normalizePlain(String input) {
    final folded = _foldDiacritics(_stripTrackPrefix(input));
    final stripped = folded
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[&+]'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return stripped;
  }

  static List<String> _normalizeTokenList(String input) {
    final plain = _normalizePlain(_stripFeatSuffix(input));
    if (plain.isEmpty) return const [];
    return plain
        .split(' ')
        .where((t) => t.isNotEmpty && !_stopWords.contains(t))
        .toList();
  }

  static Set<String> _normalizeTokens(String input) {
    return _normalizeTokenList(input).toSet();
  }

  static int _levenshteinDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    final prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = math.min(del, math.min(ins, sub));
      }
      for (var j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }

  static double _levenshteinSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;
    final maxLen = math.max(a.length, b.length);
    return (1.0 - _levenshteinDistance(a, b) / maxLen).clamp(0.0, 1.0);
  }

  static double _bigramDice(String a, String b) {
    final ca = a.replaceAll(' ', '');
    final cb = b.replaceAll(' ', '');
    if (ca.length < 2 || cb.length < 2) {
      return ca == cb && ca.isNotEmpty ? 1.0 : 0.0;
    }
    final gramsA = <String, int>{};
    for (var i = 0; i < ca.length - 1; i++) {
      final g = ca.substring(i, i + 2);
      gramsA[g] = (gramsA[g] ?? 0) + 1;
    }
    var intersection = 0;
    for (var i = 0; i < cb.length - 1; i++) {
      final g = cb.substring(i, i + 2);
      final count = gramsA[g] ?? 0;
      if (count > 0) {
        intersection++;
        gramsA[g] = count - 1;
      }
    }
    return (2.0 * intersection) / ((ca.length - 1) + (cb.length - 1));
  }

  /// Fuzzy similarity (`0.0..1.0`) resilient to diacritics, punctuation, typos,
  /// partial tokens (e.g. `"Discov"` -> `"Discovery"`), and extra remix tags.
  static double _fuzzyFieldScore(String localRaw, String candRaw) {
    final localNorm = _normalizePlain(_stripFeatSuffix(localRaw));
    final candNorm = _normalizePlain(_stripFeatSuffix(candRaw));
    if (localNorm.isEmpty || candNorm.isEmpty) return 0.0;
    if (localNorm == candNorm) return 1.0;

    final shorter =
        localNorm.length <= candNorm.length ? localNorm : candNorm;
    final longer =
        localNorm.length <= candNorm.length ? candNorm : localNorm;
    if (shorter.length >= 4 &&
        longer.contains(shorter) &&
        (shorter.length / longer.length) >= 0.45) {
      return 0.92;
    }

    final localTokens = _normalizeTokens(localRaw);
    final candTokens = _normalizeTokens(candRaw);
    var tokenScore = 0.0;

    if (localTokens.isNotEmpty && candTokens.isNotEmpty) {
      double bestTokSim(String tok, Set<String> pool) {
        if (pool.contains(tok)) return 1.0;
        var best = 0.0;
        for (final other in pool) {
          if (tok.length >= 3 &&
              other.length >= 3 &&
              (other.startsWith(tok) || tok.startsWith(other))) {
            best = math.max(best, 0.86);
            continue;
          }
          final sim = _levenshteinSimilarity(tok, other);
          if (sim >= 0.72) {
            best = math.max(best, sim);
          }
        }
        return best;
      }

      var recallSum = 0.0;
      for (final t in localTokens) {
        recallSum += bestTokSim(t, candTokens);
      }
      final recall = recallSum / localTokens.length;

      var precisionSum = 0.0;
      for (final t in candTokens) {
        precisionSum += bestTokSim(t, localTokens);
      }
      final precision = precisionSum / candTokens.length;
      tokenScore = 0.80 * recall + 0.20 * precision;
    }

    final diceScore = _bigramDice(localNorm, candNorm);
    return math.max(tokenScore, diceScore).clamp(0.0, 1.0);
  }

  /// Cleans metadata when titles contain the artist (e.g. `"04. Avicii - Wake Me Up (Radio Edit)"`
  /// or `"Avicii Wake Me Up"`), including compilation/sampler tracks where `artist` and `album`
  /// belong to the sampler rather than the real performing artist.
  static _CleanedMeta _extractCleanMetadata({
    required String artist,
    required String title,
    required String album,
  }) {
    var cleanArtist = artist.trim();
    if (cleanArtist.toLowerCase() == 'unknown artist') {
      cleanArtist = '';
    }
    final rawTitle = _stripTrackPrefix(title.trim());
    var cleanTitle = rawTitle;
    var cleanAlbum = album.trim();
    ({String artist, String title})? altFromTitle;

    // Strip parenthetical/bracketed tags when checking artist-in-title patterns.
    final titleCore = TrackMetadataParser.stripBracketedTags(rawTitle);

    final split = TrackMetadataParser.splitArtistAndTitleFromTitle(rawTitle);
    if (split != null) {
      if (cleanArtist.isEmpty ||
          TrackMetadataParser.isGenericSamplerArtist(cleanArtist)) {
        cleanArtist = split.artist;
        cleanTitle = split.title;
        cleanAlbum = '';
      } else {
        final leftSim = _fuzzyFieldScore(split.artist, cleanArtist);
        final rightSim = _fuzzyFieldScore(split.title, cleanArtist);
        if (leftSim >= 0.60 && leftSim >= rightSim) {
          cleanTitle = split.title;
        } else if (rightSim >= 0.60 && rightSim > leftSim) {
          cleanTitle = split.artist;
        } else if (TrackMetadataParser.isGenericCompilationAlbum(cleanAlbum)) {
          // Artist tag didn't match either side, and album is a generic sampler.
          cleanArtist = split.artist;
          cleanTitle = split.title;
          cleanAlbum = '';
        } else {
          // Keep primary tags AND try the title-extracted pair as an alternate.
          altFromTitle = (artist: split.artist, title: split.title);
        }
      }
    } else if (cleanArtist.isNotEmpty) {
      // Handle leading artist prefix without separator dash, e.g. "Avicii Wake Me Up".
      final artistTokens = _normalizeTokenList(cleanArtist);
      final titleTokens = _normalizeTokenList(titleCore);
      if (artistTokens.isNotEmpty && titleTokens.length > artistTokens.length) {
        var prefixHits = 0;
        for (var i = 0; i < artistTokens.length; i++) {
          final sim = _levenshteinSimilarity(artistTokens[i], titleTokens[i]);
          if (artistTokens[i] == titleTokens[i] || sim >= 0.80) {
            prefixHits++;
          }
        }
        if (prefixHits == artistTokens.length) {
          cleanTitle = titleTokens.sublist(artistTokens.length).join(' ');
        }
      }
    }

    return (
      artist: cleanArtist,
      title: cleanTitle.isNotEmpty ? cleanTitle : titleCore,
      rawTitle: titleCore,
      album: cleanAlbum,
      altFromTitle: altFromTitle,
    );
  }

  static bool _hasNoiseKeyword(String candidate, String localCombined) {
    final c = candidate.toLowerCase();
    final l = localCombined.toLowerCase();
    for (final kw in _noiseKeywords) {
      if (c.contains(kw) && !l.contains(kw)) {
        return true;
      }
    }
    return false;
  }

  static bool _isGenericCompilationAlbum(String album) =>
      TrackMetadataParser.isGenericCompilationAlbum(album);

  static _CleanedMeta _altMetaOf(_CleanedMeta local) {
    final alt = local.altFromTitle!;
    return (
      artist: alt.artist,
      title: alt.title,
      rawTitle: alt.title,
      album: '',
      altFromTitle: null,
    );
  }

  static _MatchEvaluation _scoreSingleMeta({
    required _CleanedMeta local,
    required String candArtist,
    required String candTitle,
    required String candAlbum,
  }) {
    final localCombined = '${local.artist} ${local.rawTitle} ${local.album}';
    final candCombined = '$candArtist $candTitle $candAlbum';
    final isNoise = _hasNoiseKeyword(candCombined, localCombined);
    final albumIsGeneric = _isGenericCompilationAlbum(local.album);

    var artistScore = local.artist.isEmpty
        ? 0.0
        : _fuzzyFieldScore(local.artist, candArtist);
    // Fallback: if local artist was weak/missing, check if candidate artist appears inside rawTitle.
    if (artistScore < 0.55 && local.rawTitle.isNotEmpty && candArtist.isNotEmpty) {
      final normCandArt = _normalizePlain(_stripFeatSuffix(candArtist));
      final normRawTitle = _normalizePlain(local.rawTitle);
      if (normCandArt.length >= 3 && normRawTitle.contains(normCandArt)) {
        artistScore = math.max(artistScore, 0.85);
      }
    }

    final titleDirect = local.title.isEmpty
        ? 0.0
        : _fuzzyFieldScore(local.title, candTitle);
    final titleRaw = local.rawTitle.isEmpty
        ? 0.0
        : _fuzzyFieldScore(local.rawTitle, candTitle);
    final titleVsAlbum = local.title.isEmpty
        ? 0.0
        : 0.85 * _fuzzyFieldScore(local.title, candAlbum);
    final titleScore = math.max(titleDirect, math.max(titleRaw, titleVsAlbum));

    final albumScore = (local.album.isEmpty || albumIsGeneric)
        ? 0.0
        : _fuzzyFieldScore(local.album, candAlbum);

    final combinedLocal = '${local.artist} ${local.title}'.trim();
    final combinedCand = '$candArtist $candTitle'.trim();
    final combinedBagScore = _fuzzyFieldScore(combinedLocal, combinedCand);

    var score = titleScore * 4.2 +
        artistScore * 3.4 +
        combinedBagScore * 1.4 +
        albumScore * 1.5;

    final candIsComp = _isGenericCompilationAlbum(candAlbum);
    if (candIsComp) {
      score -= 0.8;
    } else if (albumScore >= 0.60) {
      score += 0.4;
    }
    if (isNoise) {
      score -= 5.0;
    }

    final normalizedScore = (score / 9.5).clamp(0.0, 1.0);
    return (
      score: score,
      normalizedScore: normalizedScore,
      artistScore: artistScore,
      titleScore: titleScore,
      albumScore: albumScore,
      combinedBagScore: combinedBagScore,
      isNoise: isNoise,
    );
  }

  static _MatchEvaluation _scoreArtworkCandidate({
    required _CleanedMeta local,
    required String candArtist,
    required String candTitle,
    required String candAlbum,
  }) {
    final primary = _scoreSingleMeta(
      local: local,
      candArtist: candArtist,
      candTitle: candTitle,
      candAlbum: candAlbum,
    );
    if (local.altFromTitle == null) return primary;
    final altEval = _scoreSingleMeta(
      local: _altMetaOf(local),
      candArtist: candArtist,
      candTitle: candTitle,
      candAlbum: candAlbum,
    );
    return altEval.score > primary.score ? altEval : primary;
  }

  static bool _passesSingleStrictThreshold(
    _CleanedMeta local,
    _MatchEvaluation eval,
  ) {
    if (eval.isNoise) return false;
    final artistEmpty = local.artist.isEmpty;
    final albumIsGeneric = _isGenericCompilationAlbum(local.album);

    final fieldMatch = (artistEmpty || eval.artistScore >= 0.55) &&
        (eval.titleScore >= 0.60 ||
            (!albumIsGeneric && eval.albumScore >= 0.65));
    final titleAndAlbumMatch =
        eval.titleScore >= 0.85 && !albumIsGeneric && eval.albumScore >= 0.65;
    final bagMatch = eval.combinedBagScore >= 0.72 &&
        (artistEmpty || eval.artistScore >= 0.40 || eval.titleScore >= 0.55);
    return fieldMatch || titleAndAlbumMatch || bagMatch;
  }

  static bool _passesStrictThreshold(
    _CleanedMeta local,
    _MatchEvaluation eval, {
    String? candArtist,
    String? candTitle,
    String? candAlbum,
  }) {
    if (eval.isNoise) return false;
    if (_passesSingleStrictThreshold(local, eval)) return true;
    if (local.altFromTitle != null) {
      final altMeta = _altMetaOf(local);
      final altEval = (candArtist != null || candTitle != null || candAlbum != null)
          ? _scoreSingleMeta(
              local: altMeta,
              candArtist: candArtist ?? '',
              candTitle: candTitle ?? '',
              candAlbum: candAlbum ?? '',
            )
          : eval;
      return _passesSingleStrictThreshold(altMeta, altEval);
    }
    return false;
  }

  Future<String?> resolveArtwork(
    Track track, {
    bool allowOnlineLookup = true,
    bool forceOnline = false,
    bool strictMatch = true,
  }) {
    final key = '${track.id}:$forceOnline:$strictMatch';
    final existingFuture = _inFlight[key];
    if (existingFuture != null) {
      return existingFuture;
    }
    final future = _resolveArtworkInternal(
      track,
      allowOnlineLookup: allowOnlineLookup,
      forceOnline: forceOnline,
      strictMatch: strictMatch,
    ).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  Future<String?> _resolveArtworkInternal(
    Track track, {
    required bool allowOnlineLookup,
    required bool forceOnline,
    required bool strictMatch,
  }) async {
    final rawExistingPath = track.artworkPath;
    final hasExistingFile = rawExistingPath != null &&
        rawExistingPath.isNotEmpty &&
        File(rawExistingPath).existsSync();
    final existingPath = hasExistingFile ? rawExistingPath : null;
    if (existingPath != null && isManualArtworkPath(existingPath)) {
      return existingPath;
    }
    final embeddedPath = _findEmbeddedArtworkFile(track.id);

    // If strict matching is enabled and the current cover is an older fuzzy online cover,
    // verify it with a strict lookup or restore embedded/empty art if no strict match exists.
    if (strictMatch &&
        existingPath != null &&
        isOnlineArtworkPath(existingPath) &&
        !isStrictOnlineArtworkPath(existingPath)) {
      final cachedStrict = _findCachedOnlineFile(track.id, strictMatch: true);
      if (cachedStrict != null) {
        database.updateTrackArtwork(track.id, cachedStrict);
        return cachedStrict;
      }
      if (!allowOnlineLookup || _attemptedStrictOnlineIds.contains(track.id)) {
        database.updateTrackArtwork(track.id, embeddedPath ?? '');
        return embeddedPath;
      }
      _attemptedStrictOnlineIds.add(track.id);
      _attemptedFallbackIds.add(track.id);
      final strictFetched =
          await _fetchAndCacheOnline(track, strictMatch: true);
      if (strictFetched != null) {
        return strictFetched;
      }
      database.updateTrackArtwork(track.id, embeddedPath ?? '');
      return embeddedPath;
    }

    if (!forceOnline) {
      if (existingPath != null) {
        return existingPath;
      }
      final cachedOnline =
          _findCachedOnlineFile(track.id, strictMatch: strictMatch);
      if (cachedOnline != null) {
        database.updateTrackArtwork(track.id, cachedOnline);
        return cachedOnline;
      }
      if (!allowOnlineLookup || _attemptedFallbackIds.contains(track.id)) {
        return null;
      }
      final attemptedSet =
          strictMatch ? _attemptedStrictOnlineIds : _attemptedFuzzyOnlineIds;
      _attemptedFallbackIds.add(track.id);
      attemptedSet.add(track.id);
      return _fetchAndCacheOnline(track, strictMatch: strictMatch);
    }

    // Online-preferred mode: reuse cached online art matching the strictness level.
    if (existingPath != null &&
        (strictMatch
            ? isStrictOnlineArtworkPath(existingPath)
            : isOnlineArtworkPath(existingPath))) {
      return existingPath;
    }
    final cachedOnline =
        _findCachedOnlineFile(track.id, strictMatch: strictMatch);
    if (cachedOnline != null) {
      database.updateTrackArtwork(track.id, cachedOnline);
      return cachedOnline;
    }
    final attemptedSet =
        strictMatch ? _attemptedStrictOnlineIds : _attemptedFuzzyOnlineIds;
    if (!allowOnlineLookup || attemptedSet.contains(track.id)) {
      return embeddedPath ?? existingPath;
    }
    attemptedSet.add(track.id);
    _attemptedFallbackIds.add(track.id);

    final fetched = await _fetchAndCacheOnline(track, strictMatch: strictMatch);
    return fetched ?? embeddedPath ?? existingPath;
  }

  Future<String?> _fetchAndCacheOnline(
    Track track, {
    required bool strictMatch,
  }) async {
    if (!artworkDirectory.existsSync()) {
      artworkDirectory.createSync(recursive: true);
    }

    final local = _extractCleanMetadata(
      artist: track.artist,
      title: track.title,
      album: track.album,
    );

    if (local.artist.isEmpty && local.album.isEmpty && local.title.isEmpty) {
      return null;
    }

    // 1. iTunes Search API (US first for fast path; DE storefront fallback for regional catalogs).
    final pool = <({String fullUrl, _MatchEvaluation eval})>[];
    final seenUrls = <String>{};
    final queriedItunes = <String>{};
    final queriedDeezer = <String>{};
    var itunesSucceeded = false;
    var deezerSucceeded = false;

    Future<void> collectItunes(
      String term,
      String entity,
      int limit, {
      String? country,
    }) async {
      final trimmed = term.trim();
      if (trimmed.isEmpty) return;
      final store = country?.toUpperCase() ?? 'US';
      final qKey = '$store:${entity.toLowerCase()}:${trimmed.toLowerCase()}';
      if (!queriedItunes.add(qKey)) return;

      try {
        final params = <String, String>{
          'term': trimmed,
          'entity': entity,
          'limit': limit.toString(),
          if (country != null && country.isNotEmpty) 'country': country,
        };
        final uri = Uri.https('itunes.apple.com', '/search', params);
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) return;
        itunesSucceeded = true;

        final map = jsonDecode(resp.body) as Map<String, dynamic>;
        final results = (map['results'] as List<dynamic>?) ?? const [];
        for (final raw in results) {
          if (raw is! Map<String, dynamic>) continue;
          final artUrl = (raw['artworkUrl100'] as String?) ??
              (raw['artworkUrl60'] as String?);
          if (artUrl == null || artUrl.isEmpty) continue;
          final hiResUrl = artUrl
              .replaceAll('100x100bb', '600x600bb')
              .replaceAll('60x60bb', '600x600bb');
          if (!seenUrls.add(hiResUrl)) continue;

          final candArtist = (raw['artistName'] as String?) ?? '';
          final candTitle = (raw['trackName'] as String?) ?? '';
          final candAlbum = (raw['collectionName'] as String?) ?? '';
          final eval = _scoreArtworkCandidate(
            local: local,
            candArtist: candArtist,
            candTitle: candTitle,
            candAlbum: candAlbum,
          );

          if (eval.isNoise) continue;
          if (strictMatch &&
              !_passesStrictThreshold(
                local,
                eval,
                candArtist: candArtist,
                candTitle: candTitle,
                candAlbum: candAlbum,
              )) {
            continue;
          }
          pool.add((fullUrl: hiResUrl, eval: eval));
        }
      } catch (_) {
        // Offline or rate-limited; fail gracefully.
      }
    }

    Future<void> collectDeezer(String term, {bool album = false}) async {
      final trimmed = term.trim();
      if (trimmed.isEmpty) return;
      final path = album ? '/search/album' : '/search';
      final qKey = '$path:${trimmed.toLowerCase()}';
      if (!queriedDeezer.add(qKey)) return;

      try {
        final uri = Uri.https('api.deezer.com', path, {
          'q': trimmed,
          'limit': '12',
        });
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) return;
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) return;
        deezerSucceeded = true;

        final data = (decoded['data'] as List<dynamic>?) ?? const [];
        for (final raw in data) {
          if (raw is! Map<String, dynamic>) continue;
          final albumObj = album ? raw : (raw['album'] as Map<String, dynamic>?);
          final fullUrl = (albumObj?['cover_xl'] as String?) ??
              (albumObj?['cover_big'] as String?) ??
              '';
          if (fullUrl.isEmpty || fullUrl.contains('/images/cover//')) continue;
          if (!seenUrls.add(fullUrl)) continue;

          final artistObj = raw['artist'] as Map<String, dynamic>?;
          final candArtist = (artistObj?['name'] as String?) ?? '';
          final candTitle = (raw['title'] as String?) ?? '';
          final candAlbum = (albumObj?['title'] as String?) ?? '';

          final eval = _scoreArtworkCandidate(
            local: local,
            candArtist: candArtist,
            candTitle: candTitle,
            candAlbum: candAlbum,
          );
          if (eval.isNoise) continue;
          if (strictMatch &&
              !_passesStrictThreshold(
                local,
                eval,
                candArtist: candArtist,
                candTitle: candTitle,
                candAlbum: candAlbum,
              )) {
            continue;
          }
          pool.add((fullUrl: fullUrl, eval: eval));
        }
      } catch (_) {
        // Offline or rate-limited; fail gracefully.
      }
    }

    Future<void> collectAudioDb({String? artistOverride}) async {
      final targetArtist = (artistOverride ?? local.artist).trim();
      if (targetArtist.isEmpty) return;
      final useLocalAlbum = artistOverride == null &&
          local.album.isNotEmpty &&
          !_isGenericCompilationAlbum(local.album);
      final params = <String, String>{
        's': targetArtist,
        if (useLocalAlbum) 'a': local.album,
      };
      try {
        final uri = Uri.https(
          'www.theaudiodb.com',
          '/api/v1/json/123/searchalbum.php',
          params,
        );
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) return;
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) return;
        final albums = (decoded['album'] as List<dynamic>?) ?? const [];
        for (final raw in albums) {
          if (raw is! Map<String, dynamic>) continue;
          final fullUrl = (raw['strAlbumThumbHQ'] as String?) ??
              (raw['strAlbumThumb'] as String?) ??
              '';
          if (fullUrl.isEmpty || !seenUrls.add(fullUrl)) continue;
          final candArtist = (raw['strArtist'] as String?) ?? '';
          final candAlbum = (raw['strAlbum'] as String?) ?? '';
          final eval = _scoreArtworkCandidate(
            local: local,
            candArtist: candArtist,
            candTitle: candAlbum,
            candAlbum: candAlbum,
          );
          if (eval.isNoise) continue;
          if (strictMatch &&
              !_passesStrictThreshold(
                local,
                eval,
                candArtist: candArtist,
                candTitle: candAlbum,
                candAlbum: candAlbum,
              )) {
            continue;
          }
          pool.add((fullUrl: fullUrl, eval: eval));
        }
      } catch (_) {
        // Offline or rate-limited; fail gracefully.
      }
    }

    if (local.title.isNotEmpty) {
      final songTerm = '${local.artist} ${local.title}'.trim();
      await collectItunes(songTerm, 'song', 15);
    }

    // Only query album when album is specific and we don't already have a strong song match.
    var hasStrongMatch = pool.any((e) => e.eval.score >= 6.8);
    if (!hasStrongMatch &&
        local.album.isNotEmpty &&
        !_isGenericCompilationAlbum(local.album)) {
      final albumTerm = '${local.artist} ${local.album}'.trim();
      await collectItunes(albumTerm, 'album', 8);
      hasStrongMatch = pool.any((e) => e.eval.score >= 6.8);
    }

    // Regional German storefront + Deezer + TheAudioDB when US iTunes has no strong match.
    if (!hasStrongMatch) {
      if (local.title.isNotEmpty) {
        final songTerm = '${local.artist} ${local.title}'.trim();
        await collectItunes(songTerm, 'song', 15, country: 'DE');
      }
      hasStrongMatch = pool.any((e) => e.eval.score >= 6.8);
      if (!hasStrongMatch &&
          local.album.isNotEmpty &&
          !_isGenericCompilationAlbum(local.album)) {
        final albumTerm = '${local.artist} ${local.album}'.trim();
        await collectItunes(albumTerm, 'album', 8, country: 'DE');
      }
      hasStrongMatch = pool.any((e) => e.eval.score >= 6.8);
      if (!hasStrongMatch) {
        final primaryTerm = '${local.artist} ${local.title}'.trim();
        if (primaryTerm.isNotEmpty) {
          await collectDeezer(primaryTerm);
        }
        if (!pool.any((e) => e.eval.score >= 6.8) &&
            local.album.isNotEmpty &&
            !_isGenericCompilationAlbum(local.album)) {
          await collectDeezer('${local.artist} ${local.album}'.trim(), album: true);
        }
      }
      if (!pool.any((e) => e.eval.score >= 6.8) && local.artist.isNotEmpty) {
        await collectAudioDb();
      }
    }

    // Alternate sampler split extracted from Title when primary artist/album didn't match.
    final alt = local.altFromTitle;
    if (alt != null && !pool.any((e) => e.eval.score >= 6.8)) {
      final altTerm = '${alt.artist} ${alt.title}'.trim();
      await collectItunes(altTerm, 'song', 15);
      if (!pool.any((e) => e.eval.score >= 6.8)) {
        await collectItunes(altTerm, 'song', 15, country: 'DE');
      }
      if (!pool.any((e) => e.eval.score >= 6.8)) {
        await collectDeezer(altTerm);
      }
      if (!pool.any((e) => e.eval.score >= 6.8)) {
        await collectAudioDb(artistOverride: alt.artist);
      }
    }

    // Fallbacks when combined query yielded no usable match and a backend responded OK.
    if (pool.isEmpty &&
        (itunesSucceeded || deezerSucceeded) &&
        local.artist.isNotEmpty &&
        local.title.isNotEmpty) {
      if (itunesSucceeded) {
        await collectItunes(local.title, 'song', 12);
        if (pool.isEmpty) {
          await collectItunes(local.title, 'song', 12, country: 'DE');
        }
      }
      if (pool.isEmpty && deezerSucceeded) {
        await collectDeezer(local.title);
      }
      if (pool.isEmpty && itunesSucceeded) {
        await collectItunes(local.artist, 'song', 12);
      }
      if (pool.isEmpty && itunesSucceeded) {
        await collectItunes(local.artist, 'album', 8);
      }
      if (pool.isEmpty && deezerSucceeded) {
        await collectDeezer(local.artist, album: true);
      }
    } else if (pool.isEmpty &&
        local.title.isEmpty &&
        local.artist.isNotEmpty) {
      await collectItunes(local.artist, 'album', 8);
      if (pool.isEmpty) {
        await collectItunes(local.artist, 'song', 8);
      }
      if (pool.isEmpty) {
        await collectDeezer(local.artist, album: true);
      }
    }

    if (pool.isNotEmpty) {
      pool.sort((a, b) => b.eval.score.compareTo(a.eval.score));
      for (final entry in pool.take(3)) {
        final saved = await _downloadAndSave(
          track.id,
          Uri.parse(entry.fullUrl),
          strictMatch: strictMatch,
        );
        if (saved != null) {
          database.updateTrackArtwork(track.id, saved);
          return saved;
        }
      }
    }

    // 2. MusicBrainz + Cover Art Archive fallback (ignores partial/wrong album in query)
    final caaSaved = await _tryCoverArtArchive(
      trackId: track.id,
      local: local,
      strictMatch: strictMatch,
    );
    if (caaSaved != null) {
      database.updateTrackArtwork(track.id, caaSaved);
      return caaSaved;
    }

    if (local.altFromTitle != null) {
      final altCaaSaved = await _tryCoverArtArchive(
        trackId: track.id,
        local: _altMetaOf(local),
        strictMatch: strictMatch,
      );
      if (altCaaSaved != null) {
        database.updateTrackArtwork(track.id, altCaaSaved);
        return altCaaSaved;
      }
    }

    return null;
  }

  Future<String?> _tryCoverArtArchive({
    required String trackId,
    required _CleanedMeta local,
    required bool strictMatch,
  }) async {
    final parts = <String>[
      if (local.title.isNotEmpty) 'recording:"${local.title}"',
      if (local.artist.isNotEmpty) 'artist:"${local.artist}"',
    ];
    if (parts.isEmpty) return null;

    final queries = <String>[
      parts.join(' AND '),
      if (local.title.isNotEmpty && local.artist.isNotEmpty) ...[
        'recording:"${local.title}"',
        'artist:"${local.artist}"',
      ],
    ];

    for (final q in queries) {
      try {
        final mbUri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
          'query': q,
          'fmt': 'json',
          'limit': '8',
        });
        final resp = await _http
            .get(mbUri, headers: _headers)
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) return null;

        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final recordings = (data['recordings'] as List<dynamic>?) ?? const [];

        final candidates = <({String relId, double score})>[];
        for (final recRaw in recordings) {
          if (recRaw is! Map<String, dynamic>) continue;
          final mbScore = (recRaw['score'] as num?)?.toInt() ?? 0;
          final recTitle = (recRaw['title'] as String?) ?? '';
          final artistCredits =
              (recRaw['artist-credit'] as List<dynamic>?) ?? const [];
          final candArtist = artistCredits
              .map(
                (c) => (c is Map<String, dynamic>)
                    ? (c['name'] as String? ?? '')
                    : '',
              )
              .where((s) => s.isNotEmpty)
              .join(' ');
          final releases = (recRaw['releases'] as List<dynamic>?) ?? const [];

          for (final relRaw in releases.take(2)) {
            if (relRaw is! Map<String, dynamic>) continue;
            final relId = relRaw['id'] as String?;
            if (relId == null || relId.isEmpty) continue;
            final relTitle = (relRaw['title'] as String?) ?? '';
            final eval = _scoreArtworkCandidate(
              local: local,
              candArtist: candArtist,
              candTitle: recTitle,
              candAlbum: relTitle,
            );
            if (eval.isNoise) continue;
            if (strictMatch &&
                (mbScore < 70 ||
                    !_passesStrictThreshold(
                      local,
                      eval,
                      candArtist: candArtist,
                      candTitle: recTitle,
                      candAlbum: relTitle,
                    ))) {
              continue;
            }
            candidates.add((relId: relId, score: eval.score + mbScore * 0.01));
          }
        }

        candidates.sort((a, b) => b.score.compareTo(a.score));
        for (final cand in candidates.take(4)) {
          final caaUri = Uri.https(
            'coverartarchive.org',
            '/release/${cand.relId}/front-500',
          );
          final saved = await _downloadAndSave(
            trackId,
            caaUri,
            strictMatch: strictMatch,
          );
          if (saved != null) return saved;
        }
      } catch (_) {
        // Stop retrying MusicBrainz on network/timeout errors.
        return null;
      }
    }
    return null;
  }

  Future<String?> _downloadAndSave(
    String trackId,
    Uri imageUri, {
    required bool strictMatch,
  }) async {
    try {
      final resp = await _http
          .get(imageUri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200 || resp.bodyBytes.length < 500) {
        return null;
      }
      final ext = _detectCoverImageExtension(resp.bodyBytes);
      if (ext == null) {
        return null;
      }
      final suffix = strictMatch ? '_online_strict' : '_online';
      final file = File(p.join(artworkDirectory.path, '$trackId$suffix$ext'));
      await file.writeAsBytes(resp.bodyBytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Searches iTunes and Cover Art Archive interactively using editable fields,
  /// cleaning artist-in-title tags, scoring fuzzy metadata similarity, and returning
  /// candidates sorted best-match first (or user-facing error details).
  Future<ArtworkSearchResult> searchOnlineCandidates({
    required String artist,
    required String title,
    String album = '',
  }) async {
    final local = _extractCleanMetadata(
      artist: artist,
      title: title,
      album: album,
    );

    if (local.artist.isEmpty && local.title.isEmpty && local.album.isEmpty) {
      return const ArtworkSearchResult(
        error: 'Enter at least an artist, title, or album to search.',
      );
    }

    final scored = <({ArtworkCandidate candidate, _MatchEvaluation eval})>[];
    final seenFullUrls = <String>{};
    final errors = <String>{};
    final queriedItunes = <String>{};
    final queriedDeezer = <String>{};
    final queriedAudioDb = <String>{};
    final queriedMb = <String>{};
    var itunesOk = false;
    var deezerOk = false;
    var audioDbOk = false;
    var mbOk = false;

    void addCandidate({
      required String title,
      required String artist,
      required String album,
      required String previewUrl,
      required String fullUrl,
      required String source,
    }) {
      if (fullUrl.isEmpty || !seenFullUrls.add(fullUrl)) return;
      final eval = _scoreArtworkCandidate(
        local: local,
        candArtist: artist,
        candTitle: title,
        candAlbum: album,
      );
      scored.add((
        candidate: ArtworkCandidate(
          title: title,
          artist: artist,
          album: album,
          previewUrl: previewUrl,
          fullUrl: fullUrl,
          source: source,
          matchScore: eval.normalizedScore,
        ),
        eval: eval,
      ));
    }

    Future<void> queryItunes(
      String term,
      String entity,
      int limit, {
      String? country,
    }) async {
      final trimmed = term.trim();
      if (trimmed.isEmpty) return;
      final store = country?.toUpperCase() ?? 'US';
      final qKey = '$store:${entity.toLowerCase()}:${trimmed.toLowerCase()}';
      if (!queriedItunes.add(qKey)) return;

      final params = <String, String>{
        'term': trimmed,
        'entity': entity,
        'limit': limit.toString(),
        if (country != null && country.isNotEmpty) 'country': country,
      };
      final uri = Uri.https('itunes.apple.com', '/search', params);
      final sourceLabel =
          (country != null && country.toUpperCase() == 'DE')
              ? 'iTunes (DE)'
              : 'iTunes';
      try {
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) {
          errors.add('$sourceLabel search failed (HTTP ${resp.statusCode}).');
          return;
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) {
          errors.add('Unexpected response format from $sourceLabel.');
          return;
        }
        itunesOk = true;
        final results = (decoded['results'] as List<dynamic>?) ?? const [];
        for (final raw in results) {
          if (raw is! Map<String, dynamic>) continue;
          final artUrl = (raw['artworkUrl100'] as String?) ??
              (raw['artworkUrl60'] as String?);
          if (artUrl == null || artUrl.isEmpty) continue;
          final fullUrl = artUrl
              .replaceAll('100x100bb', '600x600bb')
              .replaceAll('60x60bb', '600x600bb');
          final previewUrl = artUrl
              .replaceAll('100x100bb', '300x300bb')
              .replaceAll('60x60bb', '300x300bb');
          addCandidate(
            title: (raw['trackName'] as String?)?.trim() ??
                (raw['collectionName'] as String?)?.trim() ??
                local.title,
            artist: (raw['artistName'] as String?)?.trim() ?? local.artist,
            album: (raw['collectionName'] as String?)?.trim() ?? '',
            previewUrl: previewUrl,
            fullUrl: fullUrl,
            source: sourceLabel,
          );
        }
      } on TimeoutException {
        errors.add('$sourceLabel search timed out. Check your internet connection.');
      } on SocketException catch (e) {
        errors.add('Network error reaching $sourceLabel: ${e.message}');
      } on http.ClientException catch (e) {
        errors.add('Network error reaching $sourceLabel: ${e.message}');
      } catch (e) {
        errors.add('$sourceLabel search error: $e');
      }
    }

    Future<void> queryDeezer(String term, {bool album = false}) async {
      final trimmed = term.trim();
      if (trimmed.isEmpty) return;
      final path = album ? '/search/album' : '/search';
      final qKey = '$path:${trimmed.toLowerCase()}';
      if (!queriedDeezer.add(qKey)) return;

      final uri = Uri.https('api.deezer.com', path, {
        'q': trimmed,
        'limit': '12',
      });
      try {
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) {
          errors.add('Deezer search failed (HTTP ${resp.statusCode}).');
          return;
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) {
          errors.add('Unexpected response format from Deezer.');
          return;
        }
        deezerOk = true;
        final data = (decoded['data'] as List<dynamic>?) ?? const [];
        for (final raw in data) {
          if (raw is! Map<String, dynamic>) continue;
          final albumObj = album ? raw : (raw['album'] as Map<String, dynamic>?);
          final fullUrl = (albumObj?['cover_xl'] as String?) ??
              (albumObj?['cover_big'] as String?) ??
              '';
          if (fullUrl.isEmpty || fullUrl.contains('/images/cover//')) continue;
          final previewUrl = (albumObj?['cover_medium'] as String?) ??
              (albumObj?['cover_big'] as String?) ??
              fullUrl;
          final artistObj = raw['artist'] as Map<String, dynamic>?;
          final candArtist = (artistObj?['name'] as String?)?.trim() ?? local.artist;
          final candTitle = (raw['title'] as String?)?.trim() ?? local.title;
          final candAlbum = (albumObj?['title'] as String?)?.trim() ?? '';
          addCandidate(
            title: candTitle,
            artist: candArtist,
            album: candAlbum,
            previewUrl: previewUrl,
            fullUrl: fullUrl,
            source: 'Deezer',
          );
        }
      } on TimeoutException {
        errors.add('Deezer search timed out.');
      } on SocketException catch (e) {
        errors.add('Network error reaching Deezer: ${e.message}');
      } on http.ClientException catch (e) {
        errors.add('Network error reaching Deezer: ${e.message}');
      } catch (e) {
        errors.add('Deezer search error: $e');
      }
    }

    Future<void> queryAudioDb(String artistName, {String albumName = ''}) async {
      final a = artistName.trim();
      if (a.isEmpty) return;
      final alb = albumName.trim();
      final qKey = '${a.toLowerCase()}|${alb.toLowerCase()}';
      if (!queriedAudioDb.add(qKey)) return;

      final params = <String, String>{
        's': a,
        if (alb.isNotEmpty) 'a': alb,
      };
      final uri = Uri.https(
        'www.theaudiodb.com',
        '/api/v1/json/123/searchalbum.php',
        params,
      );
      try {
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) {
          errors.add('TheAudioDB search failed (HTTP ${resp.statusCode}).');
          return;
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) {
          errors.add('Unexpected response format from TheAudioDB.');
          return;
        }
        audioDbOk = true;
        final albums = (decoded['album'] as List<dynamic>?) ?? const [];
        for (final raw in albums) {
          if (raw is! Map<String, dynamic>) continue;
          final fullUrl = (raw['strAlbumThumbHQ'] as String?) ??
              (raw['strAlbumThumb'] as String?) ??
              '';
          if (fullUrl.isEmpty) continue;
          final previewUrl = fullUrl.endsWith('/preview')
              ? fullUrl
              : '$fullUrl/preview';
          final candArtist = (raw['strArtist'] as String?)?.trim() ?? local.artist;
          final candAlbum = (raw['strAlbum'] as String?)?.trim() ?? '';
          addCandidate(
            title: candAlbum.isNotEmpty ? candAlbum : local.title,
            artist: candArtist,
            album: candAlbum,
            previewUrl: previewUrl,
            fullUrl: fullUrl,
            source: 'TheAudioDB',
          );
        }
      } on TimeoutException {
        errors.add('TheAudioDB search timed out.');
      } on SocketException catch (e) {
        errors.add('Network error reaching TheAudioDB: ${e.message}');
      } on http.ClientException catch (e) {
        errors.add('Network error reaching TheAudioDB: ${e.message}');
      } catch (e) {
        errors.add('TheAudioDB search error: $e');
      }
    }

    Future<void> queryMusicBrainz(String q) async {
      final trimmed = q.trim();
      if (trimmed.isEmpty || !queriedMb.add(trimmed.toLowerCase())) return;
      final mbUri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
        'query': trimmed,
        'fmt': 'json',
        'limit': '8',
      });
      try {
        final resp = await _http
            .get(mbUri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) {
          errors.add('MusicBrainz search failed (HTTP ${resp.statusCode}).');
          return;
        }
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        mbOk = true;
        final recordings = (data['recordings'] as List<dynamic>?) ?? const [];
        for (final recRaw in recordings) {
          if (recRaw is! Map<String, dynamic>) continue;
          final recTitle = (recRaw['title'] as String?)?.trim() ?? '';
          final artistCredits =
              (recRaw['artist-credit'] as List<dynamic>?) ?? const [];
          final candArtist = artistCredits
              .map(
                (c) => (c is Map<String, dynamic>)
                    ? (c['name'] as String? ?? '')
                    : '',
              )
              .where((s) => s.isNotEmpty)
              .join(' ');
          final releases = (recRaw['releases'] as List<dynamic>?) ?? const [];
          for (final relRaw in releases.take(2)) {
            if (relRaw is! Map<String, dynamic>) continue;
            final relId = relRaw['id'] as String?;
            if (relId == null || relId.isEmpty) continue;
            final relTitle = (relRaw['title'] as String?)?.trim() ?? '';
            addCandidate(
              title: recTitle.isNotEmpty ? recTitle : relTitle,
              artist: candArtist.isNotEmpty ? candArtist : local.artist,
              album: relTitle,
              previewUrl:
                  'https://coverartarchive.org/release/$relId/front-250',
              fullUrl: 'https://coverartarchive.org/release/$relId/front-500',
              source: 'Cover Art Archive',
            );
          }
        }
      } on TimeoutException {
        errors.add('MusicBrainz search timed out.');
      } on SocketException catch (e) {
        errors.add('Network error reaching MusicBrainz: ${e.message}');
      } on http.ClientException catch (e) {
        errors.add('Network error reaching MusicBrainz: ${e.message}');
      } catch (e) {
        errors.add('MusicBrainz search error: $e');
      }
    }

    final primaryTerm = '${local.artist} ${local.title}'.trim();
    final specificAlbum =
        local.album.isNotEmpty && !_isGenericCompilationAlbum(local.album);
    if (primaryTerm.isNotEmpty) {
      await queryItunes(primaryTerm, 'song', 15);
    }
    if (local.album.isNotEmpty && (primaryTerm.isEmpty || specificAlbum)) {
      final albumTerm = '${local.artist} ${local.album}'.trim();
      await queryItunes(albumTerm, 'album', primaryTerm.isEmpty ? 12 : 6);
    }

    final cleanCountAfterUs = scored.where((e) => !e.eval.isNoise).length;
    final topScoreAfterUs = scored.isEmpty
        ? 0.0
        : scored.map((e) => e.eval.score).reduce(math.max);
    if (cleanCountAfterUs < 4 || topScoreAfterUs < 7.5) {
      if (primaryTerm.isNotEmpty) {
        await queryItunes(primaryTerm, 'song', 15, country: 'DE');
      }
      if (local.album.isNotEmpty && (primaryTerm.isEmpty || specificAlbum)) {
        await queryItunes(
          '${local.artist} ${local.album}'.trim(),
          'album',
          8,
          country: 'DE',
        );
      }
    }

    if (primaryTerm.isNotEmpty) {
      await queryDeezer(primaryTerm);
    }
    if (local.album.isNotEmpty && (primaryTerm.isEmpty || specificAlbum)) {
      await queryDeezer('${local.artist} ${local.album}'.trim(), album: true);
    }

    if (local.artist.isNotEmpty && scored.length < 6) {
      await queryAudioDb(
        local.artist,
        albumName: specificAlbum ? local.album : '',
      );
    }

    if (scored.length < 4) {
      final baseParts = <String>[
        if (local.title.isNotEmpty) 'recording:"${local.title}"',
        if (local.artist.isNotEmpty) 'artist:"${local.artist}"',
      ];
      if (baseParts.isNotEmpty) {
        await queryMusicBrainz(baseParts.join(' AND '));
      }
    }

    // Alternate sampler split extracted from Title when primary artist/album didn't match well.
    final altSearch = local.altFromTitle;
    final cleanAfterPrimary = scored.where((e) => !e.eval.isNoise).length;
    final topAfterPrimary = scored.isEmpty
        ? 0.0
        : scored.map((e) => e.eval.score).reduce(math.max);
    if (altSearch != null && (cleanAfterPrimary < 4 || topAfterPrimary < 7.5)) {
      final altTerm = '${altSearch.artist} ${altSearch.title}'.trim();
      if (altTerm.isNotEmpty) {
        await queryItunes(altTerm, 'song', 15);
        await queryItunes(altTerm, 'song', 15, country: 'DE');
        await queryDeezer(altTerm);
      }
      if (scored.where((e) => !e.eval.isNoise).length < 6) {
        await queryAudioDb(altSearch.artist);
      }
      if (scored.where((e) => !e.eval.isNoise).length < 4) {
        await queryMusicBrainz(
          'recording:"${altSearch.title}" AND artist:"${altSearch.artist}"',
        );
      }
    }

    // Fallbacks when combined queries returned nothing and at least one backend answered HTTP 200.
    String? fallbackNotice;
    if (scored.isEmpty && (itunesOk || deezerOk || audioDbOk || mbOk)) {
      if (local.title.isNotEmpty && local.artist.isNotEmpty) {
        if (itunesOk) {
          await queryItunes(local.title, 'song', 12);
          if (scored.isEmpty) {
            await queryItunes(local.title, 'song', 12, country: 'DE');
          }
        }
        if (scored.isEmpty && deezerOk) {
          await queryDeezer(local.title);
        }
        if (scored.isEmpty && mbOk) {
          await queryMusicBrainz('recording:"${local.title}"');
        }
        if (scored.isNotEmpty) {
          fallbackNotice =
              'No combined match — showing title-only results for "${local.title}".';
        }
      }

      if (scored.isEmpty &&
          local.artist.isNotEmpty &&
          (local.title.isNotEmpty || local.album.isNotEmpty)) {
        if (itunesOk) {
          await queryItunes(local.artist, 'album', 12);
          if (scored.length < 4) {
            await queryItunes(local.artist, 'album', 12, country: 'DE');
          }
          if (scored.length < 4) {
            await queryItunes(local.artist, 'song', 10);
          }
        }
        if (scored.isEmpty && deezerOk) {
          await queryDeezer(local.artist, album: true);
        }
        if (scored.isEmpty && audioDbOk) {
          await queryAudioDb(local.artist);
        }
        if (scored.isEmpty && mbOk) {
          await queryMusicBrainz('artist:"${local.artist}"');
        }
        if (scored.isNotEmpty) {
          fallbackNotice =
              'No combined or title match — showing artist-only results for "${local.artist}".';
        }
      }
    }

    if (scored.isNotEmpty) {
      final cleanMatches = scored.where((e) => !e.eval.isNoise).toList();
      final finalList = cleanMatches.length >= 2 ? cleanMatches : scored;
      finalList.sort((a, b) => b.eval.score.compareTo(a.eval.score));
      return ArtworkSearchResult(
        candidates: finalList.map((e) => e.candidate).toList(),
        notice: fallbackNotice,
      );
    }
    if (errors.isNotEmpty) {
      return ArtworkSearchResult(error: errors.join('\n'));
    }
    final queryLabel = '${local.artist} ${local.title} ${local.album}'.trim();
    return ArtworkSearchResult(
      error:
          'No cover art found for "$queryLabel". Try simplifying the search terms.',
    );
  }

  /// Downloads [candidate.fullUrl], caches it as `${trackId}_manual_<ts>`,
  /// removes older manual covers for the track, and persists the path in SQLite.
  Future<({String? path, String? error})> downloadAndApplyCandidate({
    required String trackId,
    required ArtworkCandidate candidate,
  }) async {
    try {
      if (!artworkDirectory.existsSync()) {
        artworkDirectory.createSync(recursive: true);
      }
      final resp = await _http
          .get(Uri.parse(candidate.fullUrl), headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) {
        return (
          path: null,
          error:
              'Failed to download cover art from ${candidate.source} (HTTP ${resp.statusCode}).',
        );
      }
      if (resp.bodyBytes.length < 500) {
        return (
          path: null,
          error:
              'Downloaded image from ${candidate.source} was empty or invalid.',
        );
      }
      final ext = _detectCoverImageExtension(resp.bodyBytes);
      if (ext == null) {
        return (
          path: null,
          error:
              'Downloaded file from ${candidate.source} is not a valid JPG, PNG, or WebP image.',
        );
      }

      // Clean up prior manual covers for this track.
      try {
        for (final entity in artworkDirectory.listSync()) {
          if (entity is File &&
              p.basename(entity.path).startsWith('${trackId}_manual_')) {
            entity.deleteSync();
          }
        }
      } catch (_) {}

      final ts = DateTime.now().millisecondsSinceEpoch;
      final file =
          File(p.join(artworkDirectory.path, '${trackId}_manual_$ts$ext'));
      await file.writeAsBytes(resp.bodyBytes, flush: true);
      database.updateTrackArtwork(trackId, file.path);
      return (path: file.path, error: null);
    } on TimeoutException {
      return (
        path: null,
        error:
            'Timed out downloading cover art from ${candidate.source}. Try another cover or check your connection.',
      );
    } on SocketException catch (e) {
      return (
        path: null,
        error: 'Network error downloading cover art: ${e.message}',
      );
    } on http.ClientException catch (e) {
      return (
        path: null,
        error: 'Network error downloading cover art: ${e.message}',
      );
    } catch (e) {
      return (
        path: null,
        error: 'Failed to save cover art: $e',
      );
    }
  }
}
