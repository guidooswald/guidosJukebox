import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/artwork_resolver.dart';
import 'package:guidos_jukebox/domain/track_metadata_parser.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

Uint8List _fakeJpeg(int length, int fill) {
  final out = Uint8List.fromList(List<int>.filled(length, fill));
  out[0] = 0xFF;
  out[1] = 0xD8;
  out[2] = 0xFF;
  out[3] = 0xE0;
  return out;
}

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
      final fakeImage = _fakeJpeg(800, 42);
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
        if (req.url.host == 'api.deezer.com') {
          return http.Response(jsonEncode({'data': <dynamic>[]}), 200);
        }
        if (req.url.host == 'www.theaudiodb.com') {
          return http.Response(jsonEncode({'album': null}), 200);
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

      final fakeImage = _fakeJpeg(800, 9);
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

      final fakeImage = _fakeJpeg(900, 77);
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
      final fakeImage = _fakeJpeg(900, 33);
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

    test(
        'searchOnlineCandidates falls back to title-only then artist-only with notice, and skips fallbacks on HTTP 503',
        () async {
      // 1. Title-only fallback when artist is wrong.
      final titleClient = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com' &&
            req.url.queryParameters['term'] == 'Midnight Sky' &&
            req.url.queryParameters['entity'] == 'song') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Miley Cyrus',
                  'trackName': 'Midnight Sky',
                  'collectionName': 'Plastic Hearts',
                  'artworkUrl100': 'https://cdn.example.com/sky_100x100bb.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode(
            req.url.host == 'itunes.apple.com'
                ? {'results': <dynamic>[]}
                : {'recordings': <dynamic>[]},
          ),
          200,
        );
      });

      final titleRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: titleClient,
      ).searchOnlineCandidates(
        artist: 'Wrong Artist',
        title: 'Midnight Sky',
      );
      expect(titleRes.error, isNull);
      expect(titleRes.notice, contains('title-only'));
      expect(
        titleRes.candidates.single.fullUrl,
        'https://cdn.example.com/sky_600x600bb.jpg',
      );

      // 2. Artist-only fallback when title is wrong.
      final artistClient = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com' &&
            req.url.queryParameters['term'] == 'Daft Punk' &&
            req.url.queryParameters['entity'] == 'album') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'artistName': 'Daft Punk',
                  'collectionName': 'Discovery',
                  'artworkUrl100': 'https://cdn.example.com/disc_100x100bb.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode(
            req.url.host == 'itunes.apple.com'
                ? {'results': <dynamic>[]}
                : {'recordings': <dynamic>[]},
          ),
          200,
        );
      });

      final artistRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: artistClient,
      ).searchOnlineCandidates(
        artist: 'Daft Punk',
        title: 'Wrong Title',
      );
      expect(artistRes.error, isNull);
      expect(artistRes.notice, contains('artist-only'));
      expect(
        artistRes.candidates.single.fullUrl,
        'https://cdn.example.com/disc_600x600bb.jpg',
      );

      // 3. No fallback queries when backends return HTTP 503.
      final seenTerms = <String>[];
      final errClient = MockClient((req) async {
        final q = req.url.queryParameters['term'] ??
            req.url.queryParameters['q'] ??
            req.url.queryParameters['query'] ??
            req.url.queryParameters['s'];
        seenTerms.add('${req.url.host}:$q');
        return http.Response('unavailable', 503);
      });
      final errRes = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: errClient,
      ).searchOnlineCandidates(artist: 'Daft Punk', title: 'One More Time');
      expect(errRes.candidates, isEmpty);
      expect(errRes.notice, isNull);
      expect(errRes.error, contains('503'));
      // Only combined queries (no title-only or artist-only fallback retries on 503).
      expect(
        seenTerms.every(
          (t) =>
              t.contains('Daft Punk One More Time') ||
              (t.startsWith('musicbrainz.org:') &&
                  t.contains('Daft Punk') &&
                  t.contains('One More Time')) ||
              t == 'www.theaudiodb.com:Daft Punk',
        ),
        isTrue,
        reason: 'Unexpected fallback query on 503: $seenTerms',
      );
    });

    test('resolveArtwork recovers cover art via title-only and artist-only fallbacks',
        () async {
      final fakeImage = _fakeJpeg(800, 55);

      // 1. Strict mode recovers via title-only fallback when artist tag is wrong
      //    but title + specific album both match.
      final wrongArtistTrack = makeTrack(
        't_art_title_fb',
        title: 'Midnight Sky',
        artist: 'Wrong Artist',
        album: 'Plastic Hearts',
      );
      db.upsertTracks([wrongArtistTrack]);

      final titleClient = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          if (req.url.queryParameters['term'] == 'Midnight Sky' &&
              req.url.queryParameters['entity'] == 'song') {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'artistName': 'Miley Cyrus',
                    'trackName': 'Midnight Sky',
                    'collectionName': 'Plastic Hearts',
                    'artworkUrl100': 'https://cdn.example.com/sky_100x100bb.jpg',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'results': <dynamic>[]}), 200);
        }
        if (req.url.host == 'cdn.example.com') {
          return http.Response.bytes(
            fakeImage,
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response(jsonEncode({'recordings': <dynamic>[]}), 200);
      });

      final titleResolved = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: titleClient,
      ).resolveArtwork(
        wrongArtistTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(titleResolved, isNotNull);
      expect(ArtworkResolver.isStrictOnlineArtworkPath(titleResolved), isTrue);

      // 2. Non-strict mode recovers via artist-only fallback when title is wrong.
      final wrongTitleTrack = makeTrack(
        't_art_artist_fb',
        title: 'Completely Wrong',
        artist: 'Daft Punk',
        album: '',
      );
      db.upsertTracks([wrongTitleTrack]);

      final artistClient = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          if (req.url.queryParameters['term'] == 'Daft Punk' &&
              req.url.queryParameters['entity'] == 'song') {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'artistName': 'Daft Punk',
                    'trackName': 'One More Time',
                    'collectionName': 'Discovery',
                    'artworkUrl100': 'https://cdn.example.com/disc_100x100bb.jpg',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'results': <dynamic>[]}), 200);
        }
        if (req.url.host == 'cdn.example.com') {
          return http.Response.bytes(
            fakeImage,
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response(jsonEncode({'recordings': <dynamic>[]}), 200);
      });

      final artistResolved = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: artistClient,
      ).resolveArtwork(
        wrongTitleTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: false,
      );
      expect(artistResolved, isNotNull);
      expect(p.basename(artistResolved!), 't_art_artist_fb_online.jpg');

      // 3. Strict mode rejects single-field title match when artist AND album are wrong.
      final strictRejectTrack = makeTrack(
        't_art_strict_reject',
        title: 'Midnight Sky',
        artist: 'Completely Wrong Artist',
        album: 'Random Mix',
      );
      db.upsertTracks([strictRejectTrack]);

      final strictRejectResolved = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: titleClient,
      ).resolveArtwork(
        strictRejectTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(strictRejectResolved, isNull);
    });

    test(
        'iTunes DE storefront fallback recovers German catalog tracks when US returns empty',
        () async {
      final track = makeTrack(
        't_de_song',
        title: 'Bleibt alles anders',
        artist: 'Herbert Grönemeyer',
        album: 'Bleibt alles anders',
      );
      db.upsertTracks([track]);

      final fakeImage = _fakeJpeg(800, 77);
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          if (req.url.queryParameters['country'] == 'DE') {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'artistName': 'Herbert Grönemeyer',
                    'trackName': 'Bleibt alles anders',
                    'collectionName': 'Bleibt alles anders',
                    'artworkUrl100': 'https://cdn.example.com/de_100x100bb.jpg',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'results': <dynamic>[]}), 200);
        }
        if (req.url.host == 'cdn.example.com') {
          return http.Response.bytes(
            fakeImage,
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response(jsonEncode({}), 200);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );

      final searchRes = await resolver.searchOnlineCandidates(
        artist: 'Herbert Grönemeyer',
        title: 'Bleibt alles anders',
        album: 'Bleibt alles anders',
      );
      expect(searchRes.error, isNull);
      expect(searchRes.candidates.first.source, 'iTunes (DE)');
      expect(
        searchRes.candidates.first.fullUrl,
        'https://cdn.example.com/de_600x600bb.jpg',
      );

      final autoPath = await resolver.resolveArtwork(
        track,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(autoPath, isNotNull);
      expect(ArtworkResolver.isStrictOnlineArtworkPath(autoPath), isTrue);
    });

    test(
        'searchOnlineCandidates includes Deezer and TheAudioDB covers and skips blank Deezer placeholders',
        () async {
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(jsonEncode({'results': <dynamic>[]}), 200);
        }
        if (req.url.host == 'api.deezer.com') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'title': 'Placeholder Track',
                  'artist': {'name': 'Ghost'},
                  'album': {
                    'title': 'Empty',
                    'cover_xl':
                        'https://cdn-images.dzcdn.net/images/cover//1000x1000.jpg',
                  },
                },
                {
                  'title': 'Bleibt alles anders',
                  'artist': {'name': 'Herbert Grönemeyer'},
                  'album': {
                    'title': 'Bleibt alles anders',
                    'cover_medium': 'https://dzcdn.example.com/med.jpg',
                    'cover_xl': 'https://dzcdn.example.com/xl.jpg',
                  },
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'www.theaudiodb.com') {
          return http.Response(
            jsonEncode({
              'album': [
                {
                  'strArtist': 'Herbert Grönemeyer',
                  'strAlbum': 'Bleibt alles anders',
                  'strAlbumThumb': 'https://tadb.example.com/thumb.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'recordings': <dynamic>[]}), 200);
      });

      final res = await ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      ).searchOnlineCandidates(
        artist: 'Herbert Grönemeyer',
        title: 'Bleibt alles anders',
        album: 'Bleibt alles anders',
      );

      expect(res.error, isNull);
      expect(res.candidates.map((c) => c.source).toSet(),
          {'Deezer', 'TheAudioDB'});
      expect(
        res.candidates.any((c) => c.fullUrl.contains('/images/cover//')),
        isFalse,
      );
    });

    test(
        'useEmbeddedArtwork pins embedded cover so forceOnline preserves it and describeArtworkSource reports Embedded (Pinned)',
        () async {
      final onlineFile = File(p.join(artDir.path, 't1_online_strict.jpg'))
        ..writeAsBytesSync(Uint8List.fromList(List<int>.filled(700, 99)));
      final track = makeTrack('t1', artworkPath: onlineFile.path);
      db.upsertTracks([track]);

      var httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls++;
        return http.Response('', 500);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );

      expect(resolver.hasEmbeddedArtwork(track), isTrue);
      expect(
        ArtworkResolver.describeArtworkSource(onlineFile.path),
        'Online (Strict)',
      );

      final pinRes = await resolver.useEmbeddedArtwork(track);
      expect(pinRes.error, isNull);
      expect(pinRes.path, isNotNull);
      expect(
        p.basename(pinRes.path!),
        startsWith('t1_manual_embedded_'),
      );
      expect(ArtworkResolver.isManualArtworkPath(pinRes.path), isTrue);
      expect(
        ArtworkResolver.describeArtworkSource(pinRes.path),
        'Embedded (Pinned)',
      );
      expect(db.getTrackById('t1')?.artworkPath, pinRes.path);

      final pinnedTrack = db.getTrackById('t1')!;
      final resolved = await resolver.resolveArtwork(
        pinnedTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(resolved, pinRes.path);
      expect(httpCalls, 0);
    });

    test(
        'sampler tracks with artist-in-title resolve online cover art in strict mode',
        () async {
      final samplerTrack = Track(
        id: 't_sampler_bravo',
        filePath: p.join(tempDir.path, 'bravo.mp3'),
        title: '04. Herbert Grönemeyer - Alles wird gut',
        artist: 'Bravo Hits 42',
        album: 'Bravo Hits Vol. 42',
        genre: 'Pop',
        durationMs: 245000,
        addedAtMs: 1,
      );
      db.upsertTracks([samplerTrack]);

      final queriedTerms = <String>[];
      final fakeJpg = _fakeJpeg(700, 42);
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          final term = req.url.queryParameters['term'] ?? '';
          queriedTerms.add(term);
          if (term.contains('Herbert Grönemeyer') &&
              term.contains('Alles wird gut')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'artistName': 'Herbert Grönemeyer',
                    'trackName': 'Alles wird gut',
                    'collectionName': 'Mensch',
                    'artworkUrl100': 'https://img.example/hg_100x100bb.jpg',
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(jsonEncode({'results': <Object>[]}), 200);
        }
        if (req.url.host == 'img.example') {
          return http.Response.bytes(
            fakeJpg,
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response('{}', 200);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );
      final saved = await resolver.resolveArtwork(
        samplerTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(saved, isNotNull);
      expect(ArtworkResolver.isStrictOnlineArtworkPath(saved), isTrue);
      expect(
        queriedTerms.any(
          (t) => t.contains('Herbert Grönemeyer') && t.contains('Alles wird gut'),
        ),
        isTrue,
      );
    });

    test(
        'unrecognized sampler artist/album falls back to altFromTitle split in strict mode',
        () async {
      final samplerTrack = Track(
        id: 't_sampler_alt',
        filePath: p.join(tempDir.path, 'summer.mp3'),
        title: 'A-ha - Take On Me (Radio Edit)',
        artist: 'Summer Special',
        album: 'CD 02',
        genre: 'Pop',
        durationMs: 225000,
        addedAtMs: 2,
      );
      db.upsertTracks([samplerTrack]);

      final fakeJpg = _fakeJpeg(700, 55);
      final client = MockClient((req) async {
        if (req.url.host == 'itunes.apple.com') {
          final term = req.url.queryParameters['term'] ?? '';
          if (term == 'A-ha Take On Me') {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'artistName': 'a-ha',
                    'trackName': 'Take On Me',
                    'collectionName': 'Hunting High and Low',
                    'artworkUrl100': 'https://img.example/aha_100x100bb.jpg',
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(jsonEncode({'results': <Object>[]}), 200);
        }
        if (req.url.host == 'img.example') {
          return http.Response.bytes(
            fakeJpg,
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response('{}', 200);
      });

      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );
      final saved = await resolver.resolveArtwork(
        samplerTrack,
        allowOnlineLookup: true,
        forceOnline: true,
        strictMatch: true,
      );
      expect(saved, isNotNull);
      expect(ArtworkResolver.isStrictOnlineArtworkPath(saved), isTrue);
    });

    test('TrackMetadataParser does not mis-split title version or part suffixes',
        () {
      expect(
        TrackMetadataParser.splitArtistAndTitleFromTitle(
          'Another Brick in the Wall - Part 2',
        ),
        isNull,
      );
      expect(
        TrackMetadataParser.splitArtistAndTitleFromTitle(
          'Take On Me - Live',
        ),
        isNull,
      );
      expect(
        TrackMetadataParser.splitArtistAndTitleFromTitle(
          '04. A-ha - Take On Me - Radio Edit',
        ),
        (artist: 'A-ha', title: 'Take On Me'),
      );
    });

    test('downloadAndApplyCandidate rejects non-image bytes with invalid magic header',
        () async {
      final client = MockClient(
        (_) async => http.Response.bytes(
          Uint8List.fromList(List<int>.filled(900, 0x41)),
          200,
          headers: {'content-type': 'image/jpeg'},
        ),
      );
      final resolver = ArtworkResolver(
        database: db,
        artworkDirectory: artDir,
        httpClient: client,
      );
      final res = await resolver.downloadAndApplyCandidate(
        trackId: 't_bad_img',
        candidate: const ArtworkCandidate(
          title: 'Song',
          artist: 'Artist',
          album: 'Album',
          previewUrl: 'https://img.example/p.jpg',
          fullUrl: 'https://img.example/f.jpg',
          source: 'iTunes',
        ),
      );
      expect(res.path, isNull);
      expect(res.error, contains('not a valid JPG, PNG, or WebP'));
    });
  });
}
