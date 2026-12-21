import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/models/lyrics_data.dart';
import '../core/models/track.dart';
import '../core/models/track_analysis.dart';
import 'audio_file_validator.dart';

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
        beats_json TEXT NOT NULL
      );
    ''');

    final verRes = _db.select(
      "SELECT value FROM app_settings WHERE key = 'analysis_version' LIMIT 1;",
    );
    if (verRes.isEmpty || verRes.first['value'] != '2') {
      _db.execute('DELETE FROM track_analysis;');
      _db.execute('''
        INSERT INTO app_settings (key, value) VALUES ('analysis_version', '2')
        ON CONFLICT(key) DO UPDATE SET value = '2';
      ''');
    }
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

  List<Track> getAllTracks({
    String? genre,
    String? directory,
    int limit = 2000,
  }) {
    final whereClauses = <String>[];
    final params = <Object?>[];

    if (genre != null && genre.trim().isNotEmpty) {
      whereClauses.add('LOWER(TRIM(genre)) = LOWER(?)');
      params.add(genre.trim());
    }
    if (directory != null && directory.trim().isNotEmpty) {
      final normDir = p.normalize(directory.trim());
      final sep = normDir.endsWith(r'\') || normDir.endsWith('/') ? '' : r'\';
      final fwd = normDir.replaceAll(r'\', '/');
      final fwdSep = fwd.endsWith('/') ? '' : '/';
      whereClauses.add(
        '(LOWER(file_path) LIKE LOWER(?) OR LOWER(file_path) LIKE LOWER(?))',
      );
      params.add('$normDir$sep%');
      params.add('$fwd$fwdSep%');
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    params.add(limit);

    final res = _db.select(
      'SELECT * FROM tracks $whereSql ORDER BY artist COLLATE NOCASE ASC, title COLLATE NOCASE ASC LIMIT ?;',
      params,
    );
    return res.map(_rowToTrack).toList();
  }

  List<({String genre, int count})> getGenreCounts() {
    final res = _db.select('''
      SELECT TRIM(genre) AS g, COUNT(*) AS cnt
      FROM tracks
      WHERE TRIM(genre) != ''
      GROUP BY LOWER(TRIM(genre))
      ORDER BY cnt DESC, g COLLATE NOCASE ASC;
    ''');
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
    String? directory,
    int limit = 120,
  }) {
    final cleaned = query.trim();
    if (cleaned.isEmpty) {
      return getAllTracks(genre: genre, directory: directory, limit: limit);
    }

    final tokens = cleaned
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'[^\p{L}\p{N}_-]', unicode: true), ''))
        .where((t) => t.isNotEmpty)
        .toList();

    if (tokens.isEmpty) {
      return getAllTracks(genre: genre, directory: directory, limit: limit);
    }

    final extraClauses = <String>[];
    final extraParams = <Object?>[];
    if (genre != null && genre.trim().isNotEmpty) {
      extraClauses.add('LOWER(TRIM(t.genre)) = LOWER(?)');
      extraParams.add(genre.trim());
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
    final extraSql =
        extraClauses.isEmpty ? '' : 'AND ${extraClauses.join(' AND ')}';

    final ftsQuery = tokens.map((t) => '$t*').join(' ');
    try {
      final res = _db.select('''
        SELECT t.*
        FROM tracks_fts f
        JOIN tracks t ON t.id = f.track_id
        WHERE tracks_fts MATCH ? $extraSql
        ORDER BY bm25(tracks_fts), t.artist COLLATE NOCASE ASC
        LIMIT ?;
      ''', [ftsQuery, ...extraParams, limit]);
      return res.map(_rowToTrack).toList();
    } catch (_) {
      final likePattern = '%$cleaned%';
      final res = _db.select('''
        SELECT * FROM tracks t
        WHERE (t.title LIKE ? OR t.artist LIKE ? OR t.album LIKE ? OR t.genre LIKE ?) $extraSql
        ORDER BY t.artist COLLATE NOCASE ASC, t.title COLLATE NOCASE ASC
        LIMIT ?;
      ''', [likePattern, likePattern, likePattern, likePattern, ...extraParams, limit]);
      return res.map(_rowToTrack).toList();
    }
  }

  void deleteTrack(String trackId) {
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute('DELETE FROM tracks WHERE id = ?;', [trackId]);
      _db.execute('DELETE FROM tracks_fts WHERE track_id = ?;', [trackId]);
      _db.execute('DELETE FROM lyrics_cache WHERE track_id = ?;', [trackId]);
      _db.execute('DELETE FROM track_analysis WHERE track_id = ?;', [trackId]);
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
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
      for (final id in toDelete) {
        delTrack.execute([id]);
        delFts.execute([id]);
        delLyrics.execute([id]);
        delAnalysis.execute([id]);
      }
      delTrack.close();
      delFts.close();
      delLyrics.close();
      delAnalysis.close();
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
        bass_bins, vocal_bins, instrument_bins, beats_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
      jsonEncode(analysis.beatTimesMs),
    ]);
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
        for (final id in removedIds) {
          delTrack.execute([id]);
          delFts.execute([id]);
          delLyrics.execute([id]);
          delAnalysis.execute([id]);
        }
        delTrack.close();
        delFts.close();
        delLyrics.close();
        delAnalysis.close();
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
      for (final id in ids) {
        delTrack.execute([id]);
        delFts.execute([id]);
        delLyrics.execute([id]);
        delAnalysis.execute([id]);
      }
      delTrack.close();
      delFts.close();
      delLyrics.close();
      delAnalysis.close();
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
