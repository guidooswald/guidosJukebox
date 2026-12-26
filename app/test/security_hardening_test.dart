import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/dual_deck_orchestrator.dart';
import 'package:guidos_jukebox/audio/soloud_audio_engine.dart';
import 'package:guidos_jukebox/audio/track_analyzer.dart';
import 'package:guidos_jukebox/core/models/party_curation.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/data/library_scanner.dart';
import 'package:guidos_jukebox/domain/artwork_resolver.dart';
import 'package:guidos_jukebox/domain/lyrics_resolver.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:guidos_jukebox/domain/wishlist_fetcher.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:guidos_jukebox/server/lan_server.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

void main() {
  group('Security Hardening (v0.1.0+36)', () {
    late Directory tempDir;
    late JukeboxDatabase db;
    late DualDeckOrchestrator orchestrator;
    late LanServer server;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_sec_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
      final artDir = Directory(p.join(tempDir.path, 'art'));
      final uploadsDir = Directory(p.join(tempDir.path, 'uploads'));
      final photosDir = Directory(p.join(tempDir.path, 'photos'));
      final scanner = LibraryScanner(database: db, artworkDirectory: artDir);
      orchestrator = DualDeckOrchestrator(
        database: db,
        audioEngine: SoLoudAudioEngine(),
        queueEngine: QueueGovernanceEngine(),
        lyricsResolver: LyricsResolver(database: db),
        artworkResolver: ArtworkResolver(
          database: db,
          artworkDirectory: artDir,
        ),
        trackAnalyzer: TrackAnalyzer(database: db),
        scanner: scanner,
      );
      server = LanServer(
        database: db,
        scanner: scanner,
        orchestrator: orchestrator,
        uploadsDirectory: uploadsDir,
        photosDirectory: photosDir,
      );
    });

    tearDown(() async {
      await server.stop();
      await orchestrator.dispose();
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Host PIN is salted-hashed, migrated from legacy plaintext, and verified cleanly',
        () async {
      // Legacy plaintext PIN migration on settings load.
      db.setSetting('host_pin', '2468');
      orchestrator.loadSettingsForTest();
      final storedMigrated = db.getSetting('host_pin') ?? '';
      expect(storedMigrated, startsWith('v1:'));
      expect(storedMigrated, isNot('2468'));
      expect(orchestrator.verifyHostPin('2468'), isTrue);
      expect(orchestrator.verifyHostPin('0000'), isFalse);

      // Re-configuring stores a new salted hash.
      orchestrator.configureHostPin('13579');
      final storedNew = db.getSetting('host_pin') ?? '';
      expect(storedNew, startsWith('v1:'));
      expect(storedNew, isNot(storedMigrated));
      expect(orchestrator.verifyHostPin('13579'), isTrue);
      expect(orchestrator.verifyHostPin('2468'), isFalse);
    });

    test('WishListFetcher enforces HTTPS YouTube URL allowlist, -- delimiter, and --max-filesize',
        () async {
      expect(
        WishListFetcher.isAllowedMediaUrl('https://www.youtube.com/watch?v=abc'),
        isTrue,
      );
      expect(
        WishListFetcher.isAllowedMediaUrl('https://youtu.be/abc'),
        isTrue,
      );
      expect(
        WishListFetcher.isAllowedMediaUrl('https://music.youtube.com/watch?v=abc'),
        isTrue,
      );
      expect(
        WishListFetcher.isAllowedMediaUrl('http://www.youtube.com/watch?v=abc'),
        isFalse,
      );
      expect(
        WishListFetcher.isAllowedMediaUrl('http://127.0.0.1:8765/api/host/state'),
        isFalse,
      );
      expect(
        WishListFetcher.isAllowedMediaUrl('https://evil.example/video.mp4'),
        isFalse,
      );

      List<String>? capturedArgs;
      final outDir = Directory(p.join(tempDir.path, 'wish'))..createSync();
      final fetcher = WishListFetcher(
        outputDirectory: outDir,
        processRunner: (_, args) async {
          capturedArgs = args;
          return ProcessResult(1, 0, '', '');
        },
      );
      final blocked = await fetcher.fetchAudio(
        query: 'http://192.168.1.1/admin',
        ytDlpPath: 'yt-dlp',
      );
      expect(blocked.error, contains('Only YouTube HTTPS URLs'));
      expect(capturedArgs, isNull);

      await fetcher.searchCandidates(query: '--exec bad', ytDlpPath: 'yt-dlp');
      final dashIdx = capturedArgs!.indexOf('--');
      expect(dashIdx, greaterThan(0));
      expect(capturedArgs![dashIdx + 1], 'ytsearch8:--exec bad');

      await fetcher.fetchAudio(
        query: 'https://www.youtube.com/watch?v=abc',
        ytDlpPath: 'yt-dlp',
      );
      expect(capturedArgs, containsAllInOrder(['--max-filesize', '50M']));
      expect(capturedArgs, contains('--'));
    });

    test('PartyRecapStats.toCsv neutralizes formula injection prefixes', () {
      final recap = PartyRecapStats.fromEntries(
        sessionStartedAtMs: 0,
        entries: const [
          SessionHistoryEntry(
            id: 1,
            trackId: 't1',
            title: '=CMD("calc")',
            artist: '+123',
            album: '-456',
            genre: '@SUM(A1)',
            filePath: 'C:/music/a.mp3',
            durationMs: 180000,
            guestName: 'Alex',
            startedAtMs: 1000,
            wasSkipped: false,
          ),
        ],
      );
      final csv = recap.toCsv();
      expect(csv, contains('"\'=CMD(""calc"")"'));
      expect(csv, contains("'+123"));
      expect(csv, contains("'-456"));
      expect(csv, contains("'@SUM(A1)"));
    });

    test('EmbeddedWebPages guestHtml has no inline onclick handlers', () {
      expect(EmbeddedWebPages.guestHtml, isNot(contains('onclick=')));
      expect(EmbeddedWebPages.hostHtml, contains('/api/host/logout'));
    });

    test('LanServer enforces headers, CORS, lockout, logout, body limits, path masking & photo gating',
        () async {
      orchestrator.configureHostPin('4321');
      final secretFolder = p.join(tempDir.path, 'PrivateMusicFolder');
      Directory(secretFolder).createSync(recursive: true);
      final track = Track(
        id: 'sec_t1',
        filePath: p.join(secretFolder, 'song.mp3'),
        title: 'Secret Song',
        artist: 'Artist',
        album: 'Album',
        genre: 'Pop',
        durationMs: 200000,
        addedAtMs: 1000,
      );
      db.upsertTracks([track]);
      db.recordPlayHistory(trackId: track.id, guestName: 'Alex');

      orchestrator.setRequireUploadApproval(true);
      final photoFile = File(p.join(tempDir.path, 'pending.png'))
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
          ),
        );
      final pendingPhoto = orchestrator.addPartyPhoto(
        filePath: photoFile.path,
        caption: 'Pending',
        guestId: 'g1',
        guestName: 'Alex',
      );

      await server.start(preferredPort: 0);
      final base = server.lanUrl.replaceFirst(RegExp(r'/$'), '');
      final port = Uri.parse(base).port;
      final localBase = 'http://127.0.0.1:$port';

      // 1. Security headers & no wildcard CORS.
      final home = await http.get(
        Uri.parse('$localBase/'),
        headers: {'Origin': 'https://evil.example'},
      );
      expect(home.statusCode, 200);
      expect(home.headers['access-control-allow-origin'], isNull);
      expect(home.headers['x-content-type-options'], 'nosniff');
      expect(home.headers['x-frame-options'], 'DENY');
      expect(home.headers['content-security-policy'], isNotNull);

      // 2. Public history omits filePath; browse?by=folder masks raw absolute path.
      final hist = await http.get(Uri.parse('$localBase/api/history'));
      expect(hist.statusCode, 200);
      expect(hist.body, isNot(contains('filePath')));
      expect(hist.body, isNot(contains('PrivateMusicFolder')));

      final browse = await http.get(
        Uri.parse('$localBase/api/library/browse?by=folder'),
      );
      expect(browse.statusCode, 200);
      final browseMap = jsonDecode(browse.body) as Map<String, dynamic>;
      final groups = browseMap['groups'] as List<dynamic>;
      expect(groups, hasLength(1));
      final firstGroup = groups.first as Map<String, dynamic>;
      expect(firstGroup['id'], startsWith('f_'));
      expect(browse.body, isNot(contains(tempDir.path)));

      // 3. Unapproved photo blocked on public endpoint, allowed on host endpoint.
      final pubPhoto = await http.get(
        Uri.parse('$localBase/api/photos/${pendingPhoto.id}/image'),
      );
      expect(pubPhoto.statusCode, 403);

      // 4. Malformed JSON -> 400; oversized JSON body (>64 KB) -> 413.
      final badJson = await http.post(
        Uri.parse('$localBase/api/queue'),
        headers: {'Content-Type': 'application/json'},
        body: '{not-valid-json',
      );
      expect(badJson.statusCode, 400);

      final bigJsonResp = await () async {
        final rawReq = await HttpClient().postUrl(
          Uri.parse('$localBase/api/queue'),
        );
        rawReq.headers.contentType = ContentType.json;
        final payload = utf8.encode(jsonEncode({'pad': 'A' * 70000}));
        rawReq.contentLength = payload.length;
        try {
          rawReq.add(payload);
        } catch (_) {}
        return rawReq.close();
      }();
      expect(bigJsonResp.statusCode, 413);
      await bigJsonResp.drain<void>();

      // 5. Guest wish list rejects direct URLs.
      final wishUrl = await http.post(
        Uri.parse('$localBase/api/wishlist'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'query': 'https://evil.example/track',
          'guestId': 'g1',
          'guestName': 'Alex',
        }),
      );
      final wishUrlJson = jsonDecode(wishUrl.body) as Map<String, dynamic>;
      expect(wishUrlJson['ok'], isFalse);

      // 6. Valid login -> host photo image 200 -> logout revokes token -> 401.
      final loginOk = await http.post(
        Uri.parse('$localBase/api/host/auth'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'pin': '4321'}),
      );
      expect(loginOk.statusCode, 200);
      final token = (jsonDecode(loginOk.body) as Map<String, dynamic>)['token'] as String;

      final hostPhoto = await http.get(
        Uri.parse('$localBase/api/host/photos/${pendingPhoto.id}/image'),
        headers: {'Authorization': 'Bearer $token'},
      );
      expect(hostPhoto.statusCode, 200);

      final logout = await http.post(
        Uri.parse('$localBase/api/host/logout'),
        headers: {'Authorization': 'Bearer $token'},
      );
      expect(logout.statusCode, 200);

      final afterLogout = await http.get(
        Uri.parse('$localBase/api/host/state'),
        headers: {'Authorization': 'Bearer $token'},
      );
      expect(afterLogout.statusCode, 401);

      // 6b. WebP artwork serves image/webp under nosniff.
      final webpArt = File(p.join(tempDir.path, 'cover.webp'))
        ..writeAsBytesSync([
          0x52, 0x49, 0x46, 0x46, 0x10, 0x00, 0x00, 0x00,
          0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
        ]);
      db.upsertTracks([
        Track(
          id: 't_webp',
          filePath: p.join(tempDir.path, 'w.mp3'),
          title: 'WebP Cover Track',
          artist: 'Artist',
          album: 'Album',
          genre: 'Pop',
          durationMs: 180000,
          artworkPath: webpArt.path,
          addedAtMs: 1000,
        ),
      ]);
      final webpResp = await http.get(Uri.parse('$localBase/api/artwork/t_webp'));
      expect(webpResp.statusCode, 200);
      expect(webpResp.headers['content-type'], 'image/webp');
      expect(webpResp.headers['x-content-type-options'], 'nosniff');

      // 7. Brute-force PIN lockout returns 429 on 5th failed attempt.
      for (var i = 0; i < 4; i++) {
        final badPin = await http.post(
          Uri.parse('$localBase/api/host/auth'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'pin': '000$i'}),
        );
        expect(badPin.statusCode, 401);
      }
      final lockedOut = await http.post(
        Uri.parse('$localBase/api/host/auth'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'pin': '9999'}),
      );
      expect(lockedOut.statusCode, 429);
      expect(lockedOut.headers['retry-after'], isNotNull);
    });
  });
}
