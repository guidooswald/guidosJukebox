import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/queue_entry.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/core/qr_svg_builder.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Party Phase 1', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_party_p1_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    Track makeTrack(String id, String title) => Track(
          id: id,
          filePath: p.join(tempDir.path, '$id.mp3'),
          title: title,
          artist: 'Artist $id',
          album: 'Album',
          genre: 'Dance',
          durationMs: 210000,
          addedAtMs: 1000,
        );

    test('persists session queue & playback and skips deleted tracks', () {
      final t1 = makeTrack('t1', 'First');
      final t2 = makeTrack('t2', 'Second');
      final deleted = makeTrack('t3', 'Deleted');
      db.upsertTracks([t1, t2]);

      db.saveSessionQueue([
        QueueEntry(
          id: 'q_10',
          track: t1,
          guestId: 'g1',
          guestName: 'Alex',
          roundIndex: 1,
          voteScore: 2,
          voterIds: const {'g2', 'g3'},
          isAutoDj: false,
          createdAtMs: 100,
        ),
        QueueEntry(
          id: 'autodj_99',
          track: t2,
          guestId: 'auto_dj',
          guestName: 'Auto-DJ',
          roundIndex: 1,
          voteScore: 0,
          voterIds: const {},
          isAutoDj: true,
          createdAtMs: 150,
        ),
        QueueEntry(
          id: 'q_11',
          track: deleted,
          guestId: 'g2',
          guestName: 'Sam',
          roundIndex: 2,
          voteScore: 0,
          voterIds: const {},
          isAutoDj: false,
          createdAtMs: 200,
        ),
        QueueEntry(
          id: 'q_12',
          track: t2,
          guestId: 'g2',
          guestName: 'Sam',
          roundIndex: 2,
          voteScore: 1,
          voterIds: const {'g1'},
          isAutoDj: false,
          createdAtMs: 250,
        ),
      ]);

      final restored = db.loadSessionQueue();
      expect(restored.length, 2);
      expect(restored[0].id, 'q_10');
      expect(restored[0].guestName, 'Alex');
      expect(restored[0].voteScore, 2);
      expect(restored[0].voterIds, {'g2', 'g3'});
      expect(restored[1].id, 'q_12');
      expect(restored[1].track.id, 't2');

      db.saveSessionPlayback(
        trackId: 't1',
        requestedBy: 'Alex',
        positionMs: 42000,
      );
      final playback = db.loadSessionPlayback();
      expect(playback.trackId, 't1');
      expect(playback.requestedBy, 'Alex');
      expect(playback.positionMs, 42000);
    });

    test('restoreEntries avoids ID collisions and moveEntry reorders explicitly',
        () {
      final t1 = makeTrack('t1', 'One');
      final t2 = makeTrack('t2', 'Two');
      final t3 = makeTrack('t3', 'Three');
      final t4 = makeTrack('t4', 'Four');

      final engine = QueueGovernanceEngine();
      engine.restoreEntries([
        QueueEntry(
          id: 'q_15',
          track: t1,
          guestId: 'g1',
          guestName: 'A',
          roundIndex: 1,
          voteScore: 0,
          voterIds: const {},
          isAutoDj: false,
          createdAtMs: 1,
        ),
        QueueEntry(
          id: 'q_16',
          track: t2,
          guestId: 'g2',
          guestName: 'B',
          roundIndex: 1,
          voteScore: 0,
          voterIds: const {},
          isAutoDj: false,
          createdAtMs: 2,
        ),
        QueueEntry(
          id: 'q_17',
          track: t3,
          guestId: 'g3',
          guestName: 'C',
          roundIndex: 1,
          voteScore: 0,
          voterIds: const {},
          isAutoDj: false,
          createdAtMs: 3,
        ),
      ]);

      final res = engine.enqueue(track: t4, guestId: 'g4', guestName: 'D');
      expect(res.accepted, isTrue);
      expect(res.entry!.id, 'q_18');

      expect(engine.moveEntry('q_17', direction: 'up'), isTrue);
      expect(
        engine.entries.map((e) => e.id).toList(),
        ['q_15', 'q_17', 'q_16', 'q_18'],
      );
      expect(engine.moveEntry('q_15', direction: 'down'), isTrue);
      expect(
        engine.entries.map((e) => e.id).toList(),
        ['q_17', 'q_15', 'q_16', 'q_18'],
      );
      expect(engine.moveEntry('q_18', direction: 'top'), isTrue);
      expect(
        engine.entries.map((e) => e.id).toList(),
        ['q_18', 'q_17', 'q_15', 'q_16'],
      );
    });

    test('buildWifiQrPayload escapes special characters and printable poster shows 2 steps',
        () {
      final wpa = buildWifiQrPayload(
        ssid: r'Home;Wi:Fi,1\A',
        password: r'p@ss;word:1,2\3',
        security: 'WPA',
      );
      expect(
        wpa,
        r'WIFI:T:WPA;S:Home\;Wi\:Fi\,1\\A;P:p@ss\;word\:1\,2\\3;;',
      );

      final open = buildWifiQrPayload(
        ssid: 'PartyGuest',
        password: 'ignored',
        security: 'NOPASS',
      );
      expect(open, 'WIFI:T:nopass;S:PartyGuest;P:;;');

      final poster = buildPrintableQrHtml(
        lanUrl: 'http://192.168.1.10:8765/',
        stageUrl: 'http://192.168.1.10:8765/stage',
        uploadsEnabled: true,
        wifiSsid: 'PartyGuest',
        wifiPassword: 'secret',
        wifiSecurity: 'WPA',
      );
      expect(poster, contains('Step 1'));
      expect(poster, contains('Step 2'));
      expect(poster, contains('PartyGuest'));
    });

    test('hostHtml and stageHtml contain required Phase 1 endpoints and banner',
        () {
      const host = EmbeddedWebPages.hostHtml;
      expect(host, contains('/api/host/auth'));
      expect(host, contains('/api/host/state'));
      expect(host, contains('/api/host/playback'));
      expect(host, contains('/api/host/announce'));
      expect(host, contains('Host Console'));

      const stage = EmbeddedWebPages.stageHtml;
      expect(stage, contains('id="announcementBanner"'));
      expect(stage, contains('syncAnnouncement'));
    });
  });
}
