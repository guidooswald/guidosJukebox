import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../data/jukebox_database.dart';

/// Fetches and caches album cover art locally when a track lacks embedded artwork.
class ArtworkResolver {
  ArtworkResolver({
    required this.database,
    required this.artworkDirectory,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final JukeboxDatabase database;
  final Directory artworkDirectory;
  final http.Client _http;
  final Set<String> _attemptedIds = <String>{};

  static const Map<String, String> _headers = {
    'User-Agent':
        'GuidosJukebox/1.0 (https://github.com/guidooswald/guidosJukebox)',
  };

  Future<String?> resolveArtwork(
    Track track, {
    bool allowOnlineLookup = true,
  }) async {
    final existingPath = track.artworkPath;
    if (existingPath != null &&
        existingPath.isNotEmpty &&
        File(existingPath).existsSync()) {
      return existingPath;
    }

    if (!allowOnlineLookup || _attemptedIds.contains(track.id)) {
      return null;
    }
    _attemptedIds.add(track.id);

    if (!artworkDirectory.existsSync()) {
      artworkDirectory.createSync(recursive: true);
    }

    final cleanArtist =
        track.artist == 'Unknown Artist' ? '' : track.artist.trim();
    final querySubject =
        track.album.trim().isNotEmpty ? track.album.trim() : track.title.trim();
    final term = '$cleanArtist $querySubject'.trim();
    if (term.isEmpty) return null;

    // 1. iTunes Search API (fast, high-resolution 600x600 cover art, no API key)
    final itunesSaved = await _tryItunesLookup(track.id, term);
    if (itunesSaved != null) {
      database.updateTrackArtwork(track.id, itunesSaved);
      return itunesSaved;
    }

    // 2. MusicBrainz + Cover Art Archive fallback
    final caaSaved = await _tryCoverArtArchive(
      trackId: track.id,
      artist: cleanArtist,
      title: track.title.trim(),
      album: track.album.trim(),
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
      final file = File(p.join(artworkDirectory.path, '$trackId$ext'));
      await file.writeAsBytes(resp.bodyBytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }
}
