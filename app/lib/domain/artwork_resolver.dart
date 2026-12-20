import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../data/jukebox_database.dart';

/// Fetches and caches album cover art locally (either as fallback or overriding embedded art).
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
  final Set<String> _attemptedOnlineIds = <String>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  static const Map<String, String> _headers = {
    'User-Agent':
        'GuidosJukebox/1.0 (https://github.com/guidooswald/guidosJukebox)',
  };

  /// Returns true when [path] points to a downloaded online cover art file (`*_online.*`).
  static bool isOnlineArtworkPath(String? path) =>
      path != null &&
      path.isNotEmpty &&
      p.basenameWithoutExtension(path).endsWith('_online');

  String? _findCachedOnlineFile(String trackId) {
    for (final ext in const ['.jpg', '.png']) {
      final candidate = File(p.join(artworkDirectory.path, '${trackId}_online$ext'));
      if (candidate.existsSync()) {
        return candidate.path;
      }
    }
    return null;
  }

  Future<String?> resolveArtwork(
    Track track, {
    bool allowOnlineLookup = true,
    bool forceOnline = false,
  }) {
    final key = '${track.id}:$forceOnline';
    final existingFuture = _inFlight[key];
    if (existingFuture != null) {
      return existingFuture;
    }
    final future = _resolveArtworkInternal(
      track,
      allowOnlineLookup: allowOnlineLookup,
      forceOnline: forceOnline,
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
  }) async {
    final rawExistingPath = track.artworkPath;
    final hasExistingFile = rawExistingPath != null &&
        rawExistingPath.isNotEmpty &&
        File(rawExistingPath).existsSync();
    final existingPath = hasExistingFile ? rawExistingPath : null;

    if (!forceOnline) {
      if (existingPath != null) {
        return existingPath;
      }
      final cachedOnline = _findCachedOnlineFile(track.id);
      if (cachedOnline != null) {
        database.updateTrackArtwork(track.id, cachedOnline);
        return cachedOnline;
      }
      if (!allowOnlineLookup || _attemptedFallbackIds.contains(track.id)) {
        return null;
      }
      _attemptedFallbackIds.add(track.id);
      _attemptedOnlineIds.add(track.id);
      return _fetchAndCacheOnline(track);
    }

    // Online-preferred mode: keep already-downloaded online cover art if present.
    if (existingPath != null && isOnlineArtworkPath(existingPath)) {
      return existingPath;
    }
    final cachedOnline = _findCachedOnlineFile(track.id);
    if (cachedOnline != null) {
      database.updateTrackArtwork(track.id, cachedOnline);
      return cachedOnline;
    }
    if (!allowOnlineLookup || _attemptedOnlineIds.contains(track.id)) {
      return existingPath;
    }
    _attemptedOnlineIds.add(track.id);
    _attemptedFallbackIds.add(track.id);

    final fetched = await _fetchAndCacheOnline(track);
    return fetched ?? existingPath;
  }

  Future<String?> _fetchAndCacheOnline(Track track) async {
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

    // 1. iTunes Search API (fast, high-resolution 600x600 cover art, no API key)
    if (cleanAlbum.isNotEmpty) {
      final albumTerm = '$cleanArtist $cleanAlbum'.trim();
      final byAlbum = await _tryItunesLookup(track.id, albumTerm);
      if (byAlbum != null) {
        database.updateTrackArtwork(track.id, byAlbum);
        return byAlbum;
      }
    }
    if (cleanTitle.isNotEmpty) {
      final titleTerm = '$cleanArtist $cleanTitle'.trim();
      final byTitle = await _tryItunesLookup(track.id, titleTerm);
      if (byTitle != null) {
        database.updateTrackArtwork(track.id, byTitle);
        return byTitle;
      }
    }

    // 2. MusicBrainz + Cover Art Archive fallback
    final caaSaved = await _tryCoverArtArchive(
      trackId: track.id,
      artist: cleanArtist,
      title: cleanTitle,
      album: cleanAlbum,
    );
    if (caaSaved != null) {
      database.updateTrackArtwork(track.id, caaSaved);
      return caaSaved;
    }

    return null;
  }

  Future<String?> _tryItunesLookup(String trackId, String term) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': term,
        'entity': 'song',
        'limit': '3',
      });
      final resp =
          await _http.get(uri, headers: _headers).timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final map = jsonDecode(resp.body) as Map<String, dynamic>;
      final results = (map['results'] as List<dynamic>?) ?? const [];
      for (final raw in results) {
        final item = raw as Map<String, dynamic>;
        final artUrl = (item['artworkUrl100'] as String?) ??
            (item['artworkUrl60'] as String?);
        if (artUrl == null || artUrl.isEmpty) continue;
        final hiResUrl = artUrl
            .replaceAll('100x100bb', '600x600bb')
            .replaceAll('60x60bb', '600x600bb');
        final saved = await _downloadAndSave(trackId, Uri.parse(hiResUrl));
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
  }) async {
    try {
      final parts = <String>[
        if (title.isNotEmpty) 'recording:"$title"',
        if (artist.isNotEmpty) 'artist:"$artist"',
        if (album.isNotEmpty) 'release:"$album"',
      ];
      if (parts.isEmpty) return null;

      final mbUri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
        'query': parts.join(' AND '),
        'fmt': 'json',
        'limit': '2',
      });
      final resp = await _http
          .get(mbUri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final recordings = (data['recordings'] as List<dynamic>?) ?? const [];
      for (final recRaw in recordings) {
        final rec = recRaw as Map<String, dynamic>;
        final releases = (rec['releases'] as List<dynamic>?) ?? const [];
        for (final relRaw in releases) {
          final rel = relRaw as Map<String, dynamic>;
          final relId = rel['id'] as String?;
          if (relId == null || relId.isEmpty) continue;
          final caaUri =
              Uri.https('coverartarchive.org', '/release/$relId/front-500');
          final saved = await _downloadAndSave(trackId, caaUri);
          if (saved != null) return saved;
        }
      }
    } catch (_) {
      // Ignore network/timeout errors.
    }
    return null;
  }

  Future<String?> _downloadAndSave(String trackId, Uri imageUri) async {
    try {
      final resp = await _http
          .get(imageUri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200 || resp.bodyBytes.length < 500) {
        return null;
      }
      final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
      final ext = contentType.contains('png') ? '.png' : '.jpg';
      final file = File(p.join(artworkDirectory.path, '${trackId}_online$ext'));
      await file.writeAsBytes(resp.bodyBytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }
}
