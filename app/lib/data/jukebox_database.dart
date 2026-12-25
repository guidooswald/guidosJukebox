import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/models/lyrics_data.dart';
import '../core/models/party_curation.dart';
import '../core/models/queue_entry.dart';
import '../core/models/track.dart';
import '../core/models/track_analysis.dart';
import '../domain/duplicate_finder.dart';
import 'audio_file_validator.dart';

/// Paginated library query result with total match count and continuation flag.
class LibrarySearchPage {
  const LibrarySearchPage({
    required this.tracks,
    required this.hasMore,
    required this.totalCount,
  });

  final List<Track> tracks;
  final bool hasMore;
  final int totalCount;
}

/// Snapshot of SQLite library, cache, format, and disk-usage statistics.
class DatabaseStats {
  const DatabaseStats({
    required this.dbFilePath,
    required this.dbSizeBytes,
    required this.trackCount,
    required this.ftsCount,
    required this.lyricsCacheCount,
    required this.playHistoryCount,
    required this.trackAnalysisCount,
    required this.tracksWithArtworkCount,
    required this.artworkCacheFiles,
    required this.artworkCacheBytes,
    required this.formatBreakdown,
    required this.indexedFolders,
  });

  final String? dbFilePath;
  final int dbSizeBytes;
  final int trackCount;
  final int ftsCount;
  final int lyricsCacheCount;
  final int playHistoryCount;
  final int trackAnalysisCount;
  final int tracksWithArtworkCount;
  final int artworkCacheFiles;
  final int artworkCacheBytes;
  final Map<String, int> formatBreakdown;
  final List<String> indexedFolders;
}

/// Local SQLite + FTS5 persistence repository for tracks, lyrics, history, and settings.
class JukeboxDatabase {
  JukeboxDatabase._(this._db, {this.dbPath});

  final Database _db;
  final String? dbPath;

  /// Opens (or creates) the database at [dbPath] and initializes schema.
  static Future<JukeboxDatabase> open(String dbPath) async {
    final file = File(dbPath);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final db = sqlite3.open(dbPath);
    final instance = JukeboxDatabase._(db, dbPath: p.normalize(dbPath));
    instance._migrate();
    return instance;
  }

  /// Opens an in-memory database (ideal for unit tests).
  factory JukeboxDatabase.inMemory() {
    final db = sqlite3.openInMemory();
    final instance = JukeboxDatabase._(db);
    instance._migrate();
    return instance;
  }

