import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/dual_deck_orchestrator.dart';
import 'package:guidos_jukebox/audio/soloud_audio_engine.dart';
import 'package:guidos_jukebox/audio/soundboard_engine.dart';
import 'package:guidos_jukebox/audio/track_analyzer.dart';
import 'package:guidos_jukebox/core/models/party_curation.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/domain/artwork_resolver.dart';
import 'package:guidos_jukebox/domain/lyrics_resolver.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';
import 'package:guidos_jukebox/server/embedded_web_pages.dart';
import 'package:guidos_jukebox/ui/core/jukebox_themes.dart';
import 'package:guidos_jukebox/ui/widgets/host_alerts_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Party Phase 4', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('jukebox_party_p4_');
      db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('SoundboardEngine generates valid RIFF/WAVE files for all 4 jingles',
        () async {
      final engine = SoundboardEngine(
        cacheDirectory: Directory(p.join(tempDir.path, 'soundboard')),
      );
      for (final jingle in SoundboardJingleId.values) {
        final file = await engine.ensureJingleFile(jingle);
        expect(file.existsSync(), isTrue);
        expect(file.path, contains('_v2.wav'));
        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThan(44));
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        final pcm = ByteData.sublistView(bytes, 44);
        var peak = 0;
        for (var i = 0; i < pcm.lengthInBytes; i += 2) {
          final s = pcm.getInt16(i, Endian.little).abs();
          if (s > peak) peak = s;
        }
        expect(peak, greaterThan(28000));
      }
    });

    test(
        'Speech ducking lowers musicGainMultiplier while keeping masterVolume unchanged for jingles',
        () async {
      final audioEngine = SoLoudAudioEngine();
      final orchestrator = DualDeckOrchestrator(
        database: db,
        audioEngine: audioEngine,
        queueEngine: QueueGovernanceEngine(),
        lyricsResolver: LyricsResolver(database: db),
        artworkResolver: ArtworkResolver(
          database: db,
          artworkDirectory: Directory(p.join(tempDir.path, 'art')),
        ),
        trackAnalyzer: TrackAnalyzer(database: db),
      );
      orchestrator.setVolume(0.8);
      final initialMaster = audioEngine.masterVolume;
      expect(initialMaster, closeTo(0.8, 0.01));
      expect(audioEngine.musicGainMultiplier, closeTo(1.0, 0.01));

      orchestrator.setSpeechDucked(true, rampMs: 20);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(audioEngine.musicGainMultiplier, lessThanOrEqualTo(0.2));
      expect(audioEngine.masterVolume, closeTo(initialMaster, 0.001));

      orchestrator.setSpeechDucked(false, rampMs: 20);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(audioEngine.musicGainMultiplier, closeTo(1.0, 0.05));
      expect(audioEngine.masterVolume, closeTo(initialMaster, 0.001));

      await orchestrator.dispose();
    });

    test(
        'Database persists session dedication, party_photos CRUD, and discovery queries',
        () {
      final folderA = p.join(tempDir.path, 'Rock');
      final folderB = p.join(tempDir.path, 'Pop');
      Directory(folderA).createSync(recursive: true);
      Directory(folderB).createSync(recursive: true);

      final t1 = Track(
        id: 't1',
        filePath: p.join(folderA, 'a.mp3'),
        title: 'Alpha',
        artist: 'Queen',
        album: 'Greatest Hits',
        genre: 'Rock',
        durationMs: 210000,
        addedAtMs: 1000,
      );
      final t2 = Track(
        id: 't2',
        filePath: p.join(folderA, 'b.mp3'),
        title: 'Beta',
        artist: 'Queen',
        album: 'A Night at the Opera',
        genre: 'Rock',
        durationMs: 195000,
        addedAtMs: 2000,
      );
      final t3 = Track(
        id: 't3',
        filePath: p.join(folderB, 'c.mp3'),
        title: 'Gamma',
        artist: 'ABBA',
        album: 'Gold',
        genre: 'Pop',
        durationMs: 230000,
        addedAtMs: 3000,
      );
      db.upsertTracks([t1, t2, t3]);

      // Session queue dedication round-trip
      final gov = QueueGovernanceEngine();
      gov.enqueue(
        track: t1,
        guestId: 'g1',
        guestName: 'Alex',
        dedication: '  Happy Birthday!  ',
      );
      db.saveSessionQueue(gov.entries);
      final loaded = db.loadSessionQueue();
      expect(loaded, hasLength(1));
      expect(loaded.first.dedication, 'Happy Birthday!');

      // Party photos CRUD
      final photoFile = File(p.join(tempDir.path, 'p1.jpg'))
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0]);
      final photo = PartyPhoto(
        id: 'ph1',
        filePath: photoFile.path,
        caption: 'Cheers!',
        guestId: 'g1',
        guestName: 'Alex',
        approved: false,
        createdAtMs: 123456,
      );
      db.insertPartyPhoto(photo);
      expect(db.listPartyPhotos(approvedOnly: false), hasLength(1));
      expect(db.listPartyPhotos(approvedOnly: true), isEmpty);
      expect(db.getPartyPhotoById('ph1')?.caption, 'Cheers!');

      db.approvePartyPhoto('ph1');
      final approved = db.listPartyPhotos(approvedOnly: true);
      expect(approved, hasLength(1));
      expect(approved.first.approved, isTrue);

      db.deletePartyPhoto('ph1');
      expect(db.listPartyPhotos(approvedOnly: false), isEmpty);

      // Discovery queries
      final randomTracks = db.getRandomTracks(limit: 2);
      expect(randomTracks, hasLength(2));

      final recentPage = db.getRecentlyAddedTracksPage(limit: 2, offset: 0);
      expect(recentPage.tracks.first.id, 't3');
      expect(recentPage.hasMore, isTrue);

      final artists = db.getBrowseGroups(by: 'artist');
      expect(artists.first.name, 'Queen');
      expect(artists.first.count, 2);

      final albums = db.getBrowseGroups(by: 'album');
      expect(albums, hasLength(3));

      final folders = db.getBrowseGroups(by: 'folder');
      expect(folders, hasLength(2));

      final byArtist = db.searchTracksPage('', artist: 'Queen');
      expect(byArtist.tracks.map((t) => t.id).toSet(), {'t1', 't2'});

      final byAlbum = db.searchTracksPage('', album: 'Gold');
      expect(byAlbum.tracks.map((t) => t.id).toList(), ['t3']);
    });

    test('QueueGovernanceEngine trims and caps dedication at 100 chars', () {
      final gov = QueueGovernanceEngine();
      final track = Track(
        id: 't_ded',
        filePath: p.join(tempDir.path, 'd.mp3'),
        title: 'Dedicated Song',
        artist: 'Artist',
        album: 'Album',
        genre: 'Pop',
        durationMs: 180000,
        addedAtMs: 1000,
      );
      final longNote = '  ${'A' * 140}  ';
      final result = gov.enqueue(
        track: track,
        guestId: 'g1',
        guestName: 'Sam',
        dedication: longNote,
      );
      expect(result.accepted, isTrue);
      expect(result.entry?.dedication, isNotNull);
      expect(result.entry!.dedication!.length, 100);
    });

    test('EmbeddedWebPages expose Phase 4 guest, stage, and host controls', () {
      expect(EmbeddedWebPages.guestHtml, contains('dedicationInput'));
      expect(EmbeddedWebPages.guestHtml, contains('photoUploadBtn'));
      expect(EmbeddedWebPages.guestHtml, contains('/api/reactions'));
      expect(EmbeddedWebPages.guestHtml, contains('/api/history'));
      expect(EmbeddedWebPages.guestHtml, contains('/api/library/browse'));

      expect(EmbeddedWebPages.stageHtml, contains('photoWallLayer'));
      expect(EmbeddedWebPages.stageHtml, contains('reactionsLayer'));
      expect(EmbeddedWebPages.stageHtml, contains('dedicationPill'));
      expect(EmbeddedWebPages.stageHtml, contains('object-fit: contain'));
      expect(EmbeddedWebPages.stageHtml, contains('photo-wall-active'));
      expect(EmbeddedWebPages.stageHtml, contains('text-shadow:'));
      expect(EmbeddedWebPages.stageHtml, contains('artLoadToken'));
      expect(EmbeddedWebPages.stageHtml, contains('probe.onerror'));
      expect(EmbeddedWebPages.guestHtml, contains('guestArtToken'));

      expect(EmbeddedWebPages.hostHtml, contains('soundboardCard'));
      expect(EmbeddedWebPages.hostHtml, contains('/api/host/soundboard'));
      expect(EmbeddedWebPages.hostHtml, contains('photosCard'));
      expect(EmbeddedWebPages.hostHtml, contains('id="photoWallBtn"'));
      expect(EmbeddedWebPages.hostHtml, contains('id="photosCardWallChk"'));
      expect(EmbeddedWebPages.hostHtml, contains('photoLightbox'));
      expect(EmbeddedWebPages.hostHtml, contains('photoLightboxImg'));
      expect(EmbeddedWebPages.hostHtml, contains('data-pact="view"'));
    });

    testWidgets(
        'HostAlertsDialog shows pending photo & song request, opens lightbox, and approves photo',
        (tester) async {
      // 1x1 transparent PNG so Image.file decodes cleanly in widget tests.
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final photoFile = File(p.join(tempDir.path, 'party.png'))
        ..writeAsBytesSync(pngBytes);

      final orchestrator = DualDeckOrchestrator(
        database: db,
        audioEngine: SoLoudAudioEngine(),
        queueEngine: QueueGovernanceEngine(),
        lyricsResolver: LyricsResolver(database: db),
        artworkResolver: ArtworkResolver(
          database: db,
          artworkDirectory: Directory(p.join(tempDir.path, 'art')),
        ),
        trackAnalyzer: TrackAnalyzer(database: db),
      );
      orchestrator.setRequireUploadApproval(true);
      final photo = orchestrator.addPartyPhoto(
        filePath: photoFile.path,
        caption: 'Birthday Toast!',
        guestId: 'g1',
        guestName: 'Alex',
      );
      await orchestrator.submitWishListRequest(
        query: 'Bohemian Rhapsody',
        guestId: 'g2',
        guestName: 'Sam',
      );
      expect(photo.approved, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          theme: JukeboxThemes.buildThemeData(JukeboxThemes.byId('obsidian')),
          home: Scaffold(
            body: HostAlertsDialog(orchestrator: orchestrator),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Auto-selects Party Photos tab when a pending photo exists.
      expect(find.text('Birthday Toast!'), findsOneWidget);
      expect(find.text('PENDING'), findsOneWidget);
      expect(find.text('Show Photo Wall on Stage View'), findsOneWidget);
      expect(orchestrator.snapshot.photoWallEnabled, isTrue);

      // Toggle Photo Wall off directly from the Kiosk Party Photos tab.
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(orchestrator.snapshot.photoWallEnabled, isFalse);

      // Click thumbnail to open enlarged lightbox preview.
      await tester.tap(find.byIcon(Icons.zoom_in));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Approve for TV'), findsOneWidget);

      // Approve from inside the lightbox.
      await tester.tap(find.text('Approve for TV'));
      await tester.pumpAndSettle();
      expect(
        orchestrator.snapshot.partyPhotos.firstWhere((ph) => ph.id == photo.id).approved,
        isTrue,
      );
      expect(find.text('LIVE'), findsWidgets);

      // Close lightbox and switch to Requested Songs tab.
      await tester.tap(find.byTooltip('Close preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Requested Songs'));
      await tester.pumpAndSettle();
      expect(find.text('Requested by Sam'), findsOneWidget);
      expect(find.text('Bohemian Rhapsody'), findsOneWidget);

      // Switch to Stage & Sound tab and test announcements + soundboard buttons.
      await tester.tap(find.text('Stage & Sound'));
      await tester.pumpAndSettle();
      expect(find.text('TV Announcement (/stage)'), findsOneWidget);
      expect(find.text('Soundboard Jingles'), findsOneWidget);
      for (final jingle in SoundboardJingleId.values) {
        expect(find.text(jingle.label), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField).first, 'Cake is ready!');
      final sendBtn = find.text('Send to TV');
      await tester.ensureVisible(sendBtn);
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();
      expect(orchestrator.snapshot.activeStageAnnouncement, 'Cake is ready!');
      expect(find.text('Live: Cake is ready!'), findsOneWidget);

      final clearBtn = find.text('Clear');
      await tester.ensureVisible(clearBtn);
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      expect(orchestrator.snapshot.activeStageAnnouncement, isNull);

      await orchestrator.dispose();
    });
  });
}
