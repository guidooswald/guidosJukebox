import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/lyrics_data.dart';
import '../core/models/track.dart';
import '../data/jukebox_database.dart';
import 'lrc_parser.dart';

/// Hybrid Lyrics Pipeline (ADR-008):
/// SQLite Cache -> Embedded Tags -> Local .lrc Sidecar -> LRCLIB API Fallback -> Local Cache.
class LyricsResolver {
  LyricsResolver({
    required this.database,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final JukeboxDatabase database;
  final http.Client _http;

  Future<LyricsData> resolve(
    Track track, {
    bool allowOnlineLookup = true,
  }) async {
    // 1. SQLite cache
    final cached = database.getCachedLyrics(track.id);
    if (cached != null) {
      if (cached.hasLyrics || !allowOnlineLookup) {
        return cached;
      }
    }

    // 2. Embedded metadata lyrics
    if (track.embeddedLyrics != null &&
        track.embeddedLyrics!.trim().isNotEmpty) {
      final parsed = LrcParser.parse(
        trackId: track.id,
        source: LyricsSource.embedded,
        rawContent: track.embeddedLyrics!,
      );
      if (parsed.hasLyrics) {
        database.saveCachedLyrics(parsed);
        return parsed;
      }
    }

    // 3. Local .lrc or .txt sidecar file
    final dir = p.dirname(track.filePath);
    final base = p.basenameWithoutExtension(track.filePath);
    for (final ext in ['.lrc', '.txt']) {
      final sidecar = File(p.join(dir, '$base$ext'));
      if (sidecar.existsSync()) {
        try {
          final content = await sidecar.readAsString();
          final parsed = LrcParser.parse(
            trackId: track.id,
            source: LyricsSource.localLrc,
            rawContent: content,
          );
          if (parsed.hasLyrics) {
            database.saveCachedLyrics(parsed);
            return parsed;
          }
        } catch (_) {
          // Ignore unreadable sidecar files.
        }
      }
    }

    // 4. LRCLIB REST API fallback
    if (allowOnlineLookup && track.title.isNotEmpty) {
      try {
        final queryParams = <String, String>{
          'track_name': track.title,
          if (track.artist.isNotEmpty && track.artist != 'Unknown Artist')
            'artist_name': track.artist,
          if (track.album.isNotEmpty) 'album_name': track.album,
          if (track.durationMs > 0)
            'duration': (track.durationMs / 1000).round().toString(),
        };
        final uri = Uri.https('lrclib.net', '/api/get', queryParams);
        final resp = await _http.get(
          uri,
          headers: const {
            'User-Agent': 'GuidosJukebox/1.0 (https://github.com/guidooswald/guidosJukebox)',
          },
        ).timeout(const Duration(seconds: 5));

        if (resp.statusCode == 200) {
          final map = jsonDecode(resp.body) as Map<String, dynamic>;
          final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
          final plain = (map['plainLyrics'] as String?)?.trim() ?? '';
          final raw = synced.isNotEmpty ? synced : plain;
          if (raw.isNotEmpty) {
            final parsed = LrcParser.parse(
              trackId: track.id,
              source: LyricsSource.lrclib,
              rawContent: raw,
            );
            if (parsed.hasLyrics) {
              database.saveCachedLyrics(parsed);
              return parsed;
            }
          }
        }
      } catch (_) {
        // Offline or network timeout — fail gracefully.
      }
    }

    final empty = LyricsData.empty(track.id);
    database.saveCachedLyrics(empty);
    return empty;
  }
}
