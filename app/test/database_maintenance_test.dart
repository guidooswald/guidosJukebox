import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/lyrics_data.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/core/models/track_analysis.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:path/path.dart' as p;

void main() {
  group('JukeboxDatabase maintenance & stats', () {
    late Directory tempDir;
    late Directory artDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_maint_test_');
      artDir = Directory(p.join(tempDir.path, 'artwork'))..createSync();
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));

      File(p.join(artDir.path, 'cover1.jpg'))
          .writeAsBytesSync(Uint8List(1024));

      db.upsertTracks([
        Track(
          id: 't1',
          filePath: r'D:\music\Rock\track1.mp3',
          title: 'Track One',
          artist: 'Artist A',
          album: 'Album A',
          genre: 'Rock',
          durationMs: 200000,
          artworkPath: p.join(artDir.path, 'cover1.jpg'),
          addedAtMs: 1,
        ),
        Track(
          id: 't2',
          filePath: r'D:\music\Jazz\track2.flac',
          title: 'Track Two',
          artist: 'Artist B',
          album: 'Album B',
          genre: 'Jazz',
          durationMs: 210000,
          addedAtMs: 2,
        ),
      ]);
      db.saveCachedLyrics(
        const LyricsData(
          trackId: 't1',
          source: LyricsSource.embedded,
          isSynced: false,
          lines: [],
          plainText: 'hello world',
        ),
      );
      db.saveTrackAnalysis(
        TrackAnalysis(
          trackId: 't1',
          fileMtimeMs: 1,
          durationMs: 200000,
          bpm: 120,
          beatStartMs: 2000,
          beatEndMs: 195000,
          bassBins: Uint8List(8),
          vocalBins: Uint8List(8),
          instrumentBins: Uint8List(8),
          beatTimesMs: const [2000, 2500],
        ),
      );
      db.recordPlayHistory(trackId: 't1', guestName: 'Alice');
      db.setSetting('theme_id', 'studio-dark');
      db.setSetting('blend_sec', '8.0');
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('getStats reports accurate counts, format breakdown, and artwork size', () {
      final stats = db.getStats(artworkDirectory: artDir);
      expect(stats.trackCount, 2);
      expect(stats.ftsCount, 2);
      expect(stats.lyricsCacheCount, 1);
      expect(stats.trackAnalysisCount, 1);
      expect(stats.playHistoryCount, 1);
      expect(stats.tracksWithArtworkCount, 1);
      expect(stats.artworkCacheFiles, 1);
      expect(stats.artworkCacheBytes, 1024);
      expect(stats.formatBreakdown['MP3'], 1);
      expect(stats.formatBreakdown['FLAC'], 1);
      expect(stats.dbSizeBytes, greaterThan(0));
      expect(stats.indexedFolders, [r'D:\music']);
    });

    test('recordScannedFolder deduplicates case-insensitively on Windows', () {
      db.recordScannedFolder(r'D:\Music');
      db.recordScannedFolder(r'D:\music');
      db.recordScannedFolder(r'E:\Party');
      final folders = db.getScannedFolders();
      expect(folders.length, 2);
    });

    test('cache clearing and FTS rebuild work accurately', () {
      expect(db.clearLyricsCache(), 1);
      expect(db.clearAnalysisCache(), 1);
      expect(db.clearPlayHistory(), 1);

      final rebuilt = db.rebuildFtsAndVacuum();
      expect(rebuilt, 2);
      expect(db.searchTracks('Track One').length, 1);

      final after = db.getStats(artworkDirectory: artDir);
      expect(after.lyricsCacheCount, 0);
      expect(after.trackAnalysisCount, 0);
      expect(after.playHistoryCount, 0);
      expect(after.ftsCount, 2);
    });

    test('purgeEntireLibrary wipes library and artwork but preserves settings', () {
      db.recordScannedFolder(r'D:\music');
      db.purgeEntireLibrary(artworkDirectory: artDir);

      final after = db.getStats(artworkDirectory: artDir);
      expect(after.trackCount, 0);
      expect(after.ftsCount, 0);
      expect(after.lyricsCacheCount, 0);
      expect(after.trackAnalysisCount, 0);
      expect(after.playHistoryCount, 0);
      expect(after.artworkCacheFiles, 0);
      expect(after.indexedFolders, isEmpty);

      // Host preferences stay intact.
      expect(db.getSetting('theme_id'), 'studio-dark');
      expect(db.getSetting('blend_sec'), '8.0');
    });

    test('genre and directory counts and combined search filters work', () {
      final genres = db.getGenreCounts();
      expect(genres.length, 2);
      expect(genres.map((g) => g.genre).toSet(), {'Rock', 'Jazz'});

      final dirs = db.getDirectoryCounts();
      expect(dirs.length, 2);
      expect(dirs.map((d) => d.directory).toSet(), {
        r'D:\music\Jazz',
        r'D:\music\Rock',
      });

      final rockOnly = db.searchTracks('', genre: 'rock');
      expect(rockOnly.map((t) => t.id).toList(), ['t1']);

      final jazzDir = db.searchTracks('', directory: r'D:\music\Jazz');
      expect(jazzDir.map((t) => t.id).toList(), ['t2']);

      final combined = db.searchTracks(
        'Track',
        genre: 'Jazz',
        directory: r'D:\music\Jazz',
      );
      expect(combined.map((t) => t.id).toList(), ['t2']);

      final mismatch = db.searchTracks(
        'Track',
        genre: 'Rock',
        directory: r'D:\music\Jazz',
      );
      expect(mismatch, isEmpty);
    });

    test('Track.hasEmbeddedLyrics detects non-empty embedded lyrics', () {
      final withLyrics = Track(
        id: 'l1',
        filePath: 'a.mp3',
        title: 'With',
        artist: 'A',
        album: '',
        genre: '',
        durationMs: 1000,
        embeddedLyrics: 'Verse 1 line',
        addedAtMs: 1,
      );
      final blankLyrics = Track(
        id: 'l2',
        filePath: 'b.mp3',
        title: 'Blank',
        artist: 'A',
        album: '',
        genre: '',
        durationMs: 1000,
        embeddedLyrics: '   ',
        addedAtMs: 1,
      );
      final noLyrics = Track(
        id: 'l3',
        filePath: 'c.mp3',
        title: 'None',
        artist: 'A',
        album: '',
        genre: '',
        durationMs: 1000,
        addedAtMs: 1,
      );
      expect(withLyrics.hasEmbeddedLyrics, isTrue);
      expect(blankLyrics.hasEmbeddedLyrics, isFalse);
      expect(noLyrics.hasEmbeddedLyrics, isFalse);
    });

    test(
        'isPathUnderFolder, countTracksInFolder, and removeFolder respect path boundaries and clean caches',
        () {
      expect(
        JukeboxDatabase.isPathUnderFolder(
          r'D:\music\Rock\track1.mp3',
          r'D:\music',
        ),
        isTrue,
      );
      expect(
        JukeboxDatabase.isPathUnderFolder(
          r'D:\music2\track9.mp3',
          r'D:\music',
        ),
        isFalse,
      );

      db.upsertTracks([
        const Track(
          id: 't3',
          filePath: r'D:\music2\Other\track3.mp3',
          title: 'Track Three',
          artist: 'Artist C',
          album: 'Album C',
          genre: 'Pop',
          durationMs: 180000,
          addedAtMs: 3,
        ),
      ]);
      File(p.join(artDir.path, 't1.jpg')).writeAsBytesSync(Uint8List(256));
      File(p.join(artDir.path, 't1_online_strict.jpg'))
          .writeAsBytesSync(Uint8List(256));
      File(p.join(artDir.path, 't3.jpg')).writeAsBytesSync(Uint8List(256));

      db.recordScannedFolder(r'D:\music');
      db.recordScannedFolder(r'D:\music2');

      expect(db.countTracksInFolder(r'D:\music'), 2);
      expect(db.countTracksInFolder(r'D:\music2'), 1);

      final result = db.removeFolder(r'D:\music', artworkDirectory: artDir);
      expect(result.removedTracks, 2);
      expect(result.removedTrackIds.toSet(), {'t1', 't2'});

      // Prefix-similar folder D:\music2 and its artwork stay untouched.
      expect(db.countTracks(), 1);
      expect(db.getTrackById('t3'), isNotNull);
      expect(db.getTrackById('t1'), isNull);
      expect(db.getCachedLyrics('t1'), isNull);
      expect(db.getTrackAnalysis('t1', 1), isNull);
      expect(db.searchTracks('Track One'), isEmpty);
      expect(db.searchTracks('Track Three').length, 1);
      expect(db.getScannedFolders(), [r'D:\music2']);
      expect(File(p.join(artDir.path, 't1.jpg')).existsSync(), isFalse);
      expect(
        File(p.join(artDir.path, 't1_online_strict.jpg')).existsSync(),
        isFalse,
      );
      expect(File(p.join(artDir.path, 't3.jpg')).existsSync(), isTrue);
      // Host settings stay intact.
      expect(db.getSetting('theme_id'), 'studio-dark');
    });

    test('getRecentPlayTimestamps and getTrackIdsWithCachedLyrics return accurate subsets', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final recent = db.getRecentPlayTimestamps(sinceMs: nowMs - 60000);
      expect(recent.containsKey('t1'), isTrue);
      expect(recent.containsKey('t2'), isFalse);

      // Future cutoff excludes historical plays.
      expect(db.getRecentPlayTimestamps(sinceMs: nowMs + 60000), isEmpty);

      db.saveCachedLyrics(LyricsData.empty('t2'));
      final withLyrics = db.getTrackIdsWithCachedLyrics(['t1', 't2', 'missing']);
      expect(withLyrics, {'t1'});
    });

    test('purgeInvalidTrackPaths removes junk paths without touching disk', () {
      db.upsertTracks([
        const Track(
          id: 'bad_appledouble',
          filePath: r'Z:\unplugged\._ghost.mp3',
          title: 'Ghost',
          artist: 'Unknown',
          album: '',
          genre: '',
          durationMs: 1000,
          addedAtMs: 10,
        ),
        const Track(
          id: 'bad_ext',
          filePath: r'Z:\unplugged\readme.txt',
          title: 'Readme',
          artist: 'Unknown',
          album: '',
          genre: '',
          durationMs: 1000,
          addedAtMs: 11,
        ),
        const Track(
          id: 'valid_unplugged',
          filePath: r'Z:\unplugged\real_song.mp3',
          title: 'Real Song',
          artist: 'Artist X',
          album: '',
          genre: 'Rock',
          durationMs: 180000,
          addedAtMs: 12,
        ),
      ]);

      final removed = db.purgeInvalidTrackPaths();
      expect(removed, 2);
      expect(db.getTrackById('bad_appledouble'), isNull);
      expect(db.getTrackById('bad_ext'), isNull);
      // Existing fixtures (t1, t2) and valid unplugged track stay intact.
      expect(db.getTrackById('valid_unplugged'), isNotNull);
      expect(db.getTrackById('t1'), isNotNull);
      expect(db.getTrackById('t2'), isNotNull);
    });

    test('Stage Web UI renders 3 upcoming lyric lines', () {
      expect(EmbeddedWebPages.stageHtml, contains('id="lNext1"'));
      expect(EmbeddedWebPages.stageHtml, contains('id="lNext2"'));
      expect(EmbeddedWebPages.stageHtml, contains('id="lNext3"'));
    });

    test('Guest Web UI includes reload button, 60s auto-reload, and visibility resync', () {
      expect(EmbeddedWebPages.guestHtml, contains('id="reloadBtn"'));
      expect(EmbeddedWebPages.guestHtml, contains('async function reloadAll('));
      expect(EmbeddedWebPages.guestHtml, contains('const AUTO_RELOAD_MS = 60000;'));
      expect(EmbeddedWebPages.guestHtml, contains('visibilitychange'));
    });
  });
}
