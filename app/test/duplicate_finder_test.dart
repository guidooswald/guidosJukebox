import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/duplicate_finder.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:path/path.dart' as p;

void main() {
  group('DuplicateFinder', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_dup_test_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('computeDuplicateKey normalizes metadata and preserves distinct variants', () {
      final k1 = DuplicateFinder.computeDuplicateKey(
        title: '04. Avicii - Wake Me Up (Remastered 2021)',
        artist: 'Avicii feat. Aloe Blacc',
      );
      final k2 = DuplicateFinder.computeDuplicateKey(
        title: 'Wake Me Up (Radio Edit)',
        artist: 'Avicii',
      );
      expect(k1, isNotEmpty);
      expect(k1, k2);

      final kDiacritic = DuplicateFinder.computeDuplicateKey(
        title: 'Halo',
        artist: 'Beyoncé',
      );
      final kPlain = DuplicateFinder.computeDuplicateKey(
        title: 'Halo [320kbps]',
        artist: 'Beyonce',
      );
      expect(kDiacritic, kPlain);

      final kLive = DuplicateFinder.computeDuplicateKey(
        title: 'Wake Me Up (Live)',
        artist: 'Avicii',
      );
      final kRemix = DuplicateFinder.computeDuplicateKey(
        title: 'Wake Me Up (Club Remix)',
        artist: 'Avicii',
      );
      expect(kLive, isNot(k1));
      expect(kRemix, isNot(k1));
      expect(kLive, isNot(kRemix));

      expect(
        DuplicateFinder.computeDuplicateKey(
          title: 'Unknown Track',
          artist: 'Unknown Artist',
        ),
        isEmpty,
      );
    });

    test('computeQualityScore ranks lossless > higher bitrate > larger file size', () {
      final flacScore = DuplicateFinder.computeQualityScore(
        filePath: r'C:\music\song.flac',
        fileSizeBytes: 25 * 1024 * 1024,
        bitrateKbps: 900,
        durationMs: 200000,
      );
      final mp3High = DuplicateFinder.computeQualityScore(
        filePath: r'C:\music\song.mp3',
        fileSizeBytes: 8 * 1024 * 1024,
        bitrateKbps: 320,
        durationMs: 200000,
      );
      final mp3Low = DuplicateFinder.computeQualityScore(
        filePath: r'C:\music\song.mp3',
        fileSizeBytes: 3 * 1024 * 1024,
        bitrateKbps: 128,
        durationMs: 200000,
      );
      final mp3SameBig = DuplicateFinder.computeQualityScore(
        filePath: r'C:\music\song_a.mp3',
        fileSizeBytes: 9 * 1024 * 1024,
        bitrateKbps: 0,
        durationMs: 200000,
      );
      final mp3SameSmall = DuplicateFinder.computeQualityScore(
        filePath: r'C:\music\song_b.mp3',
        fileSizeBytes: 4 * 1024 * 1024,
        bitrateKbps: 0,
        durationMs: 200000,
      );

      expect(flacScore, greaterThan(mp3High));
      expect(mp3High, greaterThan(mp3Low));
      expect(mp3SameBig, greaterThan(mp3SameSmall));
    });

    test(
        'scanAndPersist groups copies, filters duplicates, paginates search, swaps with override, and prunes singletons',
        () async {
      final smallFile = File(p.join(tempDir.path, 'small.mp3'))
        ..writeAsBytesSync(Uint8List(4000));
      final bigFile = File(p.join(tempDir.path, 'big.mp3'))
        ..writeAsBytesSync(Uint8List(12000));
      final flacFile = File(p.join(tempDir.path, 'master.flac'))
        ..writeAsBytesSync(Uint8List(20000));
      final other1 = File(p.join(tempDir.path, 'other1.mp3'))
        ..writeAsBytesSync(Uint8List(5000));
      final other2 = File(p.join(tempDir.path, 'other2.mp3'))
        ..writeAsBytesSync(Uint8List(5000));

      db.upsertTracks([
        Track(
          id: 'dup_small',
          filePath: smallFile.path,
          title: 'Bohemian Rhapsody',
          artist: 'Queen',
          album: 'Mix',
          genre: 'Rock',
          durationMs: 355000,
          addedAtMs: 1,
        ),
        Track(
          id: 'dup_big',
          filePath: bigFile.path,
          title: 'Bohemian Rhapsody (Remastered)',
          artist: 'Queen',
          album: 'Opera',
          genre: 'Rock',
          durationMs: 355000,
          addedAtMs: 2,
        ),
        Track(
          id: 'dup_flac',
          filePath: flacFile.path,
          title: 'Bohemian Rhapsody',
          artist: 'Queen',
          album: 'Master',
          genre: 'Rock',
          durationMs: 355000,
          addedAtMs: 3,
        ),
        Track(
          id: 'other_1',
          filePath: other1.path,
          title: 'Alpha Song',
          artist: 'Artist A',
          album: 'A',
          genre: 'Pop',
          durationMs: 200000,
          addedAtMs: 4,
        ),
        Track(
          id: 'other_2',
          filePath: other2.path,
          title: 'Beta Song',
          artist: 'Artist B',
          album: 'B',
          genre: 'Pop',
          durationMs: 200000,
          addedAtMs: 5,
        ),
      ]);

      final result = await DuplicateFinder.scanAndPersist(db);
      expect(result.groupsFound, 1);
      expect(result.duplicateFiles, 2);

      final summary = db.getDuplicateSummary();
      expect(summary.groupCount, 1);
      expect(summary.extraFileCount, 2);

      final counts = db.getDuplicateCountsByTrackIds([
        'dup_flac',
        'dup_big',
        'dup_small',
        'other_1',
      ]);
      expect(counts['dup_flac'], 3);
      expect(counts['dup_big'], 3);
      expect(counts['dup_small'], 3);
      expect(counts.containsKey('other_1'), isFalse);

      // Default primary is the FLAC file.
      final copies = db.getDuplicatesForTrack('dup_small');
      expect(copies.length, 3);
      expect(copies.first.track.id, 'dup_flac');
      expect(copies.first.isPrimary, isTrue);

      // Filtered search hides the 2 non-primary duplicates; unfiltered shows all 5.
      final allPage1 = db.searchTracksPage('', limit: 2, offset: 0);
      expect(allPage1.totalCount, 5);
      expect(allPage1.tracks.length, 2);
      expect(allPage1.hasMore, isTrue);

      final allPage3 = db.searchTracksPage('', limit: 2, offset: 4);
      expect(allPage3.tracks.length, 1);
      expect(allPage3.hasMore, isFalse);

      final filteredPage = db.searchTracksPage(
        'Bohemian',
        limit: 10,
        offset: 0,
        excludeHiddenDuplicates: true,
      );
      expect(filteredPage.totalCount, 1);
      expect(filteredPage.tracks.single.id, 'dup_flac');

      // Manual swap persists across re-scan.
      expect(db.swapPreferredDuplicate(targetTrackId: 'dup_big'), isTrue);
      final afterSwap = db.searchTracksPage(
        'Bohemian',
        limit: 10,
        excludeHiddenDuplicates: true,
      );
      expect(afterSwap.tracks.single.id, 'dup_big');

      await DuplicateFinder.scanAndPersist(db);
      final afterRescan = db.getDuplicatesForTrack('dup_big');
      expect(afterRescan.first.track.id, 'dup_big');
      expect(afterRescan.first.isManualOverride, isTrue);

      // Deleting copies until only 1 remains prunes the singleton group.
      db.deleteTrack('dup_flac');
      expect(db.getDuplicateSummary().groupCount, 1);
      db.deleteTrack('dup_small');
      expect(db.getDuplicateSummary().groupCount, 0);
      expect(db.getDuplicatesForTrack('dup_big'), isEmpty);
    });

    test('QueueGovernanceEngine.replaceTrackInQueue swaps track preserving queue slot & votes', () {
      final engine = QueueGovernanceEngine();
      const oldTrack = Track(
        id: 'old_1',
        filePath: 'C:/music/old.mp3',
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        genre: 'Pop',
        durationMs: 200000,
        addedAtMs: 1,
      );
      const newTrack = Track(
        id: 'new_1',
        filePath: 'C:/music/new.flac',
        title: 'Song',
        artist: 'Artist',
        album: 'Master',
        genre: 'Pop',
        durationMs: 200000,
        addedAtMs: 2,
      );
      final res = engine.enqueue(
        track: oldTrack,
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 100,
      );
      final updated = engine.replaceTrackInQueue('old_1', newTrack);
      expect(updated, 1);
      expect(engine.entries.single.id, res.entry!.id);
      expect(engine.entries.single.guestId, 'alice');
      expect(engine.entries.single.track.id, 'new_1');
    });

    test('Guest Web UI includes Show More pagination hook', () {
      expect(EmbeddedWebPages.guestHtml, contains('loadMoreSearch'));
      expect(EmbeddedWebPages.guestHtml, contains('Show More'));
    });
  });
}
