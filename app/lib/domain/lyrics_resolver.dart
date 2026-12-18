import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/lyrics_data.dart';
import '../core/models/track.dart';
import '../data/jukebox_database.dart';
import 'lrc_parser.dart';

/// Hybrid Lyrics Pipeline (ADR-008):
/// SQLite Cache -> Embedded Tags -> Local .lrc Sidecar -> LRCLIB API (duration-matched) -> Local Cache.
class LyricsResolver {
  LyricsResolver({
    required this.database,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final JukeboxDatabase database;
  final http.Client _http;

  static const Map<String, String> _headers = {
    'User-Agent':
        'GuidosJukebox/1.0 (https://github.com/guidooswald/guidosJukebox)',
  };

  Future<LyricsData> resolve(
    Track track, {
    bool allowOnlineLookup = true,
    int? actualDurationMs,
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

    // 4. LRCLIB REST API fallback (using true decoded audio duration for tight sync)
    if (allowOnlineLookup && track.title.isNotEmpty) {
      final effectiveDurationMs =
          (actualDurationMs != null && actualDurationMs > 0)
              ? actualDurationMs
              : track.durationMs;
      final targetSec =
          effectiveDurationMs > 0 ? (effectiveDurationMs / 1000.0) : null;

      final exactRaw = await _tryLrclibGet(track, targetSec);
      if (exactRaw != null) {
        final parsed = LrcParser.parse(
          trackId: track.id,
          source: LyricsSource.lrclib,
          rawContent: exactRaw,
        );
        if (parsed.hasLyrics) {
          database.saveCachedLyrics(parsed);
          return parsed;
        }
      }

      final searchRaw = await _tryLrclibSearch(track, targetSec);
      if (searchRaw != null) {
        final parsed = LrcParser.parse(
          trackId: track.id,
          source: LyricsSource.lrclib,
          rawContent: searchRaw,
        );
        if (parsed.hasLyrics) {
          database.saveCachedLyrics(parsed);
          return parsed;
        }
      }
    }

    final empty = LyricsData.empty(track.id);
    database.saveCachedLyrics(empty);
    return empty;
  }

  Future<String?> _tryLrclibGet(Track track, double? targetSec) async {
    try {
      final queryParams = <String, String>{
        'track_name': track.title,
        if (track.artist.isNotEmpty && track.artist != 'Unknown Artist')
          'artist_name': track.artist,
        if (track.album.isNotEmpty) 'album_name': track.album,
        if (targetSec != null) 'duration': targetSec.round().toString(),
      };
      final uri = Uri.https('lrclib.net', '/api/get', queryParams);
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final map = jsonDecode(resp.body) as Map<String, dynamic>;
      final hitDur = (map['duration'] as num?)?.toDouble();
      if (targetSec != null &&
          hitDur != null &&
          (hitDur - targetSec).abs() > 6.0) {
        return null;
      }
      final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
      final plain = (map['plainLyrics'] as String?)?.trim() ?? '';
      final raw = synced.isNotEmpty ? synced : plain;
      return raw.isNotEmpty ? raw : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _tryLrclibSearch(Track track, double? targetSec) async {
    try {
      final queryParams = <String, String>{
        'track_name': track.title,
        if (track.artist.isNotEmpty && track.artist != 'Unknown Artist')
          'artist_name': track.artist,
      };
      final uri = Uri.https('lrclib.net', '/api/search', queryParams);
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final results = jsonDecode(resp.body) as List<dynamic>;
      String? bestSynced;
      double bestSyncedDiff = double.infinity;
      String? bestPlain;

      for (final item in results) {
        final map = item as Map<String, dynamic>;
        final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
        final plain = (map['plainLyrics'] as String?)?.trim() ?? '';
        final dur = (map['duration'] as num?)?.toDouble();
        final diff =
            (targetSec != null && dur != null) ? (dur - targetSec).abs() : 0.0;

        if (synced.isNotEmpty) {
          if (targetSec == null || diff <= 8.0) {
            if (diff < bestSyncedDiff) {
              bestSyncedDiff = diff;
              bestSynced = synced;
            }
          }
        } else if (plain.isNotEmpty && bestPlain == null) {
          bestPlain = plain;
        }
      }
      return bestSynced ?? bestPlain;
    } catch (_) {
      return null;
    }
  }
}
