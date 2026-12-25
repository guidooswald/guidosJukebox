import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models/lyrics_data.dart';
import '../core/models/track.dart';
import '../data/jukebox_database.dart';
import 'lrc_parser.dart';
import 'track_metadata_parser.dart';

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
    this.notice,
  });

  final List<LyricsCandidate> candidates;
  final String? error;

  /// Optional informational banner shown when a fallback query (title-only or artist-only) was used.
  final String? notice;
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

  static String _normalizeForMatch(String input) {
    return TrackMetadataParser.stripTrackPrefix(input)
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static List<({String artist, String title, String album})>
      _resolveLookupTargets({
    required String title,
    required String artist,
    required String album,
  }) {
    final rawArtist = artist.trim();
    final cleanArtist =
        rawArtist.toLowerCase() == 'unknown artist' ? '' : rawArtist;
    final cleanTitle = TrackMetadataParser.stripTrackPrefix(title.trim());
    final cleanAlbum = album.trim();

    final primary = (artist: cleanArtist, title: cleanTitle, album: cleanAlbum);
    final split = TrackMetadataParser.splitArtistAndTitleFromTitle(title);
    if (split == null) {
      return [primary];
    }

    final splitTarget = (artist: split.artist, title: split.title, album: '');
    final isSampler = cleanArtist.isEmpty ||
        TrackMetadataParser.isGenericSamplerArtist(cleanArtist) ||
        TrackMetadataParser.isGenericCompilationAlbum(cleanAlbum);
    if (isSampler) {
      return [splitTarget, primary];
    }

    final leftSim = _stringSimilarity(split.artist, cleanArtist);
    final rightSim = _stringSimilarity(split.title, cleanArtist);
    if (leftSim >= 0.60 && leftSim >= rightSim) {
      return [
        (artist: cleanArtist, title: split.title, album: cleanAlbum),
        primary,
      ];
    }
    if (rightSim >= 0.60 && rightSim > leftSim) {
      return [
        (artist: cleanArtist, title: split.artist, album: cleanAlbum),
        primary,
      ];
    }

    // Artist tag is non-generic and unrelated to either side: try primary first,
    // then fall back to the title-extracted (artist, title) pair.
    return [primary, splitTarget];
  }

  static int _levenshtein(String a, String b) {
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
        curr[j] = math.min(
          prev[j] + 1,
          math.min(curr[j - 1] + 1, prev[j - 1] + cost),
        );
      }
      for (var j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }

  static double _stringSimilarity(String rawA, String rawB) {
    final a = _normalizeForMatch(rawA);
    final b = _normalizeForMatch(rawB);
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;

    final shorter = a.length <= b.length ? a : b;
    final longer = a.length <= b.length ? b : a;
    if (shorter.length >= 4 &&
        longer.contains(shorter) &&
        (shorter.length / longer.length) >= 0.5) {
      return 0.9;
    }

    final tokA = a.split(' ').where((t) => t.isNotEmpty).toSet();
    final tokB = b.split(' ').where((t) => t.isNotEmpty).toSet();
    var tokenScore = 0.0;
    if (tokA.isNotEmpty && tokB.isNotEmpty) {
      final overlap = tokA.intersection(tokB).length;
      final denom = math.max(tokA.length, tokB.length);
      tokenScore = overlap / denom;
    }

    final maxLen = math.max(a.length, b.length);
    final levScore = (1.0 - _levenshtein(a, b) / maxLen).clamp(0.0, 1.0);
    return math.max(tokenScore, levScore);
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
      final targets = _resolveLookupTargets(
        title: track.title,
        artist: track.artist,
        album: track.album,
      );

      for (final t in targets) {
        final exactRaw = await _tryLrclibGet(
          title: t.title,
          artist: t.artist,
          album: t.album,
          targetSec: targetSec,
        );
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

        final searchRaw = await _tryLrclibSearch(
          title: t.title,
          artist: t.artist,
          targetSec: targetSec,
        );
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
    final targets = _resolveLookupTargets(
      title: track.title,
      artist: track.artist,
      album: track.album,
    );

    for (final t in targets) {
      final exactRaw = await _tryLrclibGet(
        title: t.title,
        artist: t.artist,
        album: t.album,
        targetSec: targetSec,
        syncedOnly: true,
      );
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

      final searchRaw = await _tryLrclibSearch(
        title: t.title,
        artist: t.artist,
        targetSec: targetSec,
        syncedOnly: true,
      );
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
    }

    return null;
  }

  Future<String?> _tryLrclibGet({
    required String title,
    required String artist,
    required String album,
    double? targetSec,
    bool syncedOnly = false,
  }) async {
    try {
      final queryParams = <String, String>{
        'track_name': title,
        if (artist.isNotEmpty && artist.toLowerCase() != 'unknown artist')
          'artist_name': artist,
        if (album.isNotEmpty) 'album_name': album,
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
          hitTitle.isEmpty || _isVariantCompatible(title, hitTitle);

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

  Future<List<Map<String, dynamic>>?> _queryLrclibSearch(
    Map<String, String> queryParams,
  ) async {
    try {
      final uri = Uri.https('lrclib.net', '/api/search', queryParams);
      final resp = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;

      final decoded = jsonDecode(resp.body);
      if (decoded is! List<dynamic>) return null;
      return decoded.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    }
  }

  Future<String?> _tryLrclibSearch({
    required String title,
    required String artist,
    double? targetSec,
    bool syncedOnly = false,
  }) async {
    final cleanTitle = title.trim();
    final cleanArtist =
        artist.trim().toLowerCase() == 'unknown artist' ? '' : artist.trim();
    if (cleanTitle.isEmpty && cleanArtist.isEmpty) return null;

    // Attempt 1: combined track_name (+ artist_name when known).
    final combinedResults = await _queryLrclibSearch({
      'track_name': cleanTitle,
      if (cleanArtist.isNotEmpty) 'artist_name': cleanArtist,
    });
    if (combinedResults != null && combinedResults.isNotEmpty) {
      String? bestSynced;
      double bestSyncedDiff = double.infinity;
      String? bestPlain;

      for (final map in combinedResults) {
        final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
        final plain = (map['plainLyrics'] as String?)?.trim() ?? '';
        final hitTitle = (map['trackName'] as String?) ?? '';
        final dur = (map['duration'] as num?)?.toDouble();
        final diff =
            (targetSec != null && dur != null) ? (dur - targetSec).abs() : 0.0;
        final variantOk =
            hitTitle.isEmpty || _isVariantCompatible(cleanTitle, hitTitle);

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
      final combinedPick = bestSynced ?? (syncedOnly ? null : bestPlain);
      if (combinedPick != null) return combinedPick;
    }

    // Attempt 2: title-only fallback (recovers from wrong/mismatched artist tag).
    if (cleanArtist.isNotEmpty && cleanTitle.isNotEmpty) {
      final titleOnlyResults =
          await _queryLrclibSearch({'track_name': cleanTitle});
      if (titleOnlyResults != null && titleOnlyResults.isNotEmpty) {
        String? bestSynced;
        double bestSyncedDiff = double.infinity;
        String? bestPlain;
        double bestPlainDiff = double.infinity;

        final normLocalTitle = _normalizeForMatch(cleanTitle);
        for (final map in titleOnlyResults) {
          final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
          final plain = (map['plainLyrics'] as String?)?.trim() ?? '';
          final hitTitle = (map['trackName'] as String?) ?? '';
          final dur = (map['duration'] as num?)?.toDouble();
          final diff = (targetSec != null && dur != null)
              ? (dur - targetSec).abs()
              : double.infinity;
          final variantOk =
              hitTitle.isEmpty || _isVariantCompatible(cleanTitle, hitTitle);
          if (!variantOk) continue;
          if (_stringSimilarity(cleanTitle, hitTitle) < 0.75) continue;

          final exactTitle = normLocalTitle.isNotEmpty &&
              normLocalTitle == _normalizeForMatch(hitTitle);
          final syncedDurOk =
              targetSec != null ? (dur != null && diff <= 3.0) : exactTitle;
          final plainDurOk =
              targetSec != null ? (dur != null && diff <= 5.0) : exactTitle;

          if (synced.isNotEmpty && syncedDurOk) {
            final rankDiff = targetSec != null ? diff : 0.0;
            if (rankDiff < bestSyncedDiff) {
              bestSyncedDiff = rankDiff;
              bestSynced = synced;
            }
          } else if (!syncedOnly && plain.isNotEmpty && plainDurOk) {
            final rankDiff = targetSec != null ? diff : 0.0;
            if (rankDiff < bestPlainDiff) {
              bestPlainDiff = rankDiff;
              bestPlain = plain;
            }
          }
        }
        final titlePick = bestSynced ?? (syncedOnly ? null : bestPlain);
        if (titlePick != null) return titlePick;
      }

      // Attempt 3: artist-only fallback via `q` (LRCLIB rejects artist_name-only).
      // Recovers from title typos while guarding against unrelated songs by the same artist.
      final artistOnlyResults = await _queryLrclibSearch({'q': cleanArtist});
      if (artistOnlyResults != null && artistOnlyResults.isNotEmpty) {
        String? bestSynced;
        double bestSyncedDiff = double.infinity;
        String? bestPlain;
        double bestPlainDiff = double.infinity;

        for (final map in artistOnlyResults) {
          final synced = (map['syncedLyrics'] as String?)?.trim() ?? '';
          final plain = (map['plainLyrics'] as String?)?.trim() ?? '';
          final hitTitle = (map['trackName'] as String?) ?? '';
          final hitArtist = (map['artistName'] as String?) ?? '';
          final dur = (map['duration'] as num?)?.toDouble();
          final diff = (targetSec != null && dur != null)
              ? (dur - targetSec).abs()
              : double.infinity;
          final variantOk =
              hitTitle.isEmpty || _isVariantCompatible(cleanTitle, hitTitle);
          if (!variantOk) continue;
          if (_stringSimilarity(cleanArtist, hitArtist) < 0.60) continue;
          if (_stringSimilarity(cleanTitle, hitTitle) < 0.65) continue;

          final syncedDurOk =
              targetSec == null || (dur != null && diff <= 3.0);
          final plainDurOk =
              targetSec == null || (dur != null && diff <= 5.0);

          if (synced.isNotEmpty && syncedDurOk) {
            final rankDiff = targetSec != null ? diff : 0.0;
            if (rankDiff < bestSyncedDiff) {
              bestSyncedDiff = rankDiff;
              bestSynced = synced;
            }
          } else if (!syncedOnly && plain.isNotEmpty && plainDurOk) {
            final rankDiff = targetSec != null ? diff : 0.0;
            if (rankDiff < bestPlainDiff) {
              bestPlainDiff = rankDiff;
              bestPlain = plain;
            }
          }
        }
        return bestSynced ?? (syncedOnly ? null : bestPlain);
      }
    }

    return null;
  }

  /// Searches LRCLIB interactively using editable [title], [artist], and [album] inputs,
  /// falling back to title-only and artist-only (`q`) queries when combined searches return
  /// no usable results, and returning sorted candidates (synced first) or an error message.
  Future<LyricsSearchResult> searchOnlineCandidates({
    required String title,
    String artist = '',
    String album = '',
    int? targetDurationMs,
  }) async {
    final cleanTitle = title.trim();
    final rawArtist = artist.trim();
    final cleanArtist =
        rawArtist.toLowerCase() == 'unknown artist' ? '' : rawArtist;
    final cleanAlbum = album.trim();

    if (cleanTitle.isEmpty && cleanArtist.isEmpty) {
      return const LyricsSearchResult(
        error: 'Enter at least a song title or artist name to search.',
      );
    }

    // Note: LRCLIB /api/search requires at least `track_name` or `q` (artist_name-only returns HTTP 400).
    final attempts = <({Map<String, String> params, String? notice})>[];
    final seenKeys = <String>{};

    void addAttempt(Map<String, String> params, {String? notice}) {
      if (params.isEmpty) return;
      final keys = params.keys.toList()..sort();
      final sig = keys.map((k) => '$k=${params[k]!.toLowerCase()}').join('&');
      if (seenKeys.add(sig)) {
        attempts.add((params: params, notice: notice));
      }
    }

    final split = TrackMetadataParser.splitArtistAndTitleFromTitle(cleanTitle);
    final isSampler = cleanArtist.isEmpty ||
        TrackMetadataParser.isGenericSamplerArtist(cleanArtist) ||
        TrackMetadataParser.isGenericCompilationAlbum(cleanAlbum);

    if (split != null && isSampler) {
      final splitNotice =
          'Matched "${split.artist} — ${split.title}" extracted from the title.';
      addAttempt(
        {'track_name': split.title, 'artist_name': split.artist},
        notice: splitNotice,
      );
      addAttempt(
        {'q': '${split.artist} ${split.title}'},
        notice: splitNotice,
      );
    }

    if (cleanTitle.isNotEmpty && cleanArtist.isNotEmpty) {
      if (cleanAlbum.isNotEmpty) {
        addAttempt({
          'track_name': cleanTitle,
          'artist_name': cleanArtist,
          'album_name': cleanAlbum,
        });
      }
      addAttempt({
        'track_name': cleanTitle,
        'artist_name': cleanArtist,
      });
      addAttempt({'q': '$cleanArtist $cleanTitle'});

      if (split != null && !isSampler) {
        final splitNotice =
            'Matched "${split.artist} — ${split.title}" extracted from the title.';
        addAttempt(
          {'track_name': split.title, 'artist_name': split.artist},
          notice: splitNotice,
        );
        addAttempt(
          {'q': '${split.artist} ${split.title}'},
          notice: splitNotice,
        );
      }

      final titleNotice =
          'No combined match — showing title-only results for "$cleanTitle".';
      addAttempt({'track_name': cleanTitle}, notice: titleNotice);
      addAttempt({'q': cleanTitle}, notice: titleNotice);

      final artistNotice =
          'No combined or title match — showing artist-only results for "$cleanArtist".';
      addAttempt({'q': cleanArtist}, notice: artistNotice);
    } else if (cleanTitle.isNotEmpty) {
      if (cleanAlbum.isNotEmpty) {
        addAttempt({
          'track_name': cleanTitle,
          'album_name': cleanAlbum,
        });
      }
      addAttempt({'track_name': cleanTitle});
      addAttempt({'q': cleanTitle});
    } else {
      addAttempt({'q': cleanArtist});
    }

    final candidates = <LyricsCandidate>[];
    String? matchedNotice;

    for (final attempt in attempts) {
      final uri = Uri.https('lrclib.net', '/api/search', attempt.params);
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

      final List<dynamic> rawResults;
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

      candidates.clear();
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

      if (candidates.isNotEmpty) {
        matchedNotice = attempt.notice;
        break;
      }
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

    return LyricsSearchResult(
      candidates: candidates,
      notice: matchedNotice,
    );
  }
}
