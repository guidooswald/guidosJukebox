import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/artwork_resolver.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ArtworkResolver', () {
    late Directory tempDir;
    late Directory artDir;
    late JukeboxDatabase db;
    late File embeddedFile;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_art_test_');
      artDir = Directory(p.join(tempDir.path, 'artwork'))..createSync();
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
      embeddedFile = File(p.join(artDir.path, 't1.jpg'))
        ..writeAsBytesSync(Uint8List.fromList(List<int>.filled(700, 1)));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    Track makeTrack(String id, {String? artworkPath}) => Track(
          id: id,
          filePath: p.join(tempDir.path, '$id.mp3'),
          title: 'Test Song',
          artist: 'Test Artist',
          album: 'Test Album',
          genre: 'Pop',
          durationMs: 200000,
          artworkPath: artworkPath,
          addedAtMs: 1,
        );

    test('forceOnline false keeps embedded artwork without HTTP calls', () async {
      final track = makeTrack('t1', artworkPath: embeddedFile.path);
      db.upsertTracks([track]);

      var httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls++;
        return http.Response('', 404);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );
      final resolved = await resolver.resolveArtwork(
        track,
        allowOnlineLookup: true,
        forceOnline: false,
      );

      expect(resolved, embeddedFile.path);
      expect(httpCalls, 0);
    });

    test(
        'forceOnline true fetches online art over embedded art, caches _online file, and preserves embedded file',
        () async {
      final track = makeTrack('t1', artworkPath: embeddedFile.path);
      db.upsertTracks([track]);

      var httpCalls = 0;
      final fakeImage = Uint8List.fromList(List<int>.filled(800, 42));
      final client = MockClient((req) async {
        httpCalls++;
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'results': [
                {'artworkUrl100': 'https://cdn.example.com/100x100bb.jpg'},
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'cdn.example.com') {
          return http.Response.bytes(
            fakeImage,
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response('', 404);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );
      final resolved = await resolver.resolveArtwork(
        track,
        allowOnlineLookup: true,
        forceOnline: true,
      );

      expect(resolved, isNotNull);
      expect(ArtworkResolver.isOnlineArtworkPath(resolved), isTrue);
      expect(p.basename(resolved!), 't1_online.jpg');
      expect(File(resolved).existsSync(), isTrue);
      expect(embeddedFile.existsSync(), isTrue);
      expect(db.getTrackById('t1')?.artworkPath, resolved);
      expect(httpCalls, 2);

      // Reuses cached _online file without making any additional HTTP calls.
      final callsBefore = httpCalls;
      final second = await resolver.resolveArtwork(
        track,
        allowOnlineLookup: true,
        forceOnline: true,
      );
      expect(second, resolved);
      expect(httpCalls, callsBefore);
    });

    test('forceOnline true falls back to embedded art when online returns 404',
        () async {
      final track = makeTrack('t1', artworkPath: embeddedFile.path);
      db.upsertTracks([track]);

      final client = MockClient((_) async => http.Response('', 404));
      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );
      final resolved = await resolver.resolveArtwork(
        track,
        allowOnlineLookup: true,
        forceOnline: true,
      );

      expect(resolved, embeddedFile.path);
    });

    test('QueueGovernanceEngine.updateTrackArtwork updates matching entries in place',
        () {
      final engine = QueueGovernanceEngine();
      final t1 = makeTrack('t1', artworkPath: embeddedFile.path);
      final t2 = makeTrack('t2');
      engine.enqueue(track: t1, guestId: 'a', guestName: 'Alice', nowMs: 1);
      engine.enqueue(track: t2, guestId: 'b', guestName: 'Bob', nowMs: 2);

      final updated = engine.updateTrackArtwork('t1', 'C:/art/t1_online.jpg');
      expect(updated, 1);
      expect(engine.entries[0].track.artworkPath, 'C:/art/t1_online.jpg');
      expect(engine.entries[1].track.artworkPath, isNull);
    });
  });
}
