import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/karaoke_processor.dart';
import 'package:guidos_jukebox/audio/loudness_analyzer.dart';
import 'package:guidos_jukebox/core/models/party_curation.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/core/models/track_analysis.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/wishlist_fetcher.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:path/path.dart' as p;

Uint8List _sinePcm16Stereo({
  required double amplitude,
  required int sampleRate,
  required double durationSec,
  double freqHz = 1000.0,
}) {
  final frames = (sampleRate * durationSec).round();
  final data = ByteData(frames * 4);
  for (var i = 0; i < frames; i++) {
    final s = (math.sin(2 * math.pi * freqHz * i / sampleRate) *
            amplitude *
            32767.0)
        .round()
        .clamp(-32768, 32767);
    data.setInt16(i * 4, s, Endian.little);
    data.setInt16(i * 4 + 2, s, Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  group('Party Phase 3', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_party_p3_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('LoudnessAnalyzer distinguishes loud vs quiet signals and clamps gain',
        () {
      final loud = _sinePcm16Stereo(
        amplitude: 0.5,
        sampleRate: 16000,
        durationSec: 1.5,
      );
      final quiet = _sinePcm16Stereo(
        amplitude: 0.05,
        sampleRate: 16000,
        durationSec: 1.5,
      );
      final silence = Uint8List(16000 * 4);

      final loudLufs = LoudnessAnalyzer.measureIntegratedLufsPcm16(
        loud,
        sampleRate: 16000,
        isStereo: true,
      );
      final quietLufs = LoudnessAnalyzer.measureIntegratedLufsPcm16(
        quiet,
        sampleRate: 16000,
        isStereo: true,
      );
      final silLufs = LoudnessAnalyzer.measureIntegratedLufsPcm16(
        silence,
        sampleRate: 16000,
        isStereo: true,
      );

      expect(loudLufs, isNotNull);
      expect(quietLufs, isNotNull);
      expect(silLufs, isNull);
      expect(loudLufs! - quietLufs!, closeTo(20.0, 1.5));

      expect(LoudnessAnalyzer.computeReplayGainDb(0.0), -12.0);
      expect(LoudnessAnalyzer.computeReplayGainDb(-40.0), 9.0);
      expect(LoudnessAnalyzer.computeReplayGainDb(-14.0), closeTo(0.0, 1e-6));
    });

    test('Database persists wishlist CRUD, integrated_lufs, and replayGainDb',
        () {
      final track = Track(
        id: 't1',
        filePath: p.join(tempDir.path, 't1.mp3'),
        title: 'Test',
        artist: 'Artist',
        album: 'Album',
        genre: 'Dance',
        durationMs: 200000,
        addedAtMs: 1,
      );
      db.upsertTrack(track);
      db.updateTrackReplayGain('t1', -3.5);
      expect(db.getTrackById('t1')!.replayGainDb, closeTo(-3.5, 1e-6));

      db.saveTrackAnalysis(
        TrackAnalysis(
          trackId: 't1',
          fileMtimeMs: 0,
          durationMs: 200000,
          bpm: 120,
          beatStartMs: 0,
          beatEndMs: 195000,
          bassBins: Uint8List.fromList([10, 20]),
          vocalBins: Uint8List.fromList([5, 10]),
          instrumentBins: Uint8List.fromList([15, 25]),
          integratedLufs: -10.5,
          beatTimesMs: const [0, 500],
        ),
      );
      final loadedAnalysis = db.getTrackAnalysis('t1', 0);
      expect(loadedAnalysis?.integratedLufs, closeTo(-10.5, 1e-6));

      final item = db.addWishListItem(
        query: 'Daft Punk - One More Time',
        guestId: 'g1',
        guestName: 'Alex',
      );
      expect(db.listWishList().length, 1);
      db.updateWishListStatus(
        item.id,
        status: WishListStatus.queued,
        resolvedTrackId: 't1',
      );
      final updated = db.listWishList().first;
      expect(updated.status, WishListStatus.queued);
      expect(updated.resolvedTrackId, 't1');
      db.deleteWishListItem(item.id);
      expect(db.listWishList(), isEmpty);
    });

    test('WishListFetcher searches candidates, builds yt-dlp args, and handles missing executable',
        () async {
      final missingFetcher = WishListFetcher(
        outputDirectory: Directory(p.join(tempDir.path, 'wish_missing')),
        processRunner: (_, _) async => ProcessResult(1, 1, '', 'not found'),
      );
      final missingRes = await missingFetcher.fetchAudio(query: 'Some Song');
      expect(missingRes.file, isNull);
      expect(missingRes.error, contains('yt-dlp is not installed'));

      final searchFetcher = WishListFetcher(
        outputDirectory: Directory(p.join(tempDir.path, 'wish_search')),
        processRunner: (exe, args) async {
          expect(args, contains('--dump-json'));
          return ProcessResult(
            1,
            0,
            '{"id":"abc","title":"Real Song","channel":"ArtistVEVO","duration":210,"webpage_url":"https://www.youtube.com/watch?v=abc"}\n'
            '{"id":"xyz","title":"Too Long Mix","channel":"Mixes","duration":900,"webpage_url":"https://www.youtube.com/watch?v=xyz"}\n',
            '',
          );
        },
      );
      final sRes = await searchFetcher.searchCandidates(
        query: 'Artist Real Song',
        maxDurationSec: 480,
        ytDlpPath: 'yt-dlp',
      );
      expect(sRes.candidates.length, 1);
      expect(sRes.candidates.first.title, 'Real Song');
      expect(sRes.candidates.first.channel, 'ArtistVEVO');
      expect(sRes.candidates.first.url, 'https://www.youtube.com/watch?v=abc');

      List<String>? capturedArgs;
      final outDir = Directory(p.join(tempDir.path, 'wish_ok'))..createSync();
      final fetcher = WishListFetcher(
        outputDirectory: outDir,
        processRunner: (exe, args) async {
          capturedArgs = args;
          final outIdx = args.indexOf('-o');
          final tpl = args[outIdx + 1];
          final outFile = tpl.replaceAll('%(title).70s.%(ext)s', 'Track.mp3');
          File(outFile).writeAsBytesSync(List<int>.filled(1024, 1));
          return ProcessResult(1, 0, 'ok', '');
        },
      );
      final res = await fetcher.fetchAudio(
        query: 'https://www.youtube.com/watch?v=abc',
        maxDurationSec: 480,
        ytDlpPath: 'yt-dlp',
      );
      expect(res.file, isNotNull);
      expect(capturedArgs, contains('https://www.youtube.com/watch?v=abc'));
      expect(capturedArgs, contains('duration <= 480'));
    });

    test('KaraokeProcessor runs 3-band Linkwitz-Riley filter preserving bass and highs, caches, and prunes',
        () async {
      final cacheDir = Directory(p.join(tempDir.path, 'karaoke'));
      var calls = 0;
      String? capturedFilter;
      final proc = KaraokeProcessor(
        cacheDirectory: cacheDir,
        maxCachedFiles: 2,
        processRunner: (exe, args) async {
          calls++;
          final fi = args.indexOf('-filter_complex');
          capturedFilter = args[fi + 1];
          File(args.last).writeAsBytesSync(List<int>.filled(8192, 7));
          return ProcessResult(1, 0, '', '');
        },
      );

      Track trk(String id) => Track(
            id: id,
            filePath: p.join(tempDir.path, '$id.mp3'),
            title: id,
            artist: 'A',
            album: 'Al',
            genre: 'Pop',
            durationMs: 180000,
            fileMtimeMs: 100,
            addedAtMs: 1,
          );

      final path1 = await proc.getOrCreateKaraokeFile(trk('k1'));
      expect(path1, isNotNull);
      expect(path1, endsWith('_v2.wav'));
      expect(capturedFilter, contains('acrossover=split=200 4000'));
      expect(capturedFilter, contains('stereotools=mlev=0.015625'));
      expect(calls, 1);

      // Cached hit skips ffmpeg
      final path1Again = await proc.getOrCreateKaraokeFile(trk('k1'));
      expect(path1Again, path1);
      expect(calls, 1);

      // Exceeding maxCachedFiles prunes oldest
      await proc.getOrCreateKaraokeFile(trk('k2'));
      await proc.getOrCreateKaraokeFile(trk('k3'));
      final wavs = cacheDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.wav'))
          .toList();
      expect(wavs.length, 2);
    });

    test('Web UIs expose larger announcements, duration selector, karaoke, and wishlist',
        () {
      expect(EmbeddedWebPages.stageHtml, contains('clamp(34px, 5vw, 68px)'));
      expect(EmbeddedWebPages.hostHtml, contains('id="annDurationSelect"'));
      expect(EmbeddedWebPages.hostHtml, contains('Until cleared'));
      expect(EmbeddedWebPages.hostHtml, contains('id="karaokeBtn"'));
      expect(EmbeddedWebPages.hostHtml, contains('id="wishListCard"'));
      expect(EmbeddedWebPages.hostHtml, contains('id="backBtn"'));
      expect(EmbeddedWebPages.hostHtml, contains('/api/host/wishlist/search'));
      expect(EmbeddedWebPages.guestHtml, contains('/api/wishlist'));
    });
  });
}
