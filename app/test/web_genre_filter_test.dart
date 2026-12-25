import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/duplicate_finder.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Web UI genre filter', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_web_genre_test_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
        'getGenreCounts groups case-insensitively and excludes hidden duplicates',
        () async {
      final f1 = File(p.join(tempDir.path, 'r1.mp3'))
        ..writeAsBytesSync(Uint8List(4000));
      final f2 = File(p.join(tempDir.path, 'r2.flac'))
        ..writeAsBytesSync(Uint8List(20000));
      final f3 = File(p.join(tempDir.path, 'r3.mp3'))
        ..writeAsBytesSync(Uint8List(8000));
      final f4 = File(p.join(tempDir.path, 'p1.mp3'))
        ..writeAsBytesSync(Uint8List(7000));
      final f5 = File(p.join(tempDir.path, 'p2.mp3'))
        ..writeAsBytesSync(Uint8List(7000));
      final f6 = File(p.join(tempDir.path, 'j1.mp3'))
        ..writeAsBytesSync(Uint8List(7000));
      final f7 = File(p.join(tempDir.path, 'empty.mp3'))
        ..writeAsBytesSync(Uint8List(7000));

      db.upsertTracks([
        Track(
          id: 'rock_dup_small',
          filePath: f1.path,
          title: 'Thunder',
          artist: 'ACDC',
          album: 'Live',
          genre: 'rock',
          durationMs: 240000,
          addedAtMs: 1,
        ),
        Track(
          id: 'rock_dup_flac',
          filePath: f2.path,
          title: 'Thunder',
          artist: 'ACDC',
          album: 'Master',
          genre: 'Rock',
          durationMs: 240000,
          addedAtMs: 2,
        ),
        Track(
          id: 'rock_unique',
          filePath: f3.path,
          title: 'Highway',
          artist: 'ACDC',
          album: 'Classic',
          genre: ' ROCK ',
          durationMs: 210000,
          addedAtMs: 3,
        ),
        Track(
          id: 'pop_1',
          filePath: f4.path,
          title: 'Neon Lights',
          artist: 'Artist P',
          album: 'P1',
          genre: 'Pop',
          durationMs: 190000,
          addedAtMs: 4,
        ),
        Track(
          id: 'pop_2',
          filePath: f5.path,
          title: 'Silver Sky',
          artist: 'Artist Q',
          album: 'P2',
          genre: 'pop',
          durationMs: 195000,
          addedAtMs: 5,
        ),
        Track(
          id: 'jazz_1',
          filePath: f6.path,
          title: 'Blue Note',
          artist: 'Miles',
          album: 'Kind',
          genre: 'Jazz',
          durationMs: 300000,
          addedAtMs: 6,
        ),
        Track(
          id: 'no_genre',
          filePath: f7.path,
          title: 'Untitled',
          artist: 'Unknown',
          album: '',
          genre: '   ',
          durationMs: 180000,
          addedAtMs: 7,
        ),
      ]);

      await DuplicateFinder.scanAndPersist(db);

      final allGenres = db.getGenreCounts();
      expect(allGenres.length, 3);
      expect(allGenres[0].genre.toLowerCase(), 'rock');
      expect(allGenres[0].count, 3);
      expect(allGenres[1].genre.toLowerCase(), 'pop');
      expect(allGenres[1].count, 2);
      expect(allGenres[2].genre.toLowerCase(), 'jazz');
      expect(allGenres[2].count, 1);

      final deduped = db.getGenreCounts(excludeHiddenDuplicates: true);
      expect(deduped.length, 3);
      // Rock drops from 3 -> 2 (primary + unique), tied with Pop; alphabetical tie-break.
      final byLower = {
        for (final g in deduped) g.genre.toLowerCase(): g.count,
      };
      expect(byLower['rock'], 2);
      expect(byLower['pop'], 2);
      expect(byLower['jazz'], 1);
      expect(deduped[0].genre.toLowerCase(), 'pop');
      expect(deduped[1].genre.toLowerCase(), 'rock');
    });

    test('searchTracksPage filters by genre, query+genre, and paginates', () {
      db.upsertTracks([
        Track(
          id: 'r1',
          filePath: r'C:\music\r1.mp3',
          title: 'Midnight Rider',
          artist: 'Alpha',
          album: 'A',
          genre: 'Rock',
          durationMs: 200000,
          addedAtMs: 1,
        ),
        Track(
          id: 'r2',
          filePath: r'C:\music\r2.mp3',
          title: 'Midnight Storm',
          artist: 'Bravo',
          album: 'B',
          genre: 'rock',
          durationMs: 200000,
          addedAtMs: 2,
        ),
        Track(
          id: 'r3',
          filePath: r'C:\music\r3.mp3',
          title: 'Sunrise',
          artist: 'Charlie',
          album: 'C',
          genre: 'Rock',
          durationMs: 200000,
          addedAtMs: 3,
        ),
        Track(
          id: 'p1',
          filePath: r'C:\music\p1.mp3',
          title: 'Midnight Pop',
          artist: 'Delta',
          album: 'D',
          genre: 'Pop',
          durationMs: 200000,
          addedAtMs: 4,
        ),
      ]);

      final genrePage1 = db.searchTracksPage('', genre: 'Rock', limit: 2, offset: 0);
      expect(genrePage1.totalCount, 3);
      expect(genrePage1.hasMore, isTrue);
      expect(genrePage1.tracks.map((t) => t.id).toList(), ['r1', 'r2']);

      final genrePage2 = db.searchTracksPage('', genre: 'Rock', limit: 2, offset: 2);
      expect(genrePage2.totalCount, 3);
      expect(genrePage2.hasMore, isFalse);
      expect(genrePage2.tracks.map((t) => t.id).toList(), ['r3']);

      final combined = db.searchTracksPage('Midnight', genre: 'Rock', limit: 10);
      expect(combined.totalCount, 2);
      expect(combined.hasMore, isFalse);
      expect(
        combined.tracks.map((t) => t.id).toSet(),
        {'r1', 'r2'},
      );
    });

    test('guestHtml includes genre filter button, popover, endpoint, and query param',
        () {
      const html = EmbeddedWebPages.guestHtml;
      expect(html, contains('id="genreFilterBtn"'));
      expect(html, contains('id="genrePopover"'));
      expect(html, contains('/api/library/genres'));
      expect(html, contains("'&genre=' + encodeURIComponent(selectedGenre)"));
      expect(html, contains('.hidden { display: none !important; }'));
      expect(html, contains('data-genre='));
    });
  });
}
