import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/lyrics_data.dart';
import '../core/models/track.dart';
import '../data/jukebox_database.dart';
import 'lrc_parser.dart';

/// A single LRCLIB search candidate returned for manual lyrics selection.
class LyricsCandidate {
  const LyricsCandidate({
    required this.id,
    required this.trackName,
    required this.artistName,
    required this.albumName,
    required this.durationSec,
    required this.syncedLyrics,
    required this.plainLyrics,
  });

  final int id;
  final String trackName;
  final String artistName;
  final String albumName;
  final double? durationSec;
  final String syncedLyrics;
  final String plainLyrics;

  bool get hasSynced => syncedLyrics.trim().isNotEmpty;
  bool get hasPlain => plainLyrics.trim().isNotEmpty;
  bool get hasAnyLyrics => hasSynced || hasPlain;
}

/// Result of a manual LRCLIB search with either candidates or a user-facing error message.
class LyricsSearchResult {
  const LyricsSearchResult({
    this.candidates = const [],
    this.error,
  });

  final List<LyricsCandidate> candidates;
  final String? error;
}

/// Hybrid Lyrics Pipeline (ADR-008):
/// SQLite Cache -> Embedded Tags -> Local .lrc Sidecar -> LRCLIB API (duration-matched) -> Local Cache.
class LyricsResolver {
  LyricsResolver({
    required this.database,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final JukeboxDatabase database;
  final http.Client _http;
  final Set<String> _attemptedOnlineSyncUpgrade = {};

  static const Map<String, String> _headers = {
    'User-Agent':
        'GuidosJukebox/1.0 (https://github.com/guidooswald/guidosJukebox)',
  };

  static const List<String> _variantMarkers = [
    'remix',
    'extended',
    'club mix',
    'live',
    'acoustic',
    'dub',
    'instrumental',
    'vip',
    'bootleg',
    'rework',
  ];

  static bool _isVariantCompatible(String localTitle, String candidateTitle) {
    final l = localTitle.toLowerCase();
    final c = candidateTitle.toLowerCase();
    for (final marker in _variantMarkers) {
      final inLocal = l.contains(marker);
      final inCand = c.contains(marker);
      if (inLocal != inCand) {
        return false;
      }
    }
    return true;
  }

  LyricsData _sanitizeLrclibResult(
    LyricsData data, {
    required int effectiveDurationMs,
  }) {
    if (data.isSynced &&
        data.source == LyricsSource.lrclib &&
        !LrcParser.isTimingSane(
          data.lines,
          trackDurationMs: effectiveDurationMs > 0 ? effectiveDurationMs : null,
        )) {
      final downgraded = LyricsData(
        trackId: data.trackId,
        source: data.source,
        isSynced: false,
        lines: const [],
        plainText: data.plainText,
      );
      database.saveCachedLyrics(downgraded);
      return downgraded;
    }
    return data;
  }

  Future<LyricsData> resolve(
    Track track, {
    bool allowOnlineLookup = true,
    int? actualDurationMs,
  }) async {
    final effectiveDurationMs =
        (actualDurationMs != null && actualDurationMs > 0)
            ? actualDurationMs
            : track.durationMs;

    // 1. SQLite cache
    final cached = database.getCachedLyrics(track.id);
    if (cached != null) {
      if (cached.hasLyrics &&
          !cached.isSynced &&
          cached.source == LyricsSource.embedded &&
          allowOnlineLookup &&
          !_attemptedOnlineSyncUpgrade.contains(track.id)) {
        _attemptedOnlineSyncUpgrade.add(track.id);
        final upgraded = await _tryFindSyncedFromSidecarOrOnline(
          track,
          allowOnlineLookup: true,
          effectiveDurationMs: effectiveDurationMs,
        );
        if (upgraded != null) {
          database.saveCachedLyrics(upgraded);
          return upgraded;
        }
        return cached;
      }
      if (cached.hasLyrics || !allowOnlineLookup) {
        return _sanitizeLrclibResult(
          cached,
          effectiveDurationMs: effectiveDurationMs,
        );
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
        if (parsed.isSynced) {
          database.saveCachedLyrics(parsed);
          return parsed;
        }
        if (allowOnlineLookup) {
          _attemptedOnlineSyncUpgrade.add(track.id);
        }
        final upgraded = await _tryFindSyncedFromSidecarOrOnline(
          track,
          allowOnlineLookup: allowOnlineLookup,
          effectiveDurationMs: effectiveDurationMs,
        );
        if (upgraded != null) {
          database.saveCachedLyrics(upgraded);
          return upgraded;
        }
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
          return _sanitizeLrclibResult(
            parsed,
            effectiveDurationMs: effectiveDurationMs,
          );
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
          return _sanitizeLrclibResult(
            parsed,
            effectiveDurationMs: effectiveDurationMs,
          );
        }
      }
    }

    final empty = LyricsData.empty(track.id);
    database.saveCachedLyrics(empty);
    return empty;
  }

  Future<LyricsData?> _tryFindSyncedFromSidecarOrOnline(
    Track track, {
    required bool allowOnlineLookup,
    required int effectiveDurationMs,
  }) async {
    final dir = p.dirname(track.filePath);
    final base = p.basenameWithoutExtension(track.filePath);
    final sidecar = File(p.join(dir, '$base.lrc'));
    if (sidecar.existsSync()) {
      try {
        final content = await sidecar.readAsString();
        final parsed = LrcParser.parse(
          trackId: track.id,
          source: LyricsSource.localLrc,
          rawContent: content,
        );
        if (parsed.isSynced &&
            LrcParser.isTimingSane(
              parsed.lines,
              trackDurationMs:
                  effectiveDurationMs > 0 ? effectiveDurationMs : null,
            )) {
          return parsed;
        }
      } catch (_) {
        // Ignore unreadable sidecar files.
      }
    }

    if (!allowOnlineLookup || track.title.isEmpty) {
      return null;
    }

    final targetSec =
        effectiveDurationMs > 0 ? (effectiveDurationMs / 1000.0) : null;

    final exactRaw = await _tryLrclibGet(track, targetSec, syncedOnly: true);
    if (exactRaw != null) {
      final parsed = LrcParser.parse(
        trackId: track.id,
        source: LyricsSource.lrclib,
        rawContent: exactRaw,
      );
      if (parsed.isSynced &&
          LrcParser.isTimingSane(
            parsed.lines,
            trackDurationMs:
                effectiveDurationMs > 0 ? effectiveDurationMs : null,
          )) {
        return parsed;
      }
    }

    final searchRaw =
        await _tryLrclibSearch(track, targetSec, syncedOnly: true);
    if (searchRaw != null) {
      final parsed = LrcParser.parse(
        trackId: track.id,
        source: LyricsSource.lrclib,
        rawContent: searchRaw,
      );
      if (parsed.isSynced &&
          LrcParser.isTimingSane(
            parsed.lines,
            trackDurationMs:
                effectiveDurationMs > 0 ? effectiveDurationMs : null,
          )) {
        return parsed;
      }
    }

    return null;
  }

  Future<String?> _tryLrclibGet(
    Track track,
    double? targetSec, {
    bool syncedOnly = false,
  }) async {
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
      final hitTitle = (map['trackName'] as String?) ?? '';
      final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
      final plain = (map['plainLyrics'] as String?)?.trim() ?? '';

      final durOk = targetSec == null ||
          (hitDur != null && (hitDur - targetSec).abs() <= 4.0);
      final variantOk =
          hitTitle.isEmpty || _isVariantCompatible(track.title, hitTitle);

      if (synced.isNotEmpty && durOk && variantOk) {
        return synced;
      }
      if (!syncedOnly &&
          plain.isNotEmpty &&
          (targetSec == null ||
              hitDur == null ||
              (hitDur - targetSec).abs() <= 12.0)) {
        return plain;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _tryLrclibSearch(
    Track track,
    double? targetSec, {
    bool syncedOnly = false,
  }) async {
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
        final hitTitle = (map['trackName'] as String?) ?? '';
        final dur = (map['duration'] as num?)?.toDouble();
        final diff =
            (targetSec != null && dur != null) ? (dur - targetSec).abs() : 0.0;
        final variantOk =
            hitTitle.isEmpty || _isVariantCompatible(track.title, hitTitle);

        if (synced.isNotEmpty && variantOk) {
          if (targetSec == null || diff <= 4.0) {
            if (diff < bestSyncedDiff) {
              bestSyncedDiff = diff;
              bestSynced = synced;
            }
          }
        } else if (!syncedOnly && plain.isNotEmpty && bestPlain == null) {
          bestPlain = plain;
        }
      }
      return bestSynced ?? (syncedOnly ? null : bestPlain);
    } catch (_) {
      return null;
    }
  }

  /// Searches LRCLIB interactively using editable [title], [artist], and [album] inputs,
  /// returning sorted candidates (synced first) or a descriptive error message.
  Future<LyricsSearchResult> searchOnlineCandidates({
    required String title,
    String artist = '',
    String album = '',
    int? targetDurationMs,
  }) async {
    final cleanTitle = title.trim();
    final cleanArtist = artist.trim();
    final cleanAlbum = album.trim();

    if (cleanTitle.isEmpty && cleanArtist.isEmpty) {
      return const LyricsSearchResult(
        error: 'Enter at least a song title or artist name to search.',
      );
    }

    final attempts = <Map<String, String>>[
      {
        if (cleanTitle.isNotEmpty) 'track_name': cleanTitle,
        if (cleanArtist.isNotEmpty) 'artist_name': cleanArtist,
        if (cleanAlbum.isNotEmpty) 'album_name': cleanAlbum,
      },
      if (cleanAlbum.isNotEmpty)
        {
          if (cleanTitle.isNotEmpty) 'track_name': cleanTitle,
          if (cleanArtist.isNotEmpty) 'artist_name': cleanArtist,
        },
      {
        'q': '$cleanArtist $cleanTitle'.trim(),
      },
    ];

    List<dynamic> rawResults = const [];
    for (final params in attempts) {
      final uri = Uri.https('lrclib.net', '/api/search', params);
      final http.Response resp;
      try {
        resp = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
      } on TimeoutException {
        return const LyricsSearchResult(
          error:
              'LRCLIB request timed out. Check your internet connection and try again.',
        );
      } on SocketException catch (e) {
        return LyricsSearchResult(
          error: 'Network error reaching LRCLIB: ${e.message}',
        );
      } on http.ClientException catch (e) {
        return LyricsSearchResult(
          error: 'Network error reaching LRCLIB: ${e.message}',
        );
      } catch (e) {
        return LyricsSearchResult(
          error: 'Failed to reach LRCLIB: $e',
        );
      }

      if (resp.statusCode != 200) {
        return LyricsSearchResult(
          error: 'LRCLIB search failed (HTTP ${resp.statusCode}).',
        );
      }

      try {
        final decoded = jsonDecode(resp.body);
        if (decoded is! List<dynamic>) {
          return const LyricsSearchResult(
            error: 'Unexpected response format from LRCLIB.',
          );
        }
        rawResults = decoded;
      } catch (_) {
        return const LyricsSearchResult(
          error: 'Unexpected response format from LRCLIB.',
        );
      }

      if (rawResults.isNotEmpty) {
        break;
      }
    }

    final candidates = <LyricsCandidate>[];
    for (final item in rawResults) {
      if (item is! Map<String, dynamic>) continue;
      final synced = (item['syncedLyrics'] as String?)?.trim() ?? '';
      final plain = (item['plainLyrics'] as String?)?.trim() ?? '';
      if (synced.isEmpty && plain.isEmpty) continue;
      candidates.add(
        LyricsCandidate(
          id: (item['id'] as num?)?.toInt() ?? 0,
          trackName: (item['trackName'] as String?)?.trim() ?? cleanTitle,
          artistName: (item['artistName'] as String?)?.trim() ?? cleanArtist,
          albumName: (item['albumName'] as String?)?.trim() ?? '',
          durationSec: (item['duration'] as num?)?.toDouble(),
          syncedLyrics: synced,
          plainLyrics: plain,
        ),
      );
    }

    if (candidates.isEmpty) {
      final byPart = cleanArtist.isNotEmpty ? ' by $cleanArtist' : '';
      return LyricsSearchResult(
        error:
            'No lyrics found on LRCLIB for "$cleanTitle"$byPart. Try editing the title or removing "(Remastered)" / "(Feat. ...)" tags.',
      );
    }

    final targetSec = (targetDurationMs != null && targetDurationMs > 0)
        ? targetDurationMs / 1000.0
        : null;
    candidates.sort((a, b) {
      if (a.hasSynced != b.hasSynced) {
        return a.hasSynced ? -1 : 1;
      }
      if (targetSec != null) {
        final diffA =
            a.durationSec != null ? (a.durationSec! - targetSec).abs() : 9999.0;
        final diffB =
            b.durationSec != null ? (b.durationSec! - targetSec).abs() : 9999.0;
        return diffA.compareTo(diffB);
      }
      return 0;
    });

    return LyricsSearchResult(candidates: candidates);
  }
}
