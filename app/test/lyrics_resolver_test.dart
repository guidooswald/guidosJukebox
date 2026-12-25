import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/lyrics_data.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/lyrics_resolver.dart';
import 'package:guidos_jukebox/domain/track_metadata_parser.dart';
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
      expect(httpCalls, 4); // /api/get + combined + title-only + artist-only

      // Subsequent call in same session does not hammer LRCLIB again.
      final second = await resolver.resolve(track);
      expect(second.plainText, 'Line one\nLine two');
      expect(httpCalls, 4);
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

    test(
        'searchOnlineCandidates falls back to title-only and artist-only via q (never artist_name-only)',
        () async {
      final titleOnlyParams = <Map<String, String>>[];
      final titleOnlyClient = MockClient((req) async {
        final params = req.url.queryParameters;
        titleOnlyParams.add(params);
        if (params.containsKey('track_name') &&
            !params.containsKey('artist_name') &&
            !params.containsKey('album_name')) {
          return http.Response(
            jsonEncode([
              {
                'id': 11,
                'trackName': 'Midnight Sky',
                'artistName': 'Miley Cyrus',
                'albumName': 'Plastic Hearts',
                'duration': 223.0,
                'syncedLyrics': '[00:05.00] Yeah it is a long night',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final titleRes = await LyricsResolver(
        database: db,
        httpClient: titleOnlyClient,
      ).searchOnlineCandidates(
        title: 'Midnight Sky',
        artist: 'Wrong Artist',
      );
      expect(titleRes.error, isNull);
      expect(titleRes.notice, contains('title-only'));
      expect(titleRes.candidates.single.id, 11);
      expect(
        titleOnlyParams.any(
          (q) => q.containsKey('artist_name') && !q.containsKey('track_name'),
        ),
        isFalse,
      );

      final artistOnlyParams = <Map<String, String>>[];
      final artistOnlyClient = MockClient((req) async {
        final params = req.url.queryParameters;
        artistOnlyParams.add(params);
        if (params['q'] == 'Daft Punk') {
          return http.Response(
            jsonEncode([
              {
                'id': 22,
                'trackName': 'One More Time',
                'artistName': 'Daft Punk',
                'albumName': 'Discovery',
                'duration': 320.0,
                'syncedLyrics': '[00:10.00] One more time',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final artistRes = await LyricsResolver(
        database: db,
        httpClient: artistOnlyClient,
      ).searchOnlineCandidates(
        title: 'Wrong Title',
        artist: 'Daft Punk',
      );
      expect(artistRes.error, isNull);
      expect(artistRes.notice, contains('artist-only'));
      expect(artistRes.candidates.single.id, 22);
      expect(
        artistOnlyParams.any(
          (q) => q.containsKey('artist_name') && !q.containsKey('track_name'),
        ),
        isFalse,
      );
      expect(artistOnlyParams.last, {'q': 'Daft Punk'});
    });

    test(
        'searchOnlineCandidates with empty title and non-empty artist uses q only',
        () async {
      final queried = <Map<String, String>>[];
      final client = MockClient((req) async {
        queried.add(req.url.queryParameters);
        return http.Response(
          jsonEncode([
            {
              'id': 33,
              'trackName': 'Halo',
              'artistName': 'Beyonce',
              'albumName': 'I Am... Sasha Fierce',
              'duration': 261.0,
              'plainLyrics': 'Remember those walls I built',
            },
          ]),
          200,
        );
      });

      final res = await LyricsResolver(
        database: db,
        httpClient: client,
      ).searchOnlineCandidates(title: '   ', artist: 'Beyonce');

      expect(res.error, isNull);
      expect(res.notice, isNull);
      expect(queried, [
        {'q': 'Beyonce'},
      ]);
      expect(res.candidates.single.id, 33);
    });

    test(
        'resolve recovers synced lyrics via title-only and artist-only fallbacks while rejecting unrelated songs',
        () async {
      // 1. Title-only recovery when artist tag is wrong.
      final wrongArtistTrack = Track(
        id: 't_title_fb',
        filePath: p.join(tempDir.path, 'sky.mp3'),
        title: 'Midnight Sky',
        artist: 'Mislabelled DJ',
        album: 'Mix',
        genre: 'Pop',
        durationMs: 223000,
        addedAtMs: 3,
      );
      db.upsertTracks([wrongArtistTrack]);

      final titleClient = MockClient((req) async {
        if (req.url.path == '/api/get') {
          return http.Response('', 404);
        }
        if (req.url.path == '/api/search' &&
            req.url.queryParameters['track_name'] == 'Midnight Sky' &&
            !req.url.queryParameters.containsKey('artist_name')) {
          return http.Response(
            jsonEncode([
              {
                'trackName': 'Midnight Sky',
                'artistName': 'Miley Cyrus',
                'duration': 224.0,
                'syncedLyrics': '[00:05.00] I was born to run',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final titleRes = await LyricsResolver(
        database: db,
        httpClient: titleClient,
      ).resolve(wrongArtistTrack);
      expect(titleRes.isSynced, isTrue);
      expect(titleRes.source, LyricsSource.lrclib);

      // 2. Artist-only recovery when title has a typo.
      final typoTitleTrack = Track(
        id: 't_artist_fb',
        filePath: p.join(tempDir.path, 'bohemian.mp3'),
        title: 'Bohemian Rapsody',
        artist: 'Queen',
        album: 'Opera',
        genre: 'Rock',
        durationMs: 355000,
        addedAtMs: 4,
      );
      db.upsertTracks([typoTitleTrack]);

      final artistClient = MockClient((req) async {
        if (req.url.path == '/api/get') {
          return http.Response('', 404);
        }
        if (req.url.path == '/api/search' &&
            req.url.queryParameters['q'] == 'Queen') {
          return http.Response(
            jsonEncode([
              {
                'trackName': 'We Will Rock You',
                'artistName': 'Queen',
                'duration': 355.0,
                'syncedLyrics': '[00:01.00] Buddy you are a boy',
              },
              {
                'trackName': 'Bohemian Rhapsody',
                'artistName': 'Queen',
                'duration': 356.0,
                'syncedLyrics': '[00:01.00] Is this the real life',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final artistRes = await LyricsResolver(
        database: db,
        httpClient: artistClient,
      ).resolve(typoTitleTrack);
      expect(artistRes.isSynced, isTrue);
      expect(artistRes.lines.first.text, 'Is this the real life');

      // 3. Rejects unrelated song by same artist even when duration matches.
      final unrelatedTrack = Track(
        id: 't_reject',
        filePath: p.join(tempDir.path, 'other.mp3'),
        title: 'Completely Different Track',
        artist: 'Queen',
        album: 'Unknown',
        genre: 'Rock',
        durationMs: 355000,
        addedAtMs: 5,
      );
      db.upsertTracks([unrelatedTrack]);

      final rejectRes = await LyricsResolver(
        database: db,
        httpClient: artistClient,
      ).resolve(unrelatedTrack);
      expect(rejectRes.hasLyrics, isFalse);
    });

    test(
        'resolve and searchOnlineCandidates recover synced lyrics for sampler artist-in-title tags',
        () async {
      // 1. Recognized sampler artist ("Various Artists").
      final vaTrack = Track(
        id: 't_va_queen',
        filePath: p.join(tempDir.path, 'va_queen.mp3'),
        title: '04. Queen - Bohemian Rhapsody',
        artist: 'Various Artists',
        album: '80s Party Sampler',
        genre: 'Rock',
        durationMs: 355000,
        addedAtMs: 6,
      );
      db.upsertTracks([vaTrack]);

      final vaClient = MockClient((req) async {
        final params = req.url.queryParameters;
        if (req.url.path == '/api/get' &&
            params['artist_name'] == 'Queen' &&
            params['track_name'] == 'Bohemian Rhapsody') {
          return http.Response(
            jsonEncode({
              'trackName': 'Bohemian Rhapsody',
              'artistName': 'Queen',
              'duration': 355.0,
              'syncedLyrics': '[00:01.00] Is this the real life',
            }),
            200,
          );
        }
        return http.Response('[]', req.url.path == '/api/search' ? 200 : 404);
      });

      final vaRes = await LyricsResolver(
        database: db,
        httpClient: vaClient,
      ).resolve(vaTrack);
      expect(vaRes.isSynced, isTrue);
      expect(vaRes.lines.first.text, 'Is this the real life');

      // 2. Unrecognized sampler artist/album falls back to split (A-ha, Take On Me).
      final unknownSampler = Track(
        id: 't_unknown_sampler',
        filePath: p.join(tempDir.path, 'aha_sampler.mp3'),
        title: 'A-ha - Take On Me',
        artist: 'Mixmaster 99',
        album: 'Summer Special',
        genre: 'Pop',
        durationMs: 225000,
        addedAtMs: 7,
      );
      db.upsertTracks([unknownSampler]);

      final altClient = MockClient((req) async {
        final params = req.url.queryParameters;
        if (params['artist_name'] == 'A-ha' &&
            params['track_name'] == 'Take On Me') {
          final payload = {
            'id': 77,
            'trackName': 'Take On Me',
            'artistName': 'a-ha',
            'duration': 225.0,
            'syncedLyrics': '[00:10.00] Talking away',
          };
          if (req.url.path == '/api/get') {
            return http.Response(jsonEncode(payload), 200);
          }
          return http.Response(jsonEncode([payload]), 200);
        }
        return http.Response('[]', req.url.path == '/api/search' ? 200 : 404);
      });

      final altResolver = LyricsResolver(database: db, httpClient: altClient);
      final autoAlt = await altResolver.resolve(unknownSampler);
      expect(autoAlt.isSynced, isTrue);
      expect(autoAlt.lines.first.text, 'Talking away');

      final manualAlt = await altResolver.searchOnlineCandidates(
        title: 'A-ha - Take On Me',
        artist: 'Mixmaster 99',
        album: 'Summer Special',
      );
      expect(manualAlt.error, isNull);
      expect(manualAlt.candidates.single.id, 77);
      expect(manualAlt.notice, contains('A-ha'));

      // 3. Normal track with "- Part 2" keeps original artist & title.
      final partTrack = Track(
        id: 't_pink_floyd',
        filePath: p.join(tempDir.path, 'brick.mp3'),
        title: 'Another Brick in the Wall - Part 2',
        artist: 'Pink Floyd',
        album: 'The Wall',
        genre: 'Rock',
        durationMs: 239000,
        addedAtMs: 8,
      );
      db.upsertTracks([partTrack]);
      expect(
        TrackMetadataParser.splitArtistAndTitleFromTitle(partTrack.title),
        isNull,
      );
    });
  });
}
