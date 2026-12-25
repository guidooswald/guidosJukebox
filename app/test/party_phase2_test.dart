import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/party_curation.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Party Phase 2 & Stage Wi-Fi QR', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_party_p2_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    Track makeTrack(
      String id,
      String title, {
      String genre = 'Dance',
      String folder = 'main',
      int durationMs = 210000,
    }) =>
        Track(
          id: id,
          filePath: p.join(tempDir.path, folder, '$id.mp3'),
          title: title,
          artist: 'Artist $id',
          album: 'Album',
          genre: genre,
          durationMs: durationMs,
          addedAtMs: 1000,
        );

    test('PartyMood CRUD and getTracksForMood combine genres and folders', () {
      db.upsertTracks([
        makeTrack('t1', 'Club Anthem', genre: 'House', folder: 'a'),
        makeTrack('t2', 'Oldie Goldie', genre: 'Oldies', folder: 'party_picks'),
        makeTrack('t3', 'Quiet Folk', genre: 'Folk', folder: 'other'),
        makeTrack('t4', 'Xmas Carol', genre: 'Christmas', folder: 'party_picks'),
      ]);

      final mood = PartyMood(
        id: 'm_dance',
        name: 'Dance Floor',
        genres: const ['House'],
        folders: [p.join(tempDir.path, 'party_picks')],
      );
      db.upsertPartyMood(mood);

      final moods = db.listPartyMoods();
      expect(moods.length, 1);
      expect(moods.first.name, 'Dance Floor');

      final excl = db.addExclusion(
        type: ExclusionRuleType.genre,
        value: 'Christmas',
        scope: ExclusionScope.both,
      );
      final pool = db.getTracksForMood(mood, exclusions: [excl]);
      expect(pool.map((t) => t.id).toSet(), {'t1', 't2'});

      db.deletePartyMood('m_dance');
      expect(db.listPartyMoods(), isEmpty);
    });

    test('Exclusion rules filter searchTracksPage and getGenreCounts in SQL', () {
      db.upsertTracks([
        makeTrack('t1', 'Good Rock', genre: 'Rock', folder: 'music'),
        makeTrack('t2', 'Bad Track', genre: 'Rock', folder: 'music'),
        makeTrack('t3', 'Jingle', genre: 'Christmas', folder: 'music'),
        makeTrack('t4', 'Kids Song', genre: 'Pop', folder: 'kids'),
      ]);

      final rTrack = db.addExclusion(
        type: ExclusionRuleType.track,
        value: 't2',
        scope: ExclusionScope.both,
      );
      final rGenre = db.addExclusion(
        type: ExclusionRuleType.genre,
        value: 'christmas',
        scope: ExclusionScope.both,
      );
      final rFolder = db.addExclusion(
        type: ExclusionRuleType.folder,
        value: p.join(tempDir.path, 'kids'),
        scope: ExclusionScope.autoDjOnly,
      );

      final allRules = db.listExclusions();
      expect(allRules.length, 3);
      expect(allRules.where((e) => e.appliesToGuests).length, 2);

      // Guest view applies only scope == both
      final guestRules = [rTrack, rGenre];
      final guestPage = db.searchTracksPage('', exclusions: guestRules);
      expect(guestPage.tracks.map((t) => t.id).toSet(), {'t1', 't4'});
      final guestGenres = db.getGenreCounts(exclusions: guestRules);
      expect(guestGenres.map((g) => g.genre.toLowerCase()).toSet(), {'rock', 'pop'});

      // Auto-DJ applies all 3
      final djPage = db.searchTracksPage('', exclusions: [rTrack, rGenre, rFolder]);
      expect(djPage.tracks.map((t) => t.id).toList(), ['t1']);

      db.removeExclusion(rTrack.id);
      expect(db.listExclusions().length, 2);
    });

    test('QueueGovernanceEngine enforces duration cap, guest cap, and self-remove', () {
      final engine = QueueGovernanceEngine(
        maxGuestQueueSize: 2,
        maxTrackDurationSec: 300,
      );
      final tShort1 = makeTrack('s1', 'Short 1', durationMs: 180000);
      final tShort2 = makeTrack('s2', 'Short 2', durationMs: 200000);
      final tShort3 = makeTrack('s3', 'Short 3', durationMs: 200000);
      final tLong = makeTrack('l1', 'Epic Mix', durationMs: 600000);

      final longReject = engine.enqueue(track: tLong, guestId: 'g1', guestName: 'A');
      expect(longReject.accepted, isFalse);
      expect(longReject.rejectionReason, contains('max allowed'));

      final r1 = engine.enqueue(track: tShort1, guestId: 'g1', guestName: 'A');
      final r2 = engine.enqueue(track: tShort2, guestId: 'g1', guestName: 'A');
      expect(r1.accepted && r2.accepted, isTrue);

      final capReject = engine.enqueue(track: tShort3, guestId: 'g1', guestName: 'A');
      expect(capReject.accepted, isFalse);
      expect(capReject.rejectionReason, contains('2 songs waiting'));

      // Host override bypasses limits
      final override = engine.enqueue(
        track: tLong,
        guestId: 'g1',
        guestName: 'A',
        bypassLimits: true,
      );
      expect(override.accepted, isTrue);

      // Cannot remove locked #1 slot
      expect(engine.removeOwnEntry(entryId: r1.entry!.id, guestId: 'g1').ok, isFalse);
      // Cannot remove someone else's song
      expect(engine.removeOwnEntry(entryId: r2.entry!.id, guestId: 'g2').ok, isFalse);
      // Can remove own unlocked song
      expect(engine.removeOwnEntry(entryId: r2.entry!.id, guestId: 'g1').ok, isTrue);
    });

    test('PartyRecapStats aggregates stats and exports valid M3U and CSV', () {
      final stats = PartyRecapStats.fromEntries(
        sessionStartedAtMs: 1000,
        entries: const [
          SessionHistoryEntry(
            id: 2,
            trackId: 't2',
            title: 'Song, "Two"',
            artist: 'DJ B',
            album: 'Alb',
            genre: 'Pop',
            filePath: r'C:\music\two.mp3',
            durationMs: 185000,
            guestName: 'Sam',
            startedAtMs: 5000,
            wasSkipped: false,
          ),
          SessionHistoryEntry(
            id: 1,
            trackId: 't1',
            title: 'Song One',
            artist: 'DJ A',
            album: 'Alb',
            genre: 'House',
            filePath: r'C:\music\one.mp3',
            durationMs: 240000,
            guestName: 'Alex',
            startedAtMs: 2000,
            wasSkipped: true,
          ),
        ],
      );

      expect(stats.totalPlayed, 2);
      expect(stats.skippedCount, 1);
      expect(stats.uniqueGuests, 2);

      final m3u = stats.toM3u();
      expect(m3u, contains('#EXTM3U'));
      expect(m3u, contains('#EXTINF:185,DJ B - Song, "Two"'));
      expect(m3u, contains(r'C:\music\two.mp3'));

      final csv = stats.toCsv();
      expect(csv, contains('Played At,Title,Artist'));
      expect(csv, contains('"Song, ""Two"""'));
      expect(csv, contains('yes'));
    });

    test('Web UIs expose Stage Wi-Fi QR and Phase 2 controls', () {
      expect(EmbeddedWebPages.stageHtml, contains('id="stageWifiQrCard"'));
      expect(EmbeddedWebPages.stageHtml, contains('/api/wifi-qr.svg'));

      expect(EmbeddedWebPages.guestHtml, contains('id="skipVoteBtn"'));
      expect(EmbeddedWebPages.guestHtml, contains('/api/playback/vote-skip'));
      expect(EmbeddedWebPages.guestHtml, contains('window.removeOwn'));

      expect(EmbeddedWebPages.hostHtml, contains('id="pendingUploadsCard"'));
      expect(EmbeddedWebPages.hostHtml, contains('/api/host/export.m3u'));
      expect(EmbeddedWebPages.hostHtml, contains('id="moodSelect"'));
    });
  });
}
