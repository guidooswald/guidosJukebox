import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'audio/dual_deck_orchestrator.dart';
import 'audio/karaoke_processor.dart';
import 'audio/soloud_audio_engine.dart';
import 'audio/soundboard_engine.dart';
import 'audio/track_analyzer.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'data/jukebox_database.dart';
import 'data/library_scanner.dart';
import 'domain/artwork_resolver.dart';
import 'domain/lyrics_resolver.dart';
import 'domain/queue_governance_engine.dart';
import 'domain/wishlist_fetcher.dart';
import 'server/lan_server.dart';
import 'ui/core/jukebox_themes.dart';
import 'ui/screens/jukebox_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final envDataDir = Platform.environment['JUKEBOX_DATA_DIR']?.trim();
  final dataRoot = (envDataDir != null && envDataDir.isNotEmpty)
      ? Directory(envDataDir)
      : Directory(
          p.join(
            (await getApplicationSupportDirectory()).path,
            'guidos_jukebox',
          ),
        );
  if (!dataRoot.existsSync()) {
    dataRoot.createSync(recursive: true);
  }

  final database = await JukeboxDatabase.open(
    p.join(dataRoot.path, 'jukebox.db'),
  );
  database.purgeInvalidTrackPaths();
  final artworkDir = Directory(p.join(dataRoot.path, 'artwork'));
  final scanner = LibraryScanner(
    database: database,
    artworkDirectory: artworkDir,
  );
  final audioEngine = SoLoudAudioEngine();
  final queueEngine = QueueGovernanceEngine();
  final lyricsResolver = LyricsResolver(database: database);
  final artworkResolver = ArtworkResolver(
    database: database,
    artworkDirectory: artworkDir,
  );
  final trackAnalyzer = TrackAnalyzer(
    database: database,
    fallbackSampleReader: (filePath, bins) => SoLoud.instance
        .readSamplesFromFile(filePath, bins, average: true),
  );

  final wishListFetcher = WishListFetcher(
    outputDirectory: Directory(p.join(dataRoot.path, 'wishlist_cache')),
  );
  final karaokeProcessor = KaraokeProcessor(
    cacheDirectory: Directory(p.join(dataRoot.path, 'karaoke_cache')),
  );
  final soundboardEngine = SoundboardEngine(
    cacheDirectory: Directory(p.join(dataRoot.path, 'soundboard_cache')),
  );
  final orchestrator = DualDeckOrchestrator(
    database: database,
    audioEngine: audioEngine,
    queueEngine: queueEngine,
    lyricsResolver: lyricsResolver,
    artworkResolver: artworkResolver,
    trackAnalyzer: trackAnalyzer,
    scanner: scanner,
    wishListFetcher: wishListFetcher,
    karaokeProcessor: karaokeProcessor,
    soundboardEngine: soundboardEngine,
  );
  try {
    await orchestrator.initialize();
  } catch (e, st) {
    debugPrint('Orchestrator initialization failed: $e\n$st');
  }

  final lanServer = LanServer(
    database: database,
    scanner: scanner,
    orchestrator: orchestrator,
    uploadsDirectory: Directory(p.join(dataRoot.path, 'session_uploads')),
    photosDirectory: Directory(p.join(dataRoot.path, 'party_photos')),
  );
  try {
    await lanServer.start();
  } catch (e, st) {
    debugPrint('LAN server start failed: $e\n$st');
  }

  runApp(
    GuidosJukeboxApp(
      database: database,
      scanner: scanner,
      orchestrator: orchestrator,
      lanServer: lanServer,
    ),
  );
}

class GuidosJukeboxApp extends StatefulWidget {
  const GuidosJukeboxApp({
    super.key,
    required this.database,
    required this.scanner,
    required this.orchestrator,
    required this.lanServer,
  });

  final JukeboxDatabase database;
  final LibraryScanner scanner;
  final DualDeckOrchestrator orchestrator;
  final LanServer lanServer;

  @override
  State<GuidosJukeboxApp> createState() => _GuidosJukeboxAppState();
}

class _GuidosJukeboxAppState extends State<GuidosJukeboxApp> {
  late JukeboxPalette _activePalette;

  @override
  void initState() {
    super.initState();
    final savedThemeId = widget.database.getSetting('theme_id');
    _activePalette = JukeboxThemes.byId(savedThemeId);
  }

  void _selectTheme(String themeId) {
    widget.database.setSetting('theme_id', themeId);
    setState(() {
      _activePalette = JukeboxThemes.byId(themeId);
    });
  }

  @override
  void dispose() {
    widget.lanServer.stop();
    widget.orchestrator.dispose();
    widget.database.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Guido's Jukebox",
      debugShowCheckedModeBanner: false,
      theme: JukeboxThemes.buildThemeData(_activePalette),
      builder: (context, child) {
        final content = child ?? const SizedBox.shrink();
        return Platform.isWindows ? ExcludeSemantics(child: content) : content;
      },
      home: JukeboxShell(
        database: widget.database,
        scanner: widget.scanner,
        orchestrator: widget.orchestrator,
        lanServer: widget.lanServer,
        activePalette: _activePalette,
        onSelectTheme: _selectTheme,
      ),
    );
  }
}