  void _migrate() {
    _db.execute('PRAGMA journal_mode = WAL;');
    _db.execute('PRAGMA foreign_keys = ON;');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS tracks (
        id TEXT PRIMARY KEY,
        file_path TEXT NOT NULL UNIQUE,
        title TEXT NOT NULL,
        artist TEXT NOT NULL,
        album TEXT NOT NULL,
        genre TEXT NOT NULL,
        duration_ms INTEGER NOT NULL,
        artwork_path TEXT,
        embedded_lyrics TEXT,
        replay_gain_db REAL NOT NULL DEFAULT 0.0,
        fade_in_cue_ms INTEGER NOT NULL DEFAULT 0,
        fade_out_cue_ms INTEGER,
        source_type TEXT NOT NULL DEFAULT 'local',
        file_mtime_ms INTEGER NOT NULL DEFAULT 0,
        added_at_ms INTEGER NOT NULL
      );
    ''');

    _db.execute('''
      CREATE VIRTUAL TABLE IF NOT EXISTS tracks_fts USING fts5(
        track_id UNINDEXED,
        title,
        artist,
        album,
        genre
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS lyrics_cache (
        track_id TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        is_synced INTEGER NOT NULL,
        lines_json TEXT NOT NULL,
        plain_text TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS play_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        track_id TEXT NOT NULL,
        guest_name TEXT NOT NULL,
        started_at_ms INTEGER NOT NULL,
        was_skipped INTEGER NOT NULL DEFAULT 0
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS track_analysis (
        track_id TEXT PRIMARY KEY,
        file_mtime_ms INTEGER NOT NULL,
        duration_ms INTEGER NOT NULL,
        bin_duration_ms INTEGER NOT NULL,
        bpm REAL NOT NULL,
        beat_start_ms INTEGER NOT NULL,
        beat_end_ms INTEGER NOT NULL,
        bass_bins BLOB NOT NULL,
        vocal_bins BLOB NOT NULL,
        instrument_bins BLOB NOT NULL,
        rms_db_bins BLOB NOT NULL DEFAULT X'',
        integrated_lufs REAL,
        beats_json TEXT NOT NULL
      );
    ''');

    try {
      _db.execute(
        "ALTER TABLE track_analysis ADD COLUMN rms_db_bins BLOB NOT NULL DEFAULT X'';",
      );
    } catch (_) {
      // Column already exists on newer databases.
    }
    try {
      _db.execute(
        'ALTER TABLE track_analysis ADD COLUMN integrated_lufs REAL;',
      );
    } catch (_) {
      // Column already exists on newer databases.
    }

    final verRes = _db.select(
      "SELECT value FROM app_settings WHERE key = 'analysis_version' LIMIT 1;",
    );
    if (verRes.isEmpty || verRes.first['value'] != '3') {
      _db.execute('DELETE FROM track_analysis;');
      _db.execute('''
        INSERT INTO app_settings (key, value) VALUES ('analysis_version', '3')
        ON CONFLICT(key) DO UPDATE SET value = '3';
      ''');
    }

    _db.execute('''
      CREATE TABLE IF NOT EXISTS track_duplicates (
        track_id TEXT PRIMARY KEY,
        group_key TEXT NOT NULL,
        is_primary INTEGER NOT NULL DEFAULT 1,
        is_manual_override INTEGER NOT NULL DEFAULT 0,
        file_size_bytes INTEGER NOT NULL DEFAULT 0,
        bitrate_kbps INTEGER NOT NULL DEFAULT 0,
        quality_score REAL NOT NULL DEFAULT 0.0
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_track_duplicates_group ON track_duplicates(group_key);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_track_duplicates_primary ON track_duplicates(is_primary);',
    );

    _db.execute('''
      CREATE TABLE IF NOT EXISTS session_queue (
        position INTEGER PRIMARY KEY,
        entry_id TEXT NOT NULL,
        track_id TEXT NOT NULL,
        guest_id TEXT NOT NULL,
        guest_name TEXT NOT NULL,
        round_index INTEGER NOT NULL,
        vote_score INTEGER NOT NULL DEFAULT 0,
        voter_ids_json TEXT NOT NULL DEFAULT '[]',
        created_at_ms INTEGER NOT NULL,
        dedication TEXT
      );
    ''');
    try {
      _db.execute('ALTER TABLE session_queue ADD COLUMN dedication TEXT;');
    } catch (_) {
      // Column already exists on newer databases.
    }

    _db.execute('''
      CREATE TABLE IF NOT EXISTS party_photos (
        id TEXT PRIMARY KEY,
        file_path TEXT NOT NULL,
        caption TEXT NOT NULL DEFAULT '',
        guest_id TEXT NOT NULL,
        guest_name TEXT NOT NULL,
        approved INTEGER NOT NULL DEFAULT 1,
        created_at_ms INTEGER NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS party_moods (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        genres_json TEXT NOT NULL DEFAULT '[]',
        folders_json TEXT NOT NULL DEFAULT '[]',
        created_at_ms INTEGER NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS exclusions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        rule_type TEXT NOT NULL,
        rule_value TEXT NOT NULL,
        scope TEXT NOT NULL DEFAULT 'both',
        label TEXT NOT NULL DEFAULT '',
        created_at_ms INTEGER NOT NULL,
        UNIQUE(rule_type, rule_value)
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS song_wishlist (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        query TEXT NOT NULL,
        guest_id TEXT NOT NULL,
        guest_name TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        error_message TEXT,
        resolved_track_id TEXT,
        created_at_ms INTEGER NOT NULL
      );
    ''');
  }

  void upsertTrack(Track track) => upsertTracks([track]);

  void upsertTracks(List<Track> tracks) {
    if (tracks.isEmpty) return;
    _db.execute('BEGIN TRANSACTION;');
    try {
      final stmtTrack = _db.prepare('''
        INSERT INTO tracks (
          id, file_path, title, artist, album, genre, duration_ms,
          artwork_path, embedded_lyrics, replay_gain_db, fade_in_cue_ms,
          fade_out_cue_ms, source_type, file_mtime_ms, added_at_ms
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(file_path) DO UPDATE SET
          title = excluded.title,
          artist = excluded.artist,
          album = excluded.album,
          genre = excluded.genre,
          duration_ms = excluded.duration_ms,
          artwork_path = COALESCE(excluded.artwork_path, tracks.artwork_path),
          embedded_lyrics = COALESCE(excluded.embedded_lyrics, tracks.embedded_lyrics),
          replay_gain_db = excluded.replay_gain_db,
          fade_in_cue_ms = excluded.fade_in_cue_ms,
          fade_out_cue_ms = excluded.fade_out_cue_ms,
          file_mtime_ms = excluded.file_mtime_ms;
      ''');

      final stmtDeleteFts =
          _db.prepare('DELETE FROM tracks_fts WHERE track_id = ?;');
      final stmtInsertFts = _db.prepare('''
        INSERT INTO tracks_fts (track_id, title, artist, album, genre)
        VALUES (?, ?, ?, ?, ?);
      ''');
      final stmtLookupId =
          _db.prepare('SELECT id FROM tracks WHERE file_path = ? LIMIT 1;');

      for (final track in tracks) {
        stmtTrack.execute([
          track.id,
          track.filePath,
          track.title,
          track.artist,
          track.album,
          track.genre,
          track.durationMs,
          track.artworkPath,
          track.embeddedLyrics,
          track.replayGainDb,
          track.fadeInCueMs,
          track.fadeOutCueMs,
          track.sourceType.name,
          track.fileMtimeMs,
          track.addedAtMs,
        ]);

        final idResult = stmtLookupId.select([track.filePath]);
        final effectiveId =
            idResult.isNotEmpty ? idResult.first['id'] as String : track.id;

        stmtDeleteFts.execute([effectiveId]);
        stmtInsertFts.execute([
          effectiveId,
          track.title,
          track.artist,
          track.album,
          track.genre,
        ]);
      }

      stmtTrack.close();
      stmtDeleteFts.close();
      stmtInsertFts.close();
      stmtLookupId.close();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  int countTracks() {
    final res = _db.select('SELECT COUNT(*) AS cnt FROM tracks;');
    return (res.first['cnt'] as int?) ?? 0;
  }

  Track? getTrackById(String id) {
    final res = _db.select('SELECT * FROM tracks WHERE id = ? LIMIT 1;', [id]);
    if (res.isEmpty) return null;
    return _rowToTrack(res.first);
  }

  Track? getTrackByPath(String filePath) {
    final res = _db.select(
      'SELECT * FROM tracks WHERE file_path = ? LIMIT 1;',
      [p.normalize(filePath)],
    );
    if (res.isEmpty) return null;
    return _rowToTrack(res.first);
  }

  void _appendExclusionSql(
    List<ExclusionRule> exclusions,
    List<String> clauses,
    List<Object?> params,
  ) {
    if (exclusions.isEmpty) return;
    final excludedTrackIds = <String>[];
    final excludedGenres = <String>[];
    final excludedFolders = <String>[];
    for (final rule in exclusions) {
      final v = rule.value.trim();
      if (v.isEmpty) continue;
      switch (rule.type) {
        case ExclusionRuleType.track:
          excludedTrackIds.add(v);
        case ExclusionRuleType.genre:
          excludedGenres.add(v);
        case ExclusionRuleType.folder:
          excludedFolders.add(v);
      }
    }
    if (excludedTrackIds.isNotEmpty) {
      final ph = List<String>.filled(excludedTrackIds.length, '?').join(', ');
      clauses.add('t.id NOT IN ($ph)');
      params.addAll(excludedTrackIds);
    }
    for (final g in excludedGenres) {
      clauses.add('LOWER(TRIM(t.genre)) != LOWER(?)');
      params.add(g);
    }
    for (final f in excludedFolders) {
      final normDir = p.normalize(f);
      final sep = normDir.endsWith(r'\') || normDir.endsWith('/') ? '' : r'\';
      final fwd = normDir.replaceAll(r'\', '/');
      final fwdSep = fwd.endsWith('/') ? '' : '/';
      clauses.add(
        'NOT (LOWER(t.file_path) LIKE LOWER(?) OR LOWER(t.file_path) LIKE LOWER(?))',
      );
      params.add('$normDir$sep%');
      params.add('$fwd$fwdSep%');
    }
  }

  List<Track> getAllTracks({
    String? genre,
    String? artist,
    String? album,
    String? directory,
    int limit = 2000,
    int offset = 0,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final whereClauses = <String>[];
    final params = <Object?>[];

    if (genre != null && genre.trim().isNotEmpty) {
      whereClauses.add('LOWER(TRIM(t.genre)) = LOWER(?)');
      params.add(genre.trim());
    }
    if (artist != null && artist.trim().isNotEmpty) {
      whereClauses.add('LOWER(TRIM(t.artist)) = LOWER(?)');
      params.add(artist.trim());
    }
    if (album != null && album.trim().isNotEmpty) {
      whereClauses.add('LOWER(TRIM(t.album)) = LOWER(?)');
      params.add(album.trim());
    }
    if (directory != null && directory.trim().isNotEmpty) {
      final normDir = p.normalize(directory.trim());
      final sep = normDir.endsWith(r'\') || normDir.endsWith('/') ? '' : r'\';
      final fwd = normDir.replaceAll(r'\', '/');
      final fwdSep = fwd.endsWith('/') ? '' : '/';
      whereClauses.add(
        '(LOWER(t.file_path) LIKE LOWER(?) OR LOWER(t.file_path) LIKE LOWER(?))',
      );
      params.add('$normDir$sep%');
      params.add('$fwd$fwdSep%');
    }
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    if (excludeHiddenDuplicates) {
      whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, whereClauses, params);

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    params.add(limit);
    params.add(offset < 0 ? 0 : offset);

    final res = _db.select(
      'SELECT t.* FROM tracks t $joinSql $whereSql ORDER BY t.artist COLLATE NOCASE ASC, t.title COLLATE NOCASE ASC LIMIT ? OFFSET ?;',
      params,
    );
    return res.map(_rowToTrack).toList();
  }

  /// Returns candidate tracks belonging to ANY genre or folder configured in [mood].
  List<Track> getTracksForMood(
    PartyMood mood, {
    int limit = 10000,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final moodGenres = mood.genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toList();
    final moodFolders = mood.folders
        .map((f) => f.trim())
        .where((f) => f.isNotEmpty)
        .toList();
    if (moodGenres.isEmpty && moodFolders.isEmpty) {
      return getAllTracks(
        limit: limit,
        excludeHiddenDuplicates: excludeHiddenDuplicates,
        exclusions: exclusions,
      );
    }

    final orParts = <String>[];
    final params = <Object?>[];
    for (final g in moodGenres) {
      orParts.add('LOWER(TRIM(t.genre)) = LOWER(?)');
      params.add(g);
    }
    for (final f in moodFolders) {
      final normDir = p.normalize(f);
      final sep = normDir.endsWith(r'\') || normDir.endsWith('/') ? '' : r'\';
      final fwd = normDir.replaceAll(r'\', '/');
      final fwdSep = fwd.endsWith('/') ? '' : '/';
      orParts.add(
        '(LOWER(t.file_path) LIKE LOWER(?) OR LOWER(t.file_path) LIKE LOWER(?))',
      );
      params.add('$normDir$sep%');
      params.add('$fwd$fwdSep%');
    }

    final whereClauses = <String>['(${orParts.join(' OR ')})'];
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    if (excludeHiddenDuplicates) {
      whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, whereClauses, params);
    params.add(limit);

    final res = _db.select(
      'SELECT t.* FROM tracks t $joinSql WHERE ${whereClauses.join(' AND ')} LIMIT ?;',
      params,
    );
    return res.map(_rowToTrack).toList();
  }

  List<({String genre, int count})> getGenreCounts({
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    final whereClauses = <String>["TRIM(t.genre) != ''"];
    final params = <Object?>[];
    if (excludeHiddenDuplicates) {
      whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, whereClauses, params);
    final res = _db.select('''
      SELECT TRIM(t.genre) AS g, COUNT(*) AS cnt
      FROM tracks t
      $joinSql
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY LOWER(TRIM(t.genre))
      ORDER BY cnt DESC, g COLLATE NOCASE ASC;
    ''', params);
    return res
        .map((r) => (genre: r['g'] as String, count: r['cnt'] as int))
        .toList();
  }

  List<({String directory, int count})> getDirectoryCounts() {
    final res = _db.select('SELECT file_path FROM tracks;');
    final counts = <String, ({String label, int count})>{};
    for (final row in res) {
      final dir = p.normalize(p.dirname(row['file_path'] as String));
      final key = Platform.isWindows ? dir.toLowerCase() : dir;
      final existing = counts[key];
      if (existing == null) {
        counts[key] = (label: dir, count: 1);
      } else {
        counts[key] = (label: existing.label, count: existing.count + 1);
      }
    }
    final list = counts.values
        .map((e) => (directory: e.label, count: e.count))
        .toList()
      ..sort(
        (a, b) => a.directory.toLowerCase().compareTo(b.directory.toLowerCase()),
      );
    return list;
  }

  List<Track> searchTracks(
    String query, {
    String? genre,
    String? artist,
    String? album,
    String? directory,
    int limit = 120,
    int offset = 0,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final cleaned = query.trim();
    if (cleaned.isEmpty) {
      return getAllTracks(
        genre: genre,
        artist: artist,
        album: album,
        directory: directory,
        limit: limit,
        offset: offset,
        excludeHiddenDuplicates: excludeHiddenDuplicates,
        exclusions: exclusions,
      );
    }

    final tokens = cleaned
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'[^\p{L}\p{N}_-]', unicode: true), ''))
        .where((t) => t.isNotEmpty)
        .toList();

    if (tokens.isEmpty) {
      return getAllTracks(
        genre: genre,
        artist: artist,
        album: album,
        directory: directory,
        limit: limit,
        offset: offset,
        excludeHiddenDuplicates: excludeHiddenDuplicates,
        exclusions: exclusions,
      );
    }

    final extraClauses = <String>[];
    final extraParams = <Object?>[];
    if (genre != null && genre.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.genre)) = LOWER(?)');
      extraParams.add(genre.trim());
    }
    if (artist != null && artist.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.artist)) = LOWER(?)');
      extraParams.add(artist.trim());
    }
    if (album != null && album.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.album)) = LOWER(?)');
      extraParams.add(album.trim());
    }
    if (directory != null && directory.trim().isNotEmpty) {
      final normDir = p.normalize(directory.trim());
      final sep = normDir.endsWith(r'\') || normDir.endsWith('/') ? '' : r'\';
      final fwd = normDir.replaceAll(r'\', '/');
      final fwdSep = fwd.endsWith('/') ? '' : '/';
      extraClauses.add(
        '(LOWER(t.file_path) LIKE LOWER(?) OR LOWER(t.file_path) LIKE LOWER(?))',
      );
      extraParams.add('$normDir$sep%');
      extraParams.add('$fwd$fwdSep%');
    }
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    if (excludeHiddenDuplicates) {
      extraClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, extraClauses, extraParams);
    final extraSql =
        extraClauses.isEmpty ? '' : 'AND ${extraClauses.join(' AND ')}';
    final safeOffset = offset < 0 ? 0 : offset;

    final ftsQuery = tokens.map((t) => '$t*').join(' ');
    try {
      final res = _db.select('''
        SELECT t.*
        FROM tracks_fts f
        JOIN tracks t ON t.id = f.track_id
        $joinSql
        WHERE tracks_fts MATCH ? $extraSql
        ORDER BY bm25(tracks_fts), t.artist COLLATE NOCASE ASC
        LIMIT ? OFFSET ?;
      ''', [ftsQuery, ...extraParams, limit, safeOffset]);
      return res.map(_rowToTrack).toList();
    } catch (_) {
      final likePattern = '%$cleaned%';
      final res = _db.select('''
        SELECT t.* FROM tracks t
        $joinSql
        WHERE (t.title LIKE ? OR t.artist LIKE ? OR t.album LIKE ? OR t.genre LIKE ?) $extraSql
        ORDER BY t.artist COLLATE NOCASE ASC, t.title COLLATE NOCASE ASC
        LIMIT ? OFFSET ?;
      ''', [
        likePattern,
        likePattern,
        likePattern,
        likePattern,
        ...extraParams,
        limit,
        safeOffset,
      ]);
      return res.map(_rowToTrack).toList();
    }
  }

  /// Counts total tracks matching [query] and optional filters.
  int countSearchTracks(
    String query, {
    String? genre,
    String? artist,
    String? album,
    String? directory,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final cleaned = query.trim();
    final extraClauses = <String>[];
    final extraParams = <Object?>[];
    if (genre != null && genre.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.genre)) = LOWER(?)');
      extraParams.add(genre.trim());
    }
    if (artist != null && artist.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.artist)) = LOWER(?)');
      extraParams.add(artist.trim());
    }
    if (album != null && album.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.album)) = LOWER(?)');
      extraParams.add(album.trim());
    }
    if (directory != null && directory.trim().isNotEmpty) {
      final normDir = p.normalize(directory.trim());
      final sep = normDir.endsWith(r'\') || normDir.endsWith('/') ? '' : r'\';
      final fwd = normDir.replaceAll(r'\', '/');
      final fwdSep = fwd.endsWith('/') ? '' : '/';
      extraClauses.add(
        '(LOWER(t.file_path) LIKE LOWER(?) OR LOWER(t.file_path) LIKE LOWER(?))',
      );
      extraParams.add('$normDir$sep%');
      extraParams.add('$fwd$fwdSep%');
    }
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    if (excludeHiddenDuplicates) {
      extraClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, extraClauses, extraParams);

    final tokens = cleaned.isEmpty
        ? const <String>[]
        : cleaned
            .split(RegExp(r'\s+'))
            .map(
              (t) => t.replaceAll(RegExp(r'[^\p{L}\p{N}_-]', unicode: true), ''),
            )
            .where((t) => t.isNotEmpty)
            .toList();

    if (tokens.isEmpty) {
      final whereSql =
          extraClauses.isEmpty ? '' : 'WHERE ${extraClauses.join(' AND ')}';
      final res = _db.select(
        'SELECT COUNT(*) AS cnt FROM tracks t $joinSql $whereSql;',
        extraParams,
      );
      return (res.first['cnt'] as int?) ?? 0;
    }

    final extraSql =
        extraClauses.isEmpty ? '' : 'AND ${extraClauses.join(' AND ')}';
    final ftsQuery = tokens.map((t) => '$t*').join(' ');
    try {
      final res = _db.select('''
        SELECT COUNT(*) AS cnt
        FROM tracks_fts f
        JOIN tracks t ON t.id = f.track_id
        $joinSql
        WHERE tracks_fts MATCH ? $extraSql;
      ''', [ftsQuery, ...extraParams]);
      return (res.first['cnt'] as int?) ?? 0;
    } catch (_) {
      final likePattern = '%$cleaned%';
      final res = _db.select('''
        SELECT COUNT(*) AS cnt
        FROM tracks t
        $joinSql
        WHERE (t.title LIKE ? OR t.artist LIKE ? OR t.album LIKE ? OR t.genre LIKE ?) $extraSql;
      ''', [likePattern, likePattern, likePattern, likePattern, ...extraParams]);
      return (res.first['cnt'] as int?) ?? 0;
    }
  }

  /// Paginated search helper returning matching tracks, continuation flag, and total count.
  LibrarySearchPage searchTracksPage(
    String query, {
    String? genre,
    String? artist,
    String? album,
    String? directory,
    int limit = 200,
    int offset = 0,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final safeLimit = limit < 1 ? 1 : limit;
    final safeOffset = offset < 0 ? 0 : offset;
    final raw = searchTracks(
      query,
      genre: genre,
      artist: artist,
      album: album,
      directory: directory,
      limit: safeLimit + 1,
      offset: safeOffset,
      excludeHiddenDuplicates: excludeHiddenDuplicates,
      exclusions: exclusions,
    );
    final hasMore = raw.length > safeLimit;
    final tracks = hasMore ? raw.sublist(0, safeLimit) : raw;
    final total = countSearchTracks(
      query,
      genre: genre,
      artist: artist,
      album: album,
      directory: directory,
      excludeHiddenDuplicates: excludeHiddenDuplicates,
      exclusions: exclusions,
    );
    return LibrarySearchPage(
      tracks: tracks,
      hasMore: hasMore,
      totalCount: total,
    );
  }

  /// Returns random eligible tracks for "Surprise Me" discovery.
  List<Track> getRandomTracks({
    int limit = 25,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final whereClauses = <String>[];
    final params = <Object?>[];
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    if (excludeHiddenDuplicates) {
      whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, whereClauses, params);
    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    params.add(limit.clamp(1, 100));
    final res = _db.select(
      'SELECT t.* FROM tracks t $joinSql $whereSql ORDER BY RANDOM() LIMIT ?;',
      params,
    );
    return res.map(_rowToTrack).toList();
  }

  /// Returns the most recently added tracks for guest discovery.
  LibrarySearchPage getRecentlyAddedTracksPage({
    int limit = 80,
    int offset = 0,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final safeLimit = limit.clamp(1, 200);
    final safeOffset = offset < 0 ? 0 : offset;
    final whereClauses = <String>[];
    final params = <Object?>[];
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';
    if (excludeHiddenDuplicates) {
      whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    _appendExclusionSql(exclusions, whereClauses, params);
    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

    final raw = _db.select(
      'SELECT t.* FROM tracks t $joinSql $whereSql ORDER BY t.added_at_ms DESC, t.title COLLATE NOCASE ASC LIMIT ? OFFSET ?;',
      [...params, safeLimit + 1, safeOffset],
    ).map(_rowToTrack).toList();
    final hasMore = raw.length > safeLimit;
    final tracks = hasMore ? raw.sublist(0, safeLimit) : raw;
    final total = (_db.select(
      'SELECT COUNT(*) AS cnt FROM tracks t $joinSql $whereSql;',
      params,
    ).first['cnt'] as int?) ??
        tracks.length;
    return LibrarySearchPage(
      tracks: tracks,
      hasMore: hasMore,
      totalCount: total,
    );
  }

  /// Groups tracks by `artist`, `album`, or `folder` for Guest Web UI discovery browsing.
  List<({String name, int count})> getBrowseGroups({
    required String by,
    String query = '',
    int limit = 80,
    bool excludeHiddenDuplicates = false,
    List<ExclusionRule> exclusions = const [],
  }) {
    final cleanQ = query.trim().toLowerCase();
    final safeLimit = limit.clamp(1, 200);
    final joinSql = excludeHiddenDuplicates
        ? 'LEFT JOIN track_duplicates td ON td.track_id = t.id'
        : '';

    if (by == 'folder') {
      final whereClauses = <String>[];
      final params = <Object?>[];
      if (excludeHiddenDuplicates) {
        whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
      }
      _appendExclusionSql(exclusions, whereClauses, params);
      final whereSql =
          whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
      final res = _db.select(
        'SELECT t.file_path FROM tracks t $joinSql $whereSql;',
        params,
      );
      final counts = <String, ({String label, int count})>{};
      for (final row in res) {
        final dir = p.normalize(p.dirname(row['file_path'] as String));
        if (cleanQ.isNotEmpty && !dir.toLowerCase().contains(cleanQ)) continue;
        final key = Platform.isWindows ? dir.toLowerCase() : dir;
        final existing = counts[key];
        if (existing == null) {
          counts[key] = (label: dir, count: 1);
        } else {
          counts[key] = (label: existing.label, count: existing.count + 1);
        }
      }
      final list = counts.values
          .map((e) => (name: e.label, count: e.count))
          .toList()
        ..sort((a, b) {
          final byCnt = b.count.compareTo(a.count);
          return byCnt != 0
              ? byCnt
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      return list.take(safeLimit).toList();
    }

    final col = by == 'album' ? 't.album' : 't.artist';
    final whereClauses = <String>["TRIM($col) != ''"];
    final params = <Object?>[];
    if (excludeHiddenDuplicates) {
      whereClauses.add('(td.is_primary IS NULL OR td.is_primary = 1)');
    }
    if (cleanQ.isNotEmpty) {
      whereClauses.add('LOWER($col) LIKE LOWER(?)');
      params.add('%$cleanQ%');
    }
    _appendExclusionSql(exclusions, whereClauses, params);
    final res = _db.select('''
      SELECT TRIM($col) AS g, COUNT(*) AS cnt
      FROM tracks t
      $joinSql
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY LOWER(TRIM($col))
      ORDER BY cnt DESC, g COLLATE NOCASE ASC
      LIMIT ?;
    ''', [...params, safeLimit]);
    return res
        .map((r) => (name: r['g'] as String, count: r['cnt'] as int))
        .toList();
  }

  /// Lightweight track metadata list used by [DuplicateFinder.scanAndPersist].
  List<TrackDuplicateStub> getAllTrackStubsForDuplicates() {
    final rows = _db.select(
      '''
      SELECT id, title, artist, file_path, duration_ms, file_mtime_ms,
             (embedded_lyrics IS NOT NULL AND TRIM(embedded_lyrics) != '') AS has_lyrics,
             (artwork_path IS NOT NULL AND TRIM(artwork_path) != '') AS has_art
      FROM tracks;
      ''',
    );
    return rows
        .map(
          (r) => (
            id: r['id'] as String,
            title: r['title'] as String,
            artist: r['artist'] as String,
            filePath: r['file_path'] as String,
            durationMs: r['duration_ms'] as int,
            fileMtimeMs: r['file_mtime_ms'] as int,
            hasEmbeddedLyrics: (r['has_lyrics'] as int) == 1,
            hasArtwork: (r['has_art'] as int) == 1,
          ),
        )
        .toList();
  }

  /// Returns saved manual duplicate selections (`group_key -> preferred track_id`).
  Map<String, String> getManualDuplicateOverrides() {
    final rows = _db.select(
      '''
      SELECT group_key, track_id
      FROM track_duplicates
      WHERE is_primary = 1 AND is_manual_override = 1;
      ''',
    );
    return {
      for (final r in rows) r['group_key'] as String: r['track_id'] as String,
    };
  }

  /// Transactionally replaces the contents of `track_duplicates`.
  void replaceDuplicateEntries(List<DuplicateEntryRecord> entries) {
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute('DELETE FROM track_duplicates;');
      if (entries.isNotEmpty) {
        final stmt = _db.prepare('''
          INSERT INTO track_duplicates (
            track_id, group_key, is_primary, is_manual_override,
            file_size_bytes, bitrate_kbps, quality_score
          ) VALUES (?, ?, ?, ?, ?, ?, ?);
        ''');
        for (final e in entries) {
          stmt.execute([
            e.trackId,
            e.groupKey,
            e.isPrimary ? 1 : 0,
            e.isManualOverride ? 1 : 0,
            e.fileSizeBytes,
            e.bitrateKbps,
            e.qualityScore,
          ]);
        }
        stmt.close();
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  /// Maps each track ID in [trackIds] that belongs to a duplicate group to its group size (`>= 2`).
  Map<String, int> getDuplicateCountsByTrackIds(Iterable<String> trackIds) {
    final unique = trackIds.where((id) => id.isNotEmpty).toSet().toList();
    if (unique.isEmpty) return const <String, int>{};
    final placeholders = List<String>.filled(unique.length, '?').join(', ');
    final rows = _db.select(
      '''
      SELECT d.track_id,
             (SELECT COUNT(*) FROM track_duplicates d2 WHERE d2.group_key = d.group_key) AS grp_cnt
      FROM track_duplicates d
      WHERE d.track_id IN ($placeholders);
      ''',
      unique,
    );
    final result = <String, int>{};
    for (final r in rows) {
      final cnt = (r['grp_cnt'] as int?) ?? 0;
      if (cnt >= 2) {
        result[r['track_id'] as String] = cnt;
      }
    }
    return result;
  }

  /// Returns all duplicate copies in the same group as [trackId] (primary first).
  List<DuplicateTrackInfo> getDuplicatesForTrack(String trackId) {
    final grpRows = _db.select(
      'SELECT group_key FROM track_duplicates WHERE track_id = ? LIMIT 1;',
      [trackId],
    );
    if (grpRows.isEmpty) return const [];
    final groupKey = grpRows.first['group_key'] as String;
    final rows = _db.select(
      '''
      SELECT t.*,
             td.group_key AS dup_group_key,
             td.is_primary AS dup_is_primary,
             td.is_manual_override AS dup_is_manual,
             td.file_size_bytes AS dup_size,
             td.bitrate_kbps AS dup_bitrate,
             td.quality_score AS dup_score
      FROM track_duplicates td
      JOIN tracks t ON t.id = td.track_id
      WHERE td.group_key = ?
      ORDER BY td.is_primary DESC, td.quality_score DESC, td.file_size_bytes DESC;
      ''',
      [groupKey],
    );
    if (rows.length < 2) return const [];
    return rows.map(_rowToDuplicateTrackInfo).toList();
  }

  /// Summary counts of indexed duplicate groups and extra (non-primary) duplicate files.
  ({int groupCount, int extraFileCount}) getDuplicateSummary() {
    final res = _db.select(
      '''
      SELECT
        COUNT(DISTINCT group_key) AS grp_cnt,
        COALESCE(SUM(CASE WHEN is_primary = 0 THEN 1 ELSE 0 END), 0) AS extra_cnt
      FROM track_duplicates;
      ''',
    );
    if (res.isEmpty) return (groupCount: 0, extraFileCount: 0);
    return (
      groupCount: (res.first['grp_cnt'] as int?) ?? 0,
      extraFileCount: (res.first['extra_cnt'] as int?) ?? 0,
    );
  }

  /// Returns paginated duplicate groups optionally filtered by [query].
  List<DuplicateGroup> getDuplicateGroups({
    String query = '',
    int limit = 50,
    int offset = 0,
  }) {
    final cleaned = query.trim();
    final safeLimit = limit < 1 ? 1 : limit;
    final safeOffset = offset < 0 ? 0 : offset;

    final List<Row> keyRows;
    if (cleaned.isEmpty) {
      keyRows = _db.select(
        '''
        SELECT group_key
        FROM track_duplicates
        GROUP BY group_key
        HAVING COUNT(*) >= 2
        ORDER BY group_key ASC
        LIMIT ? OFFSET ?;
        ''',
        [safeLimit, safeOffset],
      );
    } else {
      final like = '%$cleaned%';
      keyRows = _db.select(
        '''
        SELECT td.group_key
        FROM track_duplicates td
        JOIN tracks t ON t.id = td.track_id
        WHERE (t.title LIKE ? OR t.artist LIKE ? OR t.album LIKE ? OR t.file_path LIKE ?)
        GROUP BY td.group_key
        ORDER BY td.group_key ASC
        LIMIT ? OFFSET ?;
        ''',
        [like, like, like, like, safeLimit, safeOffset],
      );
    }
    if (keyRows.isEmpty) return const [];
    final keys = keyRows.map((r) => r['group_key'] as String).toList();
    final placeholders = List<String>.filled(keys.length, '?').join(', ');
    final rows = _db.select(
      '''
      SELECT t.*,
             td.group_key AS dup_group_key,
             td.is_primary AS dup_is_primary,
             td.is_manual_override AS dup_is_manual,
             td.file_size_bytes AS dup_size,
             td.bitrate_kbps AS dup_bitrate,
             td.quality_score AS dup_score
      FROM track_duplicates td
      JOIN tracks t ON t.id = td.track_id
      WHERE td.group_key IN ($placeholders)
      ORDER BY td.group_key ASC, td.is_primary DESC, td.quality_score DESC, td.file_size_bytes DESC;
      ''',
      keys,
    );

    final byKey = <String, List<DuplicateTrackInfo>>{};
    for (final row in rows) {
      final info = _rowToDuplicateTrackInfo(row);
      byKey.putIfAbsent(info.groupKey, () => <DuplicateTrackInfo>[]).add(info);
    }
    return [
      for (final key in keys)
        if ((byKey[key]?.length ?? 0) >= 2)
          DuplicateGroup(groupKey: key, tracks: byKey[key]!),
    ];
  }

  /// Marks [targetTrackId] as the preferred primary version in its duplicate group
  /// and saves a manual override so future auto-scans respect the user's choice.
  bool swapPreferredDuplicate({required String targetTrackId}) {
    final grpRows = _db.select(
      'SELECT group_key FROM track_duplicates WHERE track_id = ? LIMIT 1;',
      [targetTrackId],
    );
    if (grpRows.isEmpty) return false;
    final groupKey = grpRows.first['group_key'] as String;

    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute(
        '''
        UPDATE track_duplicates
        SET is_primary = CASE WHEN track_id = ? THEN 1 ELSE 0 END,
            is_manual_override = 1
        WHERE group_key = ?;
        ''',
        [targetTrackId, groupKey],
      );
      _db.execute('COMMIT;');
      return true;
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  void _pruneSingletonDuplicates() {
    _db.execute('''
      DELETE FROM track_duplicates
      WHERE group_key IN (
        SELECT group_key FROM track_duplicates GROUP BY group_key HAVING COUNT(*) < 2
      );
    ''');
  }

  DuplicateTrackInfo _rowToDuplicateTrackInfo(Row row) {
    return DuplicateTrackInfo(
      track: _rowToTrack(row),
      groupKey: row['dup_group_key'] as String,
      isPrimary: (row['dup_is_primary'] as int) == 1,
      isManualOverride: (row['dup_is_manual'] as int) == 1,
      fileSizeBytes: (row['dup_size'] as int?) ?? 0,
      bitrateKbps: (row['dup_bitrate'] as int?) ?? 0,
      qualityScore: ((row['dup_score'] as num?) ?? 0.0).toDouble(),
    );
  }

  void deleteTrack(String trackId) {
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute('DELETE FROM tracks WHERE id = ?;', [trackId]);
      _db.execute('DELETE FROM tracks_fts WHERE track_id = ?;', [trackId]);
      _db.execute('DELETE FROM lyrics_cache WHERE track_id = ?;', [trackId]);
      _db.execute('DELETE FROM track_analysis WHERE track_id = ?;', [trackId]);
      _db.execute('DELETE FROM track_duplicates WHERE track_id = ?;', [trackId]);
      _pruneSingletonDuplicates();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  /// Fast, zero-disk-I/O cleanup removing rows with unsupported or ignored paths
  /// (e.g., macOS `._*` sidecars, hidden dotfiles, non-audio extensions).
  /// Safe to call on startup without touching removable drives or blocking the UI.
  int purgeInvalidTrackPaths() {
    return purgeUnplayableTracks(
      validator: AudioFileValidator.isSupportedFilePath,
    );
  }

  /// Removes any tracks that fail [validator] (or [AudioFileValidator.isPlayableAudioFile]).
  int purgeUnplayableTracks({bool Function(String filePath)? validator}) {
    final check = validator ??
        (String path) => AudioFileValidator.isPlayableAudioFile(File(path));
    final all = _db.select('SELECT id, file_path FROM tracks;');
    final toDelete = <String>[];
    for (final row in all) {
      final path = row['file_path'] as String;
      if (!check(path)) {
        toDelete.add(row['id'] as String);
      }
    }
    if (toDelete.isEmpty) return 0;

    _db.execute('BEGIN TRANSACTION;');
    try {
      final delTrack = _db.prepare('DELETE FROM tracks WHERE id = ?;');
      final delFts = _db.prepare('DELETE FROM tracks_fts WHERE track_id = ?;');
      final delLyrics =
          _db.prepare('DELETE FROM lyrics_cache WHERE track_id = ?;');
      final delAnalysis =
          _db.prepare('DELETE FROM track_analysis WHERE track_id = ?;');
      final delDups =
          _db.prepare('DELETE FROM track_duplicates WHERE track_id = ?;');
      for (final id in toDelete) {
        delTrack.execute([id]);
        delFts.execute([id]);
        delLyrics.execute([id]);
        delAnalysis.execute([id]);
        delDups.execute([id]);
      }
      delTrack.close();
      delFts.close();
      delLyrics.close();
      delAnalysis.close();
      delDups.close();
      _pruneSingletonDuplicates();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    return toDelete.length;
  }

  void deleteMissingTracks(Set<String> existingPaths) {
    final all = _db.select('SELECT id, file_path FROM tracks;');
    final toDelete = <String>[];
    for (final row in all) {
      final path = row['file_path'] as String;
      if (!existingPaths.contains(path) && !File(path).existsSync()) {
        toDelete.add(row['id'] as String);
      }
    }
    if (toDelete.isEmpty) return;

    _db.execute('BEGIN TRANSACTION;');
    try {
      final delTrack = _db.prepare('DELETE FROM tracks WHERE id = ?;');
      final delFts = _db.prepare('DELETE FROM tracks_fts WHERE track_id = ?;');
      for (final id in toDelete) {
        delTrack.execute([id]);
        delFts.execute([id]);
      }
      delTrack.close();
      delFts.close();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  void updateTrackArtwork(String trackId, String artworkPath) {
    _db.execute(
      'UPDATE tracks SET artwork_path = ? WHERE id = ?;',
      [artworkPath, trackId],
    );
  }

  LyricsData? getCachedLyrics(String trackId) {
    final res = _db.select(
      'SELECT * FROM lyrics_cache WHERE track_id = ? LIMIT 1;',
      [trackId],
    );
    if (res.isEmpty) return null;
    final row = res.first;
    final sourceStr = row['source'] as String;
    final source = LyricsSource.values.firstWhere(
      (s) => s.name == sourceStr,
      orElse: () => LyricsSource.none,
    );
    final isSynced = (row['is_synced'] as int) == 1;
    final fetchedAtMs = row['fetched_at_ms'] as int;

    // Expire negative cache entries after 7 days so LRCLIB can be retried later.
    if (source == LyricsSource.none &&
        DateTime.now().millisecondsSinceEpoch - fetchedAtMs >
            7 * 24 * 60 * 60 * 1000) {
      return null;
    }

    final decoded = jsonDecode(row['lines_json'] as String) as List<dynamic>;
    final lines = decoded
        .cast<Map<String, dynamic>>()
        .map(
          (m) => LyricLine(
            timeMs: m['timeMs'] as int,
            text: m['text'] as String,
          ),
        )
        .toList();

    return LyricsData(
      trackId: trackId,
      source: source,
      isSynced: isSynced,
      lines: lines,
      plainText: row['plain_text'] as String,
    );
  }

  void saveCachedLyrics(LyricsData data) {
    _db.execute('''
      INSERT INTO lyrics_cache (
        track_id, source, is_synced, lines_json, plain_text, fetched_at_ms
      ) VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(track_id) DO UPDATE SET
        source = excluded.source,
        is_synced = excluded.is_synced,
        lines_json = excluded.lines_json,
        plain_text = excluded.plain_text,
        fetched_at_ms = excluded.fetched_at_ms;
    ''', [
      data.trackId,
      data.source.name,
      data.isSynced ? 1 : 0,
      jsonEncode(data.lines.map((l) => l.toJson()).toList()),
      data.plainText,
      DateTime.now().millisecondsSinceEpoch,
    ]);
  }

  void saveTrackAnalysis(TrackAnalysis analysis) {
    _db.execute('''
      INSERT INTO track_analysis (
        track_id, file_mtime_ms, duration_ms, bin_duration_ms,
        bpm, beat_start_ms, beat_end_ms,
        bass_bins, vocal_bins, instrument_bins, rms_db_bins, integrated_lufs, beats_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(track_id) DO UPDATE SET
        file_mtime_ms = excluded.file_mtime_ms,
        duration_ms = excluded.duration_ms,
        bin_duration_ms = excluded.bin_duration_ms,
        bpm = excluded.bpm,
        beat_start_ms = excluded.beat_start_ms,
        beat_end_ms = excluded.beat_end_ms,
        bass_bins = excluded.bass_bins,
        vocal_bins = excluded.vocal_bins,
        instrument_bins = excluded.instrument_bins,
        rms_db_bins = excluded.rms_db_bins,
        integrated_lufs = excluded.integrated_lufs,
        beats_json = excluded.beats_json;
    ''', [
      analysis.trackId,
      analysis.fileMtimeMs,
      analysis.durationMs,
      analysis.binDurationMs,
      analysis.bpm,
      analysis.beatStartMs,
      analysis.beatEndMs,
      analysis.bassBins,
      analysis.vocalBins,
      analysis.instrumentBins,
      analysis.rmsDbBins,
      analysis.integratedLufs,
      jsonEncode(analysis.beatTimesMs),
    ]);
  }

  void updateTrackReplayGain(String trackId, double replayGainDb) {
    _db.execute(
      'UPDATE tracks SET replay_gain_db = ? WHERE id = ?;',
      [replayGainDb.clamp(-12.0, 9.0), trackId],
    );
  }

  TrackAnalysis? getTrackAnalysis(String trackId, int fileMtimeMs) {
    final res = _db.select(
      'SELECT * FROM track_analysis WHERE track_id = ? AND file_mtime_ms = ? LIMIT 1;',
      [trackId, fileMtimeMs],
    );
    if (res.isEmpty) return null;
    final row = res.first;
    final beatsDecoded = jsonDecode(row['beats_json'] as String) as List<dynamic>;
    return TrackAnalysis(
      trackId: row['track_id'] as String,
      fileMtimeMs: row['file_mtime_ms'] as int,
      durationMs: row['duration_ms'] as int,
      binDurationMs: row['bin_duration_ms'] as int,
      bpm: (row['bpm'] as num).toDouble(),
      beatStartMs: row['beat_start_ms'] as int,
      beatEndMs: row['beat_end_ms'] as int,
      bassBins: Uint8List.fromList(row['bass_bins'] as List<int>),
      vocalBins: Uint8List.fromList(row['vocal_bins'] as List<int>),
      instrumentBins: Uint8List.fromList(row['instrument_bins'] as List<int>),
      rmsDbBins: Uint8List.fromList(
        (row['rms_db_bins'] as List<int>?) ?? const [],
      ),
      integratedLufs: (row['integrated_lufs'] as num?)?.toDouble(),
      beatTimesMs: beatsDecoded.map((e) => (e as num).toInt()).toList(),
    );
  }

  /// Returns the most recent play timestamp (`started_at_ms`) per track since [sinceMs].
  Map<String, int> getRecentPlayTimestamps({required int sinceMs}) {
    final rows = _db.select(
      '''
      SELECT track_id, MAX(started_at_ms) AS last_ms
      FROM play_history
      WHERE started_at_ms >= ?
      GROUP BY track_id;
      ''',
      [sinceMs],
    );
    final result = <String, int>{};
    for (final row in rows) {
      final id = row['track_id'] as String?;
      final lastMs = row['last_ms'] as int?;
      if (id != null && lastMs != null) {
        result[id] = lastMs;
      }
    }
    return result;
  }

  /// Returns the subset of [trackIds] that have non-empty cached lyrics in `lyrics_cache`.
  Set<String> getTrackIdsWithCachedLyrics(Iterable<String> trackIds) {
    final unique = trackIds.where((id) => id.isNotEmpty).toSet().toList();
    if (unique.isEmpty) return const <String>{};
    final placeholders = List<String>.filled(unique.length, '?').join(', ');
    final rows = _db.select(
      '''
      SELECT track_id
      FROM lyrics_cache
      WHERE track_id IN ($placeholders)
        AND source != 'none'
        AND (TRIM(plain_text) != '' OR (lines_json != '[]' AND TRIM(lines_json) != ''));
      ''',
      unique,
    );
    return rows.map((r) => r['track_id'] as String).toSet();
  }

  void recordPlayHistory({
    required String trackId,
    required String guestName,
    bool wasSkipped = false,
  }) {
    _db.execute('''
      INSERT INTO play_history (track_id, guest_name, started_at_ms, was_skipped)
      VALUES (?, ?, ?, ?);
    ''', [
      trackId,
      guestName,
      DateTime.now().millisecondsSinceEpoch,
      wasSkipped ? 1 : 0,
    ]);
  }

  String? getSetting(String key) {
    final res = _db.select(
      'SELECT value FROM app_settings WHERE key = ? LIMIT 1;',
      [key],
    );
    if (res.isEmpty) return null;
    return res.first['value'] as String;
  }

  void setSetting(String key, String value) {
    _db.execute('''
      INSERT INTO app_settings (key, value) VALUES (?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value;
    ''', [key, value]);
  }

  /// Persists a scanned library folder path (deduplicated case-insensitively on Windows).
  void recordScannedFolder(String folderPath) {
    final normalized = p.normalize(folderPath.trim());
    if (normalized.isEmpty) return;
    final current = _readExplicitScannedFolders();
    final exists = current.any(
      (f) => Platform.isWindows
          ? f.toLowerCase() == normalized.toLowerCase()
          : f == normalized,
    );
    if (!exists) {
      current.add(normalized);
      setSetting('scanned_folders', jsonEncode(current));
    }
  }

  /// Returns saved library folders, or infers top-level root folder(s) from
  /// existing `tracks.file_path` rows when none have been recorded yet.
  List<String> getScannedFolders() {
    final explicit = _readExplicitScannedFolders();
    if (explicit.isNotEmpty) return explicit;

    final rows = _db.select('SELECT file_path FROM tracks;');
    final inferred = <String, String>{};
    for (final row in rows) {
      final raw = row['file_path'] as String;
      final root = p.rootPrefix(raw);
      final rest = raw.substring(root.length);
      final firstSep = rest.indexOf(RegExp(r'[\\/]'));
      final candidate = firstSep > 0
          ? p.normalize('$root${rest.substring(0, firstSep)}')
          : p.dirname(raw);
      final key = Platform.isWindows ? candidate.toLowerCase() : candidate;
      inferred.putIfAbsent(key, () => candidate);
    }
    return inferred.values.toList()..sort();
  }

  /// Returns true when [filePath] is equal to or nested inside [folderPath]
  /// (safe against prefix collisions such as `D:\music` vs `D:\music2`).
  static bool isPathUnderFolder(String filePath, String folderPath) {
    final normFile = p.normalize(filePath.trim());
    final normFolder = p.normalize(folderPath.trim());
    if (normFile.isEmpty || normFolder.isEmpty) return false;
    final f = Platform.isWindows ? normFile.toLowerCase() : normFile;
    final d = Platform.isWindows ? normFolder.toLowerCase() : normFolder;
    if (f == d) return true;
    final sep = Platform.pathSeparator;
    final prefix = (d.endsWith('/') || d.endsWith(r'\')) ? d : '$d$sep';
    final fUnified = Platform.isWindows ? f.replaceAll('/', sep) : f;
    final pUnified = Platform.isWindows ? prefix.replaceAll('/', sep) : prefix;
    return fUnified.startsWith(pUnified);
  }

  /// Counts indexed tracks located inside [folderPath].
  int countTracksInFolder(String folderPath) {
    final rows = _db.select('SELECT file_path FROM tracks;');
    var count = 0;
    for (final row in rows) {
      if (isPathUnderFolder(row['file_path'] as String, folderPath)) {
        count++;
      }
    }
    return count;
  }

  /// Removes [folderPath] and all indexed tracks inside it from SQLite, FTS, caches,
  /// scanned folder preferences, and cached artwork files. Audio files on disk are NOT touched.
  ({int removedTracks, List<String> removedTrackIds}) removeFolder(
    String folderPath, {
    Directory? artworkDirectory,
  }) {
    final rows = _db.select('SELECT id, file_path FROM tracks;');
    final removedIds = <String>[];
    for (final row in rows) {
      final path = row['file_path'] as String;
      if (isPathUnderFolder(path, folderPath)) {
        removedIds.add(row['id'] as String);
      }
    }

    _db.execute('BEGIN TRANSACTION;');
    try {
      if (removedIds.isNotEmpty) {
        final delTrack = _db.prepare('DELETE FROM tracks WHERE id = ?;');
        final delFts = _db.prepare('DELETE FROM tracks_fts WHERE track_id = ?;');
        final delLyrics =
            _db.prepare('DELETE FROM lyrics_cache WHERE track_id = ?;');
        final delAnalysis =
            _db.prepare('DELETE FROM track_analysis WHERE track_id = ?;');
        final delDups =
            _db.prepare('DELETE FROM track_duplicates WHERE track_id = ?;');
        for (final id in removedIds) {
          delTrack.execute([id]);
          delFts.execute([id]);
          delLyrics.execute([id]);
          delAnalysis.execute([id]);
          delDups.execute([id]);
        }
        delTrack.close();
        delFts.close();
        delLyrics.close();
        delAnalysis.close();
        delDups.close();
        _pruneSingletonDuplicates();
      }

      final explicit = _readExplicitScannedFolders();
      if (explicit.isNotEmpty) {
        final remaining = explicit
            .where((entry) => !isPathUnderFolder(entry, folderPath))
            .toList();
        if (remaining.isEmpty) {
          _db.execute(
            'DELETE FROM app_settings WHERE key = ?;',
            ['scanned_folders'],
          );
        } else {
          setSetting('scanned_folders', jsonEncode(remaining));
        }
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }

    if (removedIds.isNotEmpty &&
        artworkDirectory != null &&
        artworkDirectory.existsSync()) {
      try {
        final removedSet = removedIds.toSet();
        for (final entity in artworkDirectory.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final base = p.basename(entity.path);
          final sepIdx = base.indexOf(RegExp(r'[._]'));
          if (sepIdx > 0 && removedSet.contains(base.substring(0, sepIdx))) {
            try {
              entity.deleteSync();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    return (removedTracks: removedIds.length, removedTrackIds: removedIds);
  }

  /// Snapshot of normalized file paths -> `(file_mtime_ms, source_type)` for background scanning.
  Map<String, ({int mtimeMs, String sourceTypeName})> getTrackMetadataIndex() {
    final rows = _db.select('SELECT file_path, file_mtime_ms, source_type FROM tracks;');
    final map = <String, ({int mtimeMs, String sourceTypeName})>{};
    for (final row in rows) {
      final norm = p.normalize(row['file_path'] as String);
      map[norm] = (
        mtimeMs: row['file_mtime_ms'] as int,
        sourceTypeName: (row['source_type'] as String?) ?? 'local',
      );
    }
    return map;
  }

  /// Returns `(id, filePath)` pairs for all indexed tracks (for off-thread availability checks).
  List<({String id, String filePath})> getAllTrackIdAndPaths() {
    final rows = _db.select('SELECT id, file_path FROM tracks;');
    return rows
        .map(
          (r) => (
            id: r['id'] as String,
            filePath: r['file_path'] as String,
          ),
        )
        .toList();
  }

  /// Batch-deletes tracks (plus FTS, lyrics cache, and analysis cache) by track ID.
  int deleteTracksByIds(List<String> ids) {
    if (ids.isEmpty) return 0;
    _db.execute('BEGIN TRANSACTION;');
    try {
      final delTrack = _db.prepare('DELETE FROM tracks WHERE id = ?;');
      final delFts = _db.prepare('DELETE FROM tracks_fts WHERE track_id = ?;');
      final delLyrics =
          _db.prepare('DELETE FROM lyrics_cache WHERE track_id = ?;');
      final delAnalysis =
          _db.prepare('DELETE FROM track_analysis WHERE track_id = ?;');
      final delDups =
          _db.prepare('DELETE FROM track_duplicates WHERE track_id = ?;');
      for (final id in ids) {
        delTrack.execute([id]);
        delFts.execute([id]);
        delLyrics.execute([id]);
        delAnalysis.execute([id]);
        delDups.execute([id]);
      }
      delTrack.close();
      delFts.close();
      delLyrics.close();
      delAnalysis.close();
      delDups.close();
      _pruneSingletonDuplicates();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    return ids.length;
  }

  void clearScannedFolders() {
    _db.execute('DELETE FROM app_settings WHERE key = ?;', ['scanned_folders']);
  }

  List<String> _readExplicitScannedFolders() {
    final raw = getSetting('scanned_folders');
    if (raw == null || raw.isEmpty) return <String>[];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.whereType<String>().toList();
    } catch (_) {
      return <String>[];
    }
  }

  /// Computes live row counts, format breakdown, disk sizes, and tracked folders.
  DatabaseStats getStats({Directory? artworkDirectory}) {
    int countTable(String table) {
      final res = _db.select('SELECT COUNT(*) AS cnt FROM $table;');
      return (res.first['cnt'] as int?) ?? 0;
    }

    final trackCount = countTable('tracks');
    final ftsCount = countTable('tracks_fts');
    final lyricsCacheCount = countTable('lyrics_cache');
    final playHistoryCount = countTable('play_history');
    final trackAnalysisCount = countTable('track_analysis');

    final artRow = _db.select(
      "SELECT COUNT(*) AS cnt FROM tracks WHERE artwork_path IS NOT NULL AND artwork_path != '';",
    );
    final tracksWithArtworkCount = (artRow.first['cnt'] as int?) ?? 0;

    final formatCounts = <String, int>{};
    final pathRows = _db.select('SELECT file_path FROM tracks;');
    for (final row in pathRows) {
      final ext = p
          .extension(row['file_path'] as String)
          .replaceFirst('.', '')
          .toUpperCase();
      final key = ext.isEmpty ? 'OTHER' : ext;
      formatCounts[key] = (formatCounts[key] ?? 0) + 1;
    }
    final sortedFormats = Map.fromEntries(
      formatCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)),
    );

    var dbSizeBytes = 0;
    if (dbPath != null) {
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('$dbPath$suffix');
        if (f.existsSync()) {
          try {
            dbSizeBytes += f.lengthSync();
          } catch (_) {}
        }
      }
    }

    var artFiles = 0;
    var artBytes = 0;
    if (artworkDirectory != null && artworkDirectory.existsSync()) {
      try {
        for (final entity in artworkDirectory.listSync(followLinks: false)) {
          if (entity is File) {
            artFiles++;
            try {
              artBytes += entity.lengthSync();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    return DatabaseStats(
      dbFilePath: dbPath,
      dbSizeBytes: dbSizeBytes,
      trackCount: trackCount,
      ftsCount: ftsCount,
      lyricsCacheCount: lyricsCacheCount,
      playHistoryCount: playHistoryCount,
      trackAnalysisCount: trackAnalysisCount,
      tracksWithArtworkCount: tracksWithArtworkCount,
      artworkCacheFiles: artFiles,
      artworkCacheBytes: artBytes,
      formatBreakdown: sortedFormats,
      indexedFolders: getScannedFolders(),
    );
  }

  int clearLyricsCache() {
    final before = (_db.select('SELECT COUNT(*) AS cnt FROM lyrics_cache;')
            .first['cnt'] as int?) ??
        0;
    _db.execute('DELETE FROM lyrics_cache;');
    return before;
  }

  int clearAnalysisCache() {
    final before = (_db.select('SELECT COUNT(*) AS cnt FROM track_analysis;')
            .first['cnt'] as int?) ??
        0;
    _db.execute('DELETE FROM track_analysis;');
    return before;
  }

  int clearPlayHistory() {
    final before = (_db.select('SELECT COUNT(*) AS cnt FROM play_history;')
            .first['cnt'] as int?) ??
        0;
    _db.execute('DELETE FROM play_history;');
    return before;
  }

  /// Rebuilds the FTS5 full-text index from `tracks`, checkpoints WAL, and runs `VACUUM`.
  int rebuildFtsAndVacuum() {
    var rebuilt = 0;
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute('DELETE FROM tracks_fts;');
      final rows =
          _db.select('SELECT id, title, artist, album, genre FROM tracks;');
      final stmt = _db.prepare('''
        INSERT INTO tracks_fts (track_id, title, artist, album, genre)
        VALUES (?, ?, ?, ?, ?);
      ''');
      for (final row in rows) {
        stmt.execute([
          row['id'] as String,
          row['title'] as String,
          row['artist'] as String,
          row['album'] as String,
          row['genre'] as String,
        ]);
        rebuilt++;
      }
      stmt.close();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }

    if (dbPath != null) {
      _db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    }
    _db.execute('VACUUM;');
    return rebuilt;
  }

  /// Completely wipes library tracks, FTS index, caches, play history, scanned folders,
  /// and cached artwork files while preserving host preferences (`app_settings`).
  void purgeEntireLibrary({Directory? artworkDirectory}) {
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute('DELETE FROM tracks;');
      _db.execute('DELETE FROM tracks_fts;');
      _db.execute('DELETE FROM lyrics_cache;');
      _db.execute('DELETE FROM track_analysis;');
      _db.execute('DELETE FROM track_duplicates;');
      _db.execute('DELETE FROM play_history;');
      _db.execute(
        'DELETE FROM app_settings WHERE key = ?;',
        ['scanned_folders'],
      );
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }

    if (artworkDirectory != null && artworkDirectory.existsSync()) {
      try {
        for (final entity in artworkDirectory.listSync(followLinks: false)) {
          if (entity is File) {
            try {
              entity.deleteSync();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    if (dbPath != null) {
      _db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    }
    _db.execute('VACUUM;');
  }

  /// Persists all waiting non-Auto-DJ queue entries for restart/crash recovery.
  void saveSessionQueue(List<QueueEntry> entries) {
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute('DELETE FROM session_queue;');
      final stmt = _db.prepare('''
        INSERT INTO session_queue (
          position, entry_id, track_id, guest_id, guest_name,
          round_index, vote_score, voter_ids_json, created_at_ms, dedication
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');
      var pos = 0;
      for (final e in entries) {
        if (e.isAutoDj) continue;
        stmt.execute([
          pos++,
          e.id,
          e.track.id,
          e.guestId,
          e.guestName,
          e.roundIndex,
          e.voteScore,
          jsonEncode(e.voterIds.toList()),
          e.createdAtMs,
          e.dedication,
        ]);
      }
      stmt.close();
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  /// Restores persisted queue entries whose underlying tracks still exist in `tracks`.
  List<QueueEntry> loadSessionQueue() {
    final res = _db.select('''
      SELECT sq.entry_id, sq.guest_id, sq.guest_name, sq.round_index,
             sq.vote_score, sq.voter_ids_json, sq.created_at_ms, sq.dedication, t.*
      FROM session_queue sq
      INNER JOIN tracks t ON t.id = sq.track_id
      ORDER BY sq.position ASC;
    ''');
    final restored = <QueueEntry>[];
    for (final row in res) {
      Set<String> voters = <String>{};
      final rawVoters = row['voter_ids_json'] as String? ?? '[]';
      try {
        final decoded = jsonDecode(rawVoters);
        if (decoded is List) {
          voters = decoded.whereType<String>().toSet();
        }
      } catch (_) {}
      restored.add(
        QueueEntry(
          id: row['entry_id'] as String,
          track: _rowToTrack(row),
          guestId: row['guest_id'] as String,
          guestName: row['guest_name'] as String,
          roundIndex: row['round_index'] as int,
          voteScore: row['vote_score'] as int,
          voterIds: voters,
          isAutoDj: false,
          createdAtMs: row['created_at_ms'] as int,
          dedication: row['dedication'] as String?,
        ),
      );
    }
    return restored;
  }

  /// Saves current playback track/position for safe paused restoration on restart.
  void saveSessionPlayback({
    String? trackId,
    String? requestedBy,
    int positionMs = 0,
  }) {
    setSetting('session_current_track_id', trackId ?? '');
    setSetting('session_current_requested_by', requestedBy ?? '');
    setSetting('session_current_pos_ms', '${positionMs < 0 ? 0 : positionMs}');
  }

  /// Loads the last saved playback track/position.
  ({String? trackId, String? requestedBy, int positionMs})
      loadSessionPlayback() {
    final rawId = getSetting('session_current_track_id')?.trim() ?? '';
    final rawReq = getSetting('session_current_requested_by')?.trim() ?? '';
    final rawPos = int.tryParse(getSetting('session_current_pos_ms') ?? '') ?? 0;
    return (
      trackId: rawId.isEmpty ? null : rawId,
      requestedBy: rawReq.isEmpty ? null : rawReq,
      positionMs: rawPos < 0 ? 0 : rawPos,
    );
  }

  /// Lists all saved Auto-DJ Party Mood profiles ordered by name.
  List<PartyMood> listPartyMoods() {
    final res = _db.select(
      'SELECT * FROM party_moods ORDER BY name COLLATE NOCASE ASC;',
    );
    final list = <PartyMood>[];
    for (final row in res) {
      List<String> genres = const [];
      List<String> folders = const [];
      try {
        final decG = jsonDecode(row['genres_json'] as String? ?? '[]');
        if (decG is List) genres = decG.whereType<String>().toList();
      } catch (_) {}
      try {
        final decF = jsonDecode(row['folders_json'] as String? ?? '[]');
        if (decF is List) folders = decF.whereType<String>().toList();
      } catch (_) {}
      list.add(
        PartyMood(
          id: row['id'] as String,
          name: row['name'] as String,
          genres: genres,
          folders: folders,
          createdAtMs: row['created_at_ms'] as int? ?? 0,
        ),
      );
    }
    return list;
  }

  void upsertPartyMood(PartyMood mood) {
    final now = mood.createdAtMs > 0
        ? mood.createdAtMs
        : DateTime.now().millisecondsSinceEpoch;
    _db.execute('''
      INSERT INTO party_moods (id, name, genres_json, folders_json, created_at_ms)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name,
        genres_json = excluded.genres_json,
        folders_json = excluded.folders_json;
    ''', [
      mood.id,
      mood.name.trim(),
      jsonEncode(mood.genres),
      jsonEncode(mood.folders),
      now,
    ]);
  }

  void deletePartyMood(String id) {
    _db.execute('DELETE FROM party_moods WHERE id = ?;', [id]);
  }

  /// Lists all active "Do Not Play" exclusion rules.
  List<ExclusionRule> listExclusions() {
    final res = _db.select(
      'SELECT * FROM exclusions ORDER BY rule_type ASC, label COLLATE NOCASE ASC, rule_value COLLATE NOCASE ASC;',
    );
    return res.map((row) {
      final typeStr = row['rule_type'] as String? ?? 'track';
      final scopeStr = row['scope'] as String? ?? 'both';
      return ExclusionRule(
        id: row['id'] as int,
        type: ExclusionRuleType.values.firstWhere(
          (t) => t.name == typeStr,
          orElse: () => ExclusionRuleType.track,
        ),
        value: row['rule_value'] as String? ?? '',
        scope: ExclusionScope.values.firstWhere(
          (s) => s.name == scopeStr,
          orElse: () => ExclusionScope.both,
        ),
        label: row['label'] as String? ?? '',
        createdAtMs: row['created_at_ms'] as int? ?? 0,
      );
    }).toList();
  }

  ExclusionRule addExclusion({
    required ExclusionRuleType type,
    required String value,
    ExclusionScope scope = ExclusionScope.both,
    String label = '',
  }) {
    final cleanVal = value.trim();
    final cleanLabel = label.trim().isNotEmpty ? label.trim() : cleanVal;
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('''
      INSERT INTO exclusions (rule_type, rule_value, scope, label, created_at_ms)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(rule_type, rule_value) DO UPDATE SET
        scope = excluded.scope,
        label = excluded.label;
    ''', [type.name, cleanVal, scope.name, cleanLabel, now]);
    final row = _db.select(
      'SELECT * FROM exclusions WHERE rule_type = ? AND rule_value = ? LIMIT 1;',
      [type.name, cleanVal],
    ).first;
    return ExclusionRule(
      id: row['id'] as int,
      type: type,
      value: cleanVal,
      scope: scope,
      label: cleanLabel,
      createdAtMs: row['created_at_ms'] as int? ?? now,
    );
  }

  void removeExclusion(int id) {
    _db.execute('DELETE FROM exclusions WHERE id = ?;', [id]);
  }

  void removeExclusionByTypeValue(ExclusionRuleType type, String value) {
    _db.execute(
      'DELETE FROM exclusions WHERE rule_type = ? AND rule_value = ?;',
      [type.name, value.trim()],
    );
  }

  /// Returns joined play history rows starting at or after [sinceMs] (newest first).
  List<SessionHistoryEntry> getSessionHistory({
    required int sinceMs,
    int limit = 2000,
  }) {
    final rows = _db.select('''
      SELECT ph.id AS hist_id, ph.track_id, ph.guest_name, ph.started_at_ms, ph.was_skipped,
             t.title, t.artist, t.album, t.genre, t.file_path, t.duration_ms
      FROM play_history ph
      INNER JOIN tracks t ON t.id = ph.track_id
      WHERE ph.started_at_ms >= ?
      ORDER BY ph.started_at_ms DESC
      LIMIT ?;
    ''', [sinceMs, limit]);
    return rows
        .map(
          (r) => SessionHistoryEntry(
            id: r['hist_id'] as int,
            trackId: r['track_id'] as String,
            title: r['title'] as String? ?? '',
            artist: r['artist'] as String? ?? '',
            album: r['album'] as String? ?? '',
            genre: r['genre'] as String? ?? '',
            filePath: r['file_path'] as String? ?? '',
            durationMs: r['duration_ms'] as int? ?? 0,
            guestName: r['guest_name'] as String? ?? 'Unknown',
            startedAtMs: r['started_at_ms'] as int? ?? 0,
            wasSkipped: (r['was_skipped'] as int? ?? 0) != 0,
          ),
        )
        .toList();
  }

  List<WishListItem> listWishList({int limit = 100}) {
    final rows = _db.select(
      'SELECT * FROM song_wishlist ORDER BY created_at_ms DESC LIMIT ?;',
      [limit],
    );
    return rows.map((row) {
      final statusStr = row['status'] as String? ?? 'pending';
      return WishListItem(
        id: row['id'] as int,
        query: row['query'] as String? ?? '',
        guestId: row['guest_id'] as String? ?? '',
        guestName: row['guest_name'] as String? ?? 'Guest',
        status: WishListStatus.values.firstWhere(
          (s) => s.name == statusStr,
          orElse: () => WishListStatus.pending,
        ),
        errorMessage: row['error_message'] as String?,
        resolvedTrackId: row['resolved_track_id'] as String?,
        createdAtMs: row['created_at_ms'] as int? ?? 0,
      );
    }).toList();
  }

  WishListItem addWishListItem({
    required String query,
    required String guestId,
    required String guestName,
  }) {
    final cleanQuery = query.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('''
      INSERT INTO song_wishlist (query, guest_id, guest_name, status, created_at_ms)
      VALUES (?, ?, ?, 'pending', ?);
    ''', [cleanQuery, guestId, guestName, now]);
    final id = _db.lastInsertRowId;
    return WishListItem(
      id: id,
      query: cleanQuery,
      guestId: guestId,
      guestName: guestName,
      status: WishListStatus.pending,
      createdAtMs: now,
    );
  }

  void updateWishListStatus(
    int id, {
    required WishListStatus status,
    String? errorMessage,
    String? resolvedTrackId,
  }) {
    _db.execute('''
      UPDATE song_wishlist
      SET status = ?, error_message = ?, resolved_track_id = COALESCE(?, resolved_track_id)
      WHERE id = ?;
    ''', [status.name, errorMessage, resolvedTrackId, id]);
  }

  void updateWishListQuery(int id, String query) {
    final clean = query.trim();
    if (clean.isEmpty) return;
    _db.execute(
      'UPDATE song_wishlist SET query = ? WHERE id = ?;',
      [clean, id],
    );
  }

  void deleteWishListItem(int id) {
    _db.execute('DELETE FROM song_wishlist WHERE id = ?;', [id]);
  }

  void insertPartyPhoto(PartyPhoto photo) {
    _db.execute('''
      INSERT INTO party_photos (id, file_path, caption, guest_id, guest_name, approved, created_at_ms)
      VALUES (?, ?, ?, ?, ?, ?, ?);
    ''', [
      photo.id,
      photo.filePath,
      photo.caption.trim(),
      photo.guestId,
      photo.guestName,
      photo.approved ? 1 : 0,
      photo.createdAtMs,
    ]);
  }

  List<PartyPhoto> listPartyPhotos({bool approvedOnly = false, int limit = 60}) {
    final where = approvedOnly ? 'WHERE approved = 1' : '';
    final rows = _db.select(
      'SELECT * FROM party_photos $where ORDER BY created_at_ms DESC LIMIT ?;',
      [limit],
    );
    return rows
        .map(
          (r) => PartyPhoto(
            id: r['id'] as String,
            filePath: r['file_path'] as String,
            caption: r['caption'] as String? ?? '',
            guestId: r['guest_id'] as String? ?? '',
            guestName: r['guest_name'] as String? ?? 'Guest',
            approved: (r['approved'] as int? ?? 1) != 0,
            createdAtMs: r['created_at_ms'] as int? ?? 0,
          ),
        )
        .toList();
  }

  PartyPhoto? getPartyPhotoById(String id) {
    final rows = _db.select(
      'SELECT * FROM party_photos WHERE id = ? LIMIT 1;',
      [id],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return PartyPhoto(
      id: r['id'] as String,
      filePath: r['file_path'] as String,
      caption: r['caption'] as String? ?? '',
      guestId: r['guest_id'] as String? ?? '',
      guestName: r['guest_name'] as String? ?? 'Guest',
      approved: (r['approved'] as int? ?? 1) != 0,
      createdAtMs: r['created_at_ms'] as int? ?? 0,
    );
  }

  void approvePartyPhoto(String id) {
    _db.execute('UPDATE party_photos SET approved = 1 WHERE id = ?;', [id]);
  }

  void deletePartyPhoto(String id) {
    _db.execute('DELETE FROM party_photos WHERE id = ?;', [id]);
  }

  Track _rowToTrack(Row row) {
    final sourceStr = row['source_type'] as String? ?? 'local';
    final sourceType = TrackSourceType.values.firstWhere(
      (s) => s.name == sourceStr,
      orElse: () => TrackSourceType.local,
    );
    return Track(
      id: row['id'] as String,
      filePath: row['file_path'] as String,
      title: row['title'] as String,
      artist: row['artist'] as String,
      album: row['album'] as String,
      genre: row['genre'] as String,
      durationMs: row['duration_ms'] as int,
      artworkPath: row['artwork_path'] as String?,
      embeddedLyrics: row['embedded_lyrics'] as String?,
      replayGainDb: (row['replay_gain_db'] as num).toDouble(),
      fadeInCueMs: row['fade_in_cue_ms'] as int,
      fadeOutCueMs: row['fade_out_cue_ms'] as int?,
      sourceType: sourceType,
      fileMtimeMs: row['file_mtime_ms'] as int,
      addedAtMs: row['added_at_ms'] as int,
    );
  }

  void close() => _db.close();
}
