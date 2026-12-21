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

    Track makeTrack(
      String id, {
      String title = 'Test Song',
      String artist = 'Test Artist',
      String album = 'Test Album',
      String? artworkPath,
    }) =>
        Track(
          id: id,
          filePath: p.join(tempDir.path, '$id.mp3'),
          title: title,
          artist: artist,
          album: album,
          genre: 'Pop',
          durationMs: 200000,
          artworkPath: artworkPath,
          addedAtMs: 1,
        );

    test('forceOnline false keeps embedded artwork without HTTP calls',
        () async {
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
        'strict mode accepts matching artist+title, caches _online_strict file, and preserves embedded file',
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
                {
                  'artistName': 'Test Artist',
                  'trackName': 'Test Song (Remastered)',
                  'collectionName': 'Test Album',
                  'artworkUrl100': 'https://cdn.example.com/100x100bb.jpg',
                },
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
        strictMatch: true,
      );

      expect(resolved, isNotNull);
      expect(ArtworkResolver.isOnlineArtworkPath(resolved), isTrue);
      expect(ArtworkResolver.isStrictOnlineArtworkPath(resolved), isTrue);
      expect(p.basename(resolved!), 't1_online_strict.jpg');
      expect(File(resolved).existsSync(), isTrue);
      expect(embeddedFile.existsSync(), isTrue);
      expect(db.getTrackById('t1')?.artworkPath, resolved);
      expect(httpCalls, 2);

      // Reuses cached _online_strict file without extra HTTP calls.
      final callsBefore = httpCalls;
      final second = await resolver.resolveArtwork(
        track,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(second, resolved);
      expect(httpCalls, callsBefore);
    });

    test(
        'strict mode rejects mismatched artist/title and karaoke results and falls back to embedded art',
        () async {
      final track = makeTrack(
        't1',
        title: 'Midnight Runner',
        artist: 'Echoes',
        album: 'Top 100 Hits',
        artworkPath: embeddedFile.path,
      );
      db.upsertTracks([track]);

      var imageDownloads = 0;
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Karaoke Kings',
                  'trackName': 'Midnight Runner (In the Style of Echoes)',
                  'collectionName': 'Karaoke Party',
                  'artworkUrl100': 'https://cdn.example.com/karaoke.jpg',
                },
                {
                  'artistName': 'Wrong Band',
                  'trackName': 'Completely Different Song',
                  'collectionName': 'Other Album',
                  'artworkUrl100': 'https://cdn.example.com/wrong.jpg',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'musicbrainz.org') {
          return http.Response(
            jsonEncode({
              'recordings': [
                {
                  'score': 60,
                  'title': 'Wrong Song',
                  'artist-credit': [
                    {'name': 'Other Artist'},
                  ],
                  'releases': [
                    {'id': 'rel-1'},
                  ],
                },
              ],
            }),
            200,
          );
        }
        imageDownloads++;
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
        strictMatch: true,
      );

      expect(resolved, embeddedFile.path);
      expect(imageDownloads, 0);
    });

    test('non-strict mode skips karaoke junk while allowing looser matches',
        () async {
      final track = makeTrack(
        't1',
        title: 'Midnight Runner',
        artist: 'Echoes',
        artworkPath: embeddedFile.path,
      );
      db.upsertTracks([track]);

      final fakeImage = Uint8List.fromList(List<int>.filled(800, 9));
      String? downloadedUrl;
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Tribute Stars',
                  'trackName': 'Midnight Runner Karaoke Version',
                  'collectionName': 'Tribute Hits',
                  'artworkUrl100': 'https://cdn.example.com/karaoke.jpg',
                },
                {
                  'artistName': 'Echoes Remix Team',
                  'trackName': 'Runner Night',
                  'collectionName': 'Singles',
                  'artworkUrl100': 'https://cdn.example.com/loose.jpg',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'cdn.example.com') {
          downloadedUrl = req.url.toString();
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
        strictMatch: false,
      );

      expect(downloadedUrl, 'https://cdn.example.com/loose.jpg');
      expect(p.basename(resolved!), 't1_online.jpg');
      expect(ArtworkResolver.isStrictOnlineArtworkPath(resolved), isFalse);
    });

    test(
        'strict mode restores embedded artwork when replacing an older fuzzy _online cover with no strict match',
        () async {
      final fuzzyFile = File(p.join(artDir.path, 't1_online.jpg'))
        ..writeAsBytesSync(Uint8List.fromList(List<int>.filled(800, 5)));
      final track = makeTrack('t1', artworkPath: fuzzyFile.path);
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
        strictMatch: true,
      );

      expect(resolved, embeddedFile.path);
      expect(db.getTrackById('t1')?.artworkPath, embeddedFile.path);
    });

    test('QueueGovernanceEngine.updateTrackArtwork updates and clears entries',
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

      final cleared = engine.updateTrackArtwork('t1', null);
      expect(cleared, 1);
      expect(engine.entries[0].track.artworkPath, isNull);
    });

    test('searchOnlineCandidates returns iTunes candidates and surfaces errors',
        () async {
      final okClient = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Daft Punk',
                  'trackName': 'One More Time',
                  'collectionName': 'Discovery',
                  'artworkUrl100': 'https://cdn.example.com/100x100bb.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'recordings': <dynamic>[]}), 200);
      });
      final okRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: okClient,
      ).searchOnlineCandidates(artist: 'Daft Punk', title: 'One More Time');
      expect(okRes.error, isNull);
      expect(okRes.candidates.length, 1);
      expect(okRes.candidates.first.fullUrl,
          'https://cdn.example.com/600x600bb.jpg');
      expect(okRes.candidates.first.source, 'iTunes');

      final errClient = MockClient(
        (_) async => http.Response('err', 503),
      );
      final errRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: errClient,
      ).searchOnlineCandidates(artist: 'Daft Punk', title: 'One More Time');
      expect(errRes.candidates, isEmpty);
      expect(errRes.error, contains('503'));

      final emptyClient = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(jsonEncode({'results': <dynamic>[]}), 200);
        }
        return http.Response(jsonEncode({'recordings': <dynamic>[]}), 200);
      });
      final emptyRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: emptyClient,
      ).searchOnlineCandidates(artist: 'NoSuch', title: 'Track');
      expect(emptyRes.candidates, isEmpty);
      expect(emptyRes.error, contains('No cover art found'));
    });

    test(
        'downloadAndApplyCandidate saves manual cover, surfaces errors, and resolveArtwork preserves manual covers',
        () async {
      final track = makeTrack('t1', artworkPath: embeddedFile.path);
      db.upsertTracks([track]);

      const candidate = ArtworkCandidate(
        title: 'Test Song',
        artist: 'Test Artist',
        album: 'Test Album',
        previewUrl: 'https://cdn.example.com/300.jpg',
        fullUrl: 'https://cdn.example.com/600.jpg',
        source: 'iTunes',
      );

      final failClient = MockClient((_) async => http.Response('', 404));
      final failRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: failClient,
      ).downloadAndApplyCandidate(trackId: 't1', candidate: candidate);
      expect(failRes.path, isNull);
      expect(failRes.error, contains('HTTP 404'));

      final fakeImage = Uint8List.fromList(List<int>.filled(900, 77));
      var httpCallsAfterApply = 0;
      final okClient = MockClient((_) async {
        httpCallsAfterApply++;
        return http.Response.bytes(
          fakeImage,
          200,
          headers: {'content-type': 'image/png'},
        );
      });
      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: okClient,
      );
      final saved = await resolver.downloadAndApplyCandidate(
        trackId: 't1',
        candidate: candidate,
      );
      expect(saved.error, isNull);
      expect(saved.path, isNotNull);
      expect(ArtworkResolver.isManualArtworkPath(saved.path), isTrue);
      expect(db.getTrackById('t1')?.artworkPath, saved.path);

      httpCallsAfterApply = 0;
      final refreshedTrack = db.getTrackById('t1')!;
      final resolved = await resolver.resolveArtwork(
        refreshedTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(resolved, saved.path);
      expect(httpCallsAfterApply, 0);
    });

    test(
        'fuzzy matching handles artist-in-title and wrong album, picking true album over compilation',
        () async {
      final track = makeTrack(
        't1',
        title: '04. Avicii - Wake Me Up (Radio Edit)',
        artist: 'Avicii',
        album: 'Random Car Mix 2024',
      );
      db.upsertTracks([track]);

      String? capturedTerm;
      String? downloadedUrl;
      final fakeImage = Uint8List.fromList(List<int>.filled(900, 33));
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          capturedTerm = req.url.queryParameters['term'];
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Avicii',
                  'trackName': 'Wake Me Up',
                  'collectionName': 'Top 100 Summer Hits',
                  'artworkUrl100': 'https://cdn.example.com/comp_100x100bb.jpg',
                },
                {
                  'artistName': 'Avicii',
                  'trackName': 'Wake Me Up',
                  'collectionName': 'True',
                  'artworkUrl100': 'https://cdn.example.com/true_100x100bb.jpg',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'cdn.example.com') {
          downloadedUrl = req.url.toString();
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
        strictMatch: true,
      );

      // Should not duplicate "Avicii" in the search term.
      expect(capturedTerm, 'Avicii Wake Me Up');
      expect(downloadedUrl, 'https://cdn.example.com/true_600x600bb.jpg');
      expect(resolved, isNotNull);
      expect(ArtworkResolver.isStrictOnlineArtworkPath(resolved), isTrue);
    });

    test(
        'fuzzy matching supports partial album, diacritics, and typos, ranking best match first',
        () async {
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Queen',
                  'trackName': 'Another One',
                  'collectionName': 'Bravo Hits 99',
                  'artworkUrl100': 'https://cdn.example.com/wrong_100x100bb.jpg',
                },
                {
                  'artistName': 'Beyoncé',
                  'trackName': 'Halo',
                  'collectionName': 'I Am... Sasha Fierce',
                  'artworkUrl100': 'https://cdn.example.com/beyonce_100x100bb.jpg',
                },
                {
                  'artistName': 'Queen',
                  'trackName': 'Bohemian Rhapsody',
                  'collectionName': 'A Night at the Opera',
                  'artworkUrl100': 'https://cdn.example.com/queen_100x100bb.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'recordings': <dynamic>[]}), 200);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );

      final typoRes = await resolver.searchOnlineCandidates(
        artist: 'Quee',
        title: 'Bohemian Rapsody',
        album: 'Night Opera',
      );
      expect(typoRes.error, isNull);
      expect(typoRes.candidates.first.fullUrl,
          'https://cdn.example.com/queen_600x600bb.jpg');
      expect(typoRes.candidates.first.matchScore, greaterThan(0.75));

      final diacriticRes = await resolver.searchOnlineCandidates(
        artist: 'Beyonce',
        title: 'Halo',
        album: 'Sasha',
      );
      expect(diacriticRes.error, isNull);
      expect(diacriticRes.candidates.first.fullUrl,
          'https://cdn.example.com/beyonce_600x600bb.jpg');
      expect(diacriticRes.candidates.first.matchScore, greaterThan(0.75));
    });
  });
}
