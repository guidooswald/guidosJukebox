import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/lyrics_data.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/lyrics_resolver.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  group('LyricsResolver', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_lyrics_test_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('upgrades unsynced embedded lyrics using synced LRCLIB match', () async {
      final track = Track(
        id: 't1',
        filePath: p.join(tempDir.path, 'wake_me_up.mp3'),
        title: 'Wake Me Up',
        artist: 'Avicii',
        album: 'True',
        genre: 'Electronic',
        durationMs: 247000,
        embeddedLyrics: 'Feeling my way through the darkness\nGuided by a beating heart',
        addedAtMs: 1,
      );
      db.upsertTracks([track]);

      var getCalls = 0;
      var searchCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/api/get') {
          getCalls++;
          // Return plain only on /api/get so resolver continues to /api/search for synced.
          return http.Response(
            jsonEncode({
              'trackName': 'Wake Me Up',
              'duration': 247.0,
              'plainLyrics': 'Feeling my way through the darkness',
            }),
            200,
          );
        }
        if (req.url.path == '/api/search') {
          searchCalls++;
          return http.Response(
            jsonEncode([
              {
                'trackName': 'Wake Me Up (Radio Edit)',
                'duration': 250.5, // within ±4.0s tolerance, radio edit allowed
                'syncedLyrics':
                    '[00:08.00] Feeling my way through the darkness\n[00:12.50] Guided by a beating heart\n[00:18.00] I cant tell where the journey will end',
              },
            ]),
            200,
          );
        }
        return http.Response('', 404);
      });

      final resolver = LyricsResolver(database: db, httpClient: client);
      final result = await resolver.resolve(track);

      expect(getCalls, 1);
      expect(searchCalls, 1);
      expect(result.isSynced, isTrue);
      expect(result.source, LyricsSource.lrclib);
      expect(result.lines.length, 3);

      final cached = db.getCachedLyrics(track.id);
      expect(cached, isNotNull);
      expect(cached!.isSynced, isTrue);
      expect(cached.source, LyricsSource.lrclib);
    });

    test('upgrades cached unsynced embedded lyrics once and falls back if unavailable', () async {
      final track = Track(
        id: 't2',
        filePath: p.join(tempDir.path, 'undeniable.mp3'),
        title: 'Undeniable',
        artist: 'Aysha',
        album: 'Single',
        genre: 'Pop',
        durationMs: 200000,
        embeddedLyrics: 'Line one\nLine two',
        addedAtMs: 2,
      );
      db.upsertTracks([track]);
      db.saveCachedLyrics(
        const LyricsData(
          trackId: 't2',
          source: LyricsSource.embedded,
          isSynced: false,
          lines: [],
          plainText: 'Line one\nLine two',
        ),
      );

      var httpCalls = 0;
      final client = MockClient((req) async {
        httpCalls++;
        return http.Response('[]', req.url.path == '/api/search' ? 200 : 404);
      });

      final resolver = LyricsResolver(database: db, httpClient: client);
      final first = await resolver.resolve(track);
      expect(first.hasLyrics, isTrue);
      expect(first.isSynced, isFalse);
      expect(first.source, LyricsSource.embedded);
      expect(first.plainText, 'Line one\nLine two');
      expect(httpCalls, 2); // /api/get + /api/search attempted once

      // Subsequent call in same session does not hammer LRCLIB again.
      final second = await resolver.resolve(track);
      expect(second.plainText, 'Line one\nLine two');
      expect(httpCalls, 2);
    });

    test('searchOnlineCandidates sorts synced first and falls back to q query',
        () async {
      final queriedParams = <Map<String, String>>[];
      final client = MockClient((req) async {
        queriedParams.add(req.url.queryParameters);
        if (req.url.queryParameters.containsKey('q')) {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'trackName': 'Song Plain',
                'artistName': 'Artist',
                'albumName': 'Album',
                'duration': 200.0,
                'plainLyrics': 'Hello world',
              },
              {
                'id': 2,
                'trackName': 'Song Synced Far',
                'artistName': 'Artist',
                'albumName': 'Album',
                'duration': 240.0,
                'syncedLyrics': '[00:01.00] Hello world',
              },
              {
                'id': 3,
                'trackName': 'Song Synced Close',
                'artistName': 'Artist',
                'albumName': 'Album',
                'duration': 201.0,
                'syncedLyrics': '[00:01.00] Hello close',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final resolver = LyricsResolver(database: db, httpClient: client);
      final result = await resolver.searchOnlineCandidates(
        title: 'Song',
        artist: 'Artist',
        album: 'Wrong Album',
        targetDurationMs: 200000,
      );

      expect(result.error, isNull);
      expect(queriedParams.length, 3); // structured+album, structured, q
      expect(result.candidates.map((c) => c.id).toList(), [3, 2, 1]);
    });

    test('searchOnlineCandidates reports HTTP, network, and empty errors',
        () async {
      final http500Client = MockClient(
        (_) async => http.Response('Server error', 500),
      );
      final r500 = await LyricsResolver(
        database: db,
        httpClient: http500Client,
      ).searchOnlineCandidates(title: 'Test');
      expect(r500.candidates, isEmpty);
      expect(r500.error, contains('HTTP 500'));

      final netClient = MockClient(
        (_) async => throw const SocketException('No route to host'),
      );
      final rNet = await LyricsResolver(
        database: db,
        httpClient: netClient,
      ).searchOnlineCandidates(title: 'Test');
      expect(rNet.candidates, isEmpty);
      expect(rNet.error, contains('Network error'));

      final emptyClient = MockClient((_) async => http.Response('[]', 200));
      final rEmpty = await LyricsResolver(
        database: db,
        httpClient: emptyClient,
      ).searchOnlineCandidates(title: 'Nonexistent', artist: 'Nobody');
      expect(rEmpty.candidates, isEmpty);
      expect(rEmpty.error, contains('No lyrics found'));
    });
  });
}
