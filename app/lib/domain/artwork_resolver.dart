import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../data/jukebox_database.dart';

/// A single online cover art candidate for manual selection.
class ArtworkCandidate {
  const ArtworkCandidate({
    required this.title,
    required this.artist,
    required this.album,
    required this.previewUrl,
    required this.fullUrl,
    required this.source,
  });

  final String title;
  final String artist;
  final String album;
  final String previewUrl;
  final String fullUrl;
  final String source;
}

/// Result of a manual cover art search with either candidates or an error message.
class ArtworkSearchResult {
  const ArtworkSearchResult({
    this.candidates = const [],
    this.error,
  });

  final List<ArtworkCandidate> candidates;
  final String? error;
}

/// Fetches and caches album cover art locally (either as fallback or overriding embedded art),
/// with optional strict artist/track/album matching to avoid wrong covers.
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

  static const List<String> _compilationMarkers = [
    'top 100',
    'hits',
    'best of',
    'various',
    'compilation',
    'chart',
    'party',
    'bravo',
    'now that',
    'club',
    'unknown',
    'single',
  ];

  static const Set<String> _stopWords = {
    'the',
    'a',
    'an',
    'feat',
    'ft',
    'and',
    'of',
  };

  /// Returns true when [path] points to a manually chosen online cover (`*_manual_*`).
  static bool isManualArtworkPath(String? path) =>
      path != null &&
      path.isNotEmpty &&
      p.basenameWithoutExtension(path).contains('_manual_');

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

  static String _normalizePlain(String input) {
    final stripped = input
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return stripped;
  }

  static Set<String> _normalizeTokens(String input) {
    final plain = _normalizePlain(input);
    if (plain.isEmpty) return const {};
    return plain
        .split(' ')
        .where((t) => t.isNotEmpty && !_stopWords.contains(t))
        .toSet();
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

  static bool _isGenericCompilationAlbum(String album) {
    final a = album.toLowerCase().trim();
    if (a.isEmpty) return true;
    for (final marker in _compilationMarkers) {
      if (a.contains(marker)) return true;
    }
    return false;
  }

  static double _tokenOverlap(String localRaw, String candRaw) {
    final localNorm = _normalizePlain(localRaw);
    final candNorm = _normalizePlain(candRaw);
    if (localNorm.isEmpty || candNorm.isEmpty) return 0.0;
    if (localNorm == candNorm ||
        candNorm.contains(localNorm) ||
        localNorm.contains(candNorm)) {
      return 1.0;
    }
    final localTokens = _normalizeTokens(localRaw);
    final candTokens = _normalizeTokens(candRaw);
    if (localTokens.isEmpty || candTokens.isEmpty) return 0.0;
    var hits = 0;
    for (final tok in localTokens) {
      if (candTokens.contains(tok)) hits++;
    }
    return hits / localTokens.length;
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
      final strictFetched = await _fetchAndCacheOnline(track, strictMatch: true);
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

    final cleanArtist =
        track.artist == 'Unknown Artist' ? '' : track.artist.trim();
    final cleanAlbum = track.album.trim();
    final cleanTitle = track.title.trim();

    if (cleanArtist.isEmpty && cleanAlbum.isEmpty && cleanTitle.isEmpty) {
      return null;
    }

    // 1. iTunes Search API: search song (artist + title) first for higher accuracy.
    if (cleanTitle.isNotEmpty) {
      final songTerm = '$cleanArtist $cleanTitle'.trim();
      final bySong = await _tryItunesLookup(
        trackId: track.id,
        term: songTerm,
        entity: 'song',
        localArtist: cleanArtist,
        localTitle: cleanTitle,
        localAlbum: cleanAlbum,
        strictMatch: strictMatch,
      );
      if (bySong != null) {
        database.updateTrackArtwork(track.id, bySong);
        return bySong;
      }
    }

    // Only search by album when album looks specific (not a generic compilation).
    if (cleanAlbum.isNotEmpty && !_isGenericCompilationAlbum(cleanAlbum)) {
      final albumTerm = '$cleanArtist $cleanAlbum'.trim();
      final byAlbum = await _tryItunesLookup(
        trackId: track.id,
        term: albumTerm,
        entity: 'album',
        localArtist: cleanArtist,
        localTitle: cleanTitle,
        localAlbum: cleanAlbum,
        strictMatch: strictMatch,
      );
      if (byAlbum != null) {
        database.updateTrackArtwork(track.id, byAlbum);
        return byAlbum;
      }
    }

    // 2. MusicBrainz + Cover Art Archive fallback
    final caaSaved = await _tryCoverArtArchive(
      trackId: track.id,
      artist: cleanArtist,
      title: cleanTitle,
      album: cleanAlbum,
      strictMatch: strictMatch,
    );
    if (caaSaved != null) {
      database.updateTrackArtwork(track.id, caaSaved);
      return caaSaved;
    }

    return null;
  }

  Future<String?> _tryItunesLookup({
    required String trackId,
    required String term,
    required String entity,
    required String localArtist,
    required String localTitle,
    required String localAlbum,
    required bool strictMatch,
  }) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': term,
        'entity': entity,
        'limit': '10',
      });
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final map = jsonDecode(resp.body) as Map<String, dynamic>;
      final results = (map['results'] as List<dynamic>?) ?? const [];
      final localCombined = '$localArtist $localTitle $localAlbum';
      final albumIsGeneric = _isGenericCompilationAlbum(localAlbum);

      final scored = <({Map<String, dynamic> item, double score})>[];
      for (final raw in results) {
        final item = raw as Map<String, dynamic>;
        final artUrl = (item['artworkUrl100'] as String?) ??
            (item['artworkUrl60'] as String?);
        if (artUrl == null || artUrl.isEmpty) continue;

        final candArtist = (item['artistName'] as String?) ?? '';
        final candTitle = (item['trackName'] as String?) ?? '';
        final candAlbum = (item['collectionName'] as String?) ?? '';
        final candCombined = '$candArtist $candTitle $candAlbum';

        if (_hasNoiseKeyword(candCombined, localCombined)) {
          continue;
        }

        final artistOverlap =
            localArtist.isEmpty ? 0.0 : _tokenOverlap(localArtist, candArtist);
        final titleOverlap =
            localTitle.isEmpty ? 0.0 : _tokenOverlap(localTitle, candTitle);
        final albumOverlap =
            (localAlbum.isEmpty || albumIsGeneric)
                ? 0.0
                : _tokenOverlap(localAlbum, candAlbum);

        if (strictMatch) {
          final artistOk = localArtist.isEmpty || artistOverlap >= 0.6;
          final subjectOk =
              titleOverlap >= 0.65 || (!albumIsGeneric && albumOverlap >= 0.7);
          if (!artistOk || !subjectOk) {
            continue;
          }
        }

        var score = artistOverlap * 3.0 + titleOverlap * 3.5 + albumOverlap * 2.0;
        if (_isGenericCompilationAlbum(candAlbum)) {
          score -= 0.75;
        }
        if (strictMatch || score > 0 || scored.isEmpty) {
          scored.add((item: item, score: score));
        }
      }

      if (scored.isEmpty) return null;
      scored.sort((a, b) => b.score.compareTo(a.score));

      for (final entry in scored.take(3)) {
        final artUrl = (entry.item['artworkUrl100'] as String?) ??
            (entry.item['artworkUrl60'] as String?);
        if (artUrl == null || artUrl.isEmpty) continue;
        final hiResUrl = artUrl
            .replaceAll('100x100bb', '600x600bb')
            .replaceAll('60x60bb', '600x600bb');
        final saved = await _downloadAndSave(
          trackId,
          Uri.parse(hiResUrl),
          strictMatch: strictMatch,
        );
        if (saved != null) return saved;
      }
    } catch (_) {
      // Offline or rate-limited; fail gracefully.
    }
    return null;
  }

  Future<String?> _tryCoverArtArchive({
    required String trackId,
    required String artist,
    required String title,
    required String album,
    required bool strictMatch,
  }) async {
    try {
      final parts = <String>[
        if (title.isNotEmpty) 'recording:"$title"',
        if (artist.isNotEmpty) 'artist:"$artist"',
        if (album.isNotEmpty && !_isGenericCompilationAlbum(album))
          'release:"$album"',
      ];
      if (parts.isEmpty) return null;

      final mbUri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
        'query': parts.join(' AND '),
        'fmt': 'json',
        'limit': '5',
      });
      final resp = await _http
          .get(mbUri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final recordings = (data['recordings'] as List<dynamic>?) ?? const [];
      for (final recRaw in recordings) {
        final rec = recRaw as Map<String, dynamic>;
        final score = (rec['score'] as num?)?.toInt() ?? 0;
        final recTitle = (rec['title'] as String?) ?? '';
        final artistCredits = (rec['artist-credit'] as List<dynamic>?) ?? const [];
        final candArtist = artistCredits
            .map((c) => (c is Map<String, dynamic>) ? (c['name'] as String? ?? '') : '')
            .join(' ');

        if (strictMatch) {
          if (score < 85) continue;
          if (artist.isNotEmpty && _tokenOverlap(artist, candArtist) < 0.6) {
            continue;
          }
          if (title.isNotEmpty && _tokenOverlap(title, recTitle) < 0.65) {
            continue;
          }
        }

        final releases = (rec['releases'] as List<dynamic>?) ?? const [];
        for (final relRaw in releases) {
          final rel = relRaw as Map<String, dynamic>;
          final relId = rel['id'] as String?;
          if (relId == null || relId.isEmpty) continue;
          final caaUri =
              Uri.https('coverartarchive.org', '/release/$relId/front-500');
          final saved = await _downloadAndSave(
            trackId,
            caaUri,
            strictMatch: strictMatch,
          );
          if (saved != null) return saved;
        }
      }
    } catch (_) {
      // Ignore network/timeout errors.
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
      final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
      final ext = contentType.contains('png') ? '.png' : '.jpg';
      final suffix = strictMatch ? '_online_strict' : '_online';
      final file = File(p.join(artworkDirectory.path, '$trackId$suffix$ext'));
      await file.writeAsBytes(resp.bodyBytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Searches iTunes and Cover Art Archive interactively using editable fields,
  /// returning unique candidates or user-facing error details.
  Future<ArtworkSearchResult> searchOnlineCandidates({
    required String artist,
    required String title,
    String album = '',
  }) async {
    final cleanArtist = artist.trim();
    final cleanTitle = title.trim();
    final cleanAlbum = album.trim();

    if (cleanArtist.isEmpty && cleanTitle.isEmpty && cleanAlbum.isEmpty) {
      return const ArtworkSearchResult(
        error: 'Enter at least an artist, title, or album to search.',
      );
    }

    final candidates = <ArtworkCandidate>[];
    final seenFullUrls = <String>{};
    final errors = <String>[];

    void addCandidate(ArtworkCandidate c) {
      if (c.fullUrl.isEmpty || !seenFullUrls.add(c.fullUrl)) return;
      candidates.add(c);
    }

    Future<void> queryItunes(String term, String entity, int limit) async {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': term,
        'entity': entity,
        'limit': limit.toString(),
      });
      try {
        final resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) {
          errors.add('iTunes search failed (HTTP ${resp.statusCode}).');
          return;
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) {
          errors.add('Unexpected response format from iTunes.');
          return;
        }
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
            ArtworkCandidate(
              title: (raw['trackName'] as String?)?.trim() ??
                  (raw['collectionName'] as String?)?.trim() ??
                  cleanTitle,
              artist: (raw['artistName'] as String?)?.trim() ?? cleanArtist,
              album: (raw['collectionName'] as String?)?.trim() ?? '',
              previewUrl: previewUrl,
              fullUrl: fullUrl,
              source: 'iTunes',
            ),
          );
        }
      } on TimeoutException {
        errors.add('iTunes search timed out. Check your internet connection.');
      } on SocketException catch (e) {
        errors.add('Network error reaching iTunes: ${e.message}');
      } on http.ClientException catch (e) {
        errors.add('Network error reaching iTunes: ${e.message}');
      } catch (e) {
        errors.add('iTunes search error: $e');
      }
    }

    final primaryTerm = '$cleanArtist $cleanTitle'.trim();
    if (primaryTerm.isNotEmpty) {
      await queryItunes(primaryTerm, 'song', 12);
    }
    if (cleanAlbum.isNotEmpty) {
      final albumTerm = '$cleanArtist $cleanAlbum'.trim();
      await queryItunes(albumTerm, 'album', 6);
    }

    if (candidates.length < 4) {
      final parts = <String>[
        if (cleanTitle.isNotEmpty) 'recording:"$cleanTitle"',
        if (cleanArtist.isNotEmpty) 'artist:"$cleanArtist"',
        if (cleanAlbum.isNotEmpty) 'release:"$cleanAlbum"',
      ];
      if (parts.isNotEmpty) {
        final mbUri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
          'query': parts.join(' AND '),
          'fmt': 'json',
          'limit': '6',
        });
        try {
          final resp = await _http
              .get(mbUri, headers: _headers)
              .timeout(const Duration(seconds: 8));
          if (resp.statusCode != 200) {
            errors.add('MusicBrainz search failed (HTTP ${resp.statusCode}).');
          } else {
            final data = jsonDecode(resp.body) as Map<String, dynamic>;
            final recordings =
                (data['recordings'] as List<dynamic>?) ?? const [];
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
              final releases =
                  (recRaw['releases'] as List<dynamic>?) ?? const [];
              for (final relRaw in releases.take(2)) {
                if (relRaw is! Map<String, dynamic>) continue;
                final relId = relRaw['id'] as String?;
                if (relId == null || relId.isEmpty) continue;
                final relTitle = (relRaw['title'] as String?)?.trim() ?? '';
                addCandidate(
                  ArtworkCandidate(
                    title: recTitle.isNotEmpty ? recTitle : relTitle,
                    artist: candArtist.isNotEmpty ? candArtist : cleanArtist,
                    album: relTitle,
                    previewUrl:
                        'https://coverartarchive.org/release/$relId/front-250',
                    fullUrl:
                        'https://coverartarchive.org/release/$relId/front-500',
                    source: 'Cover Art Archive',
                  ),
                );
              }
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
    }

    if (candidates.isNotEmpty) {
      return ArtworkSearchResult(candidates: candidates);
    }
    if (errors.isNotEmpty) {
      return ArtworkSearchResult(error: errors.join('\n'));
    }
    final queryLabel = '$cleanArtist $cleanTitle $cleanAlbum'.trim();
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

      // Clean up prior manual covers for this track.
      try {
        for (final entity in artworkDirectory.listSync()) {
          if (entity is File &&
              p.basename(entity.path).startsWith('${trackId}_manual_')) {
            entity.deleteSync();
          }
        }
      } catch (_) {}

      final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
      final ext = contentType.contains('png') ? '.png' : '.jpg';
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
