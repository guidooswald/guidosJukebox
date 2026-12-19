import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/lyrics_data.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/core/models/track_analysis.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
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
  });
}
