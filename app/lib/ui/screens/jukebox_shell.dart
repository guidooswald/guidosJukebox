import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/app_info.dart';
import '../../core/models/party_curation.dart';
import '../../core/models/playback_state.dart';
import '../../core/models/track.dart';
import '../../core/qr_svg_builder.dart';
import '../../data/jukebox_database.dart';
import '../../data/library_scanner.dart';
import '../../server/lan_server.dart';
import '../core/jukebox_themes.dart';
import '../core/turntable_icon_painter.dart';
import '../core/window_controls.dart';
import '../widgets/animated_queue_list.dart';
import '../widgets/audio_visualizer.dart';
import '../widgets/host_alerts_dialog.dart';
import '../widgets/host_pin_dialog.dart';
import '../widgets/lyrics_panel.dart';
import '../widgets/lyrics_search_dialog.dart';
import '../widgets/pane_resize_handle.dart';
import '../widgets/qr_join_dialog.dart';
import '../widgets/smart_marquee_text.dart';
import '../widgets/song_mix_timeline.dart';
import '../widgets/track_metadata_dialog.dart';
import '../widgets/version_cpu_pill.dart';
import '../widgets/visualizer_header_bar.dart';

/// Main Jukebox Shell: Split Kiosk View + Party Stage Fullscreen Mode.
class JukeboxShell extends StatefulWidget {
  const JukeboxShell({
    super.key,
    required this.database,
    required this.scanner,
    required this.orchestrator,
    required this.lanServer,
    required this.activePalette,
    required this.onSelectTheme,
  });

  final JukeboxDatabase database;
  final LibraryScanner scanner;
  final DualDeckOrchestrator orchestrator;
  final LanServer lanServer;
  final JukeboxPalette activePalette;
  final ValueChanged<String> onSelectTheme;

  @override
  State<JukeboxShell> createState() => _JukeboxShellState();
}

class _JukeboxShellState extends State<JukeboxShell> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  static const int _libraryPageSize = 200;
  List<Track> _libraryResults = [];
  bool _libraryHasMore = false;
  int _libraryTotalCount = 0;
  Map<String, int> _libraryDuplicateCounts = const {};
  String? _selectedGenre;
  String? _selectedDirectory;
  List<({String genre, int count})> _genreCounts = const [];
  List<({String directory, int count})> _directoryCounts = const [];
  bool _isScanning = false;
  String? _scanBanner;
  int _rightTab = 0; // 0 = Up Next Queue, 1 = Library Browser
  bool _largeCoverMode = false;
  bool _userHidLyrics = false;
  bool _isMaximized = false;

  static const double _defaultLeftPaneFraction = 0.60;
  static const double _defaultVisualizerHeight = 145.0;
  static const double _defaultLargeCoverHeight = 192.0;
  static const double _defaultLargeCoverWidthFraction = 0.42;

  double _leftPaneFraction = _defaultLeftPaneFraction;
  double _visualizerHeight = _defaultVisualizerHeight;
  double _largeCoverHeight = _defaultLargeCoverHeight;
  double _largeCoverWidthFraction = _defaultLargeCoverWidthFraction;

  @override
  void initState() {
    super.initState();
    _loadPaneSizes();
    _refreshFilterCounts();
    _refreshSearch();
    _syncMaximizedState();
    widget.orchestrator.libraryVersionNotifier.addListener(_onLibraryChanged);
    widget.orchestrator.noticeNotifier.addListener(_onOrchestratorNotice);
  }

  void _loadPaneSizes() {
    final leftRatio =
        double.tryParse(widget.database.getSetting('kiosk_left_pane_ratio') ?? '');
    if (leftRatio != null) {
      _leftPaneFraction = leftRatio.clamp(0.35, 0.78);
    }
    final visH =
        double.tryParse(widget.database.getSetting('kiosk_visualizer_height') ?? '');
    if (visH != null) {
      _visualizerHeight = visH.clamp(72.0, 420.0);
    }
    final coverH =
        double.tryParse(widget.database.getSetting('kiosk_large_cover_height') ?? '');
    if (coverH != null) {
      _largeCoverHeight = coverH.clamp(156.0, 420.0);
    }
    final coverW = double.tryParse(
      widget.database.getSetting('kiosk_large_cover_width_ratio') ?? '',
    );
    if (coverW != null) {
      _largeCoverWidthFraction = coverW.clamp(0.22, 0.64);
    }
  }

  void _onLibraryChanged() {
    if (mounted) {
      _refreshFilterCounts();
      _refreshSearch();
    }
  }

  void _onOrchestratorNotice() {
    final msg = widget.orchestrator.noticeNotifier.value;
    if (msg == null || !mounted) return;
    widget.orchestrator.noticeNotifier.value = null;
    _showToast(msg);
  }

  void _showTrackMetadata(Track track) {
    showDialog<void>(
      context: context,
      builder: (_) => TrackMetadataDialog(
        track: track,
        database: widget.database,
        orchestrator: widget.orchestrator,
      ),
    );
  }

  void _openLyricsSearch(Track track, int durationMs) {
    showDialog<void>(
      context: context,
      builder: (_) => LyricsSearchDialog(
        track: track,
        lyricsResolver: widget.orchestrator.lyricsResolver,
        trackDurationMs: durationMs,
        onApplyLyrics: (lyrics) {
          widget.orchestrator.applyManualLyrics(track.id, lyrics);
          if (mounted) {
            setState(() => _userHidLyrics = false);
            _showToast('Updated lyrics for "${track.title}"');
          }
        },
      ),
    );
  }

  Future<void> _syncMaximizedState() async {
    final max = await WindowControls.isMaximized();
    if (mounted) {
      setState(() => _isMaximized = max);
    }
  }

  Future<void> _toggleMaximize() async {
    final max = await WindowControls.toggleMaximize();
    if (mounted) {
      setState(() => _isMaximized = max);
    }
  }

  @override
  void dispose() {
    widget.orchestrator.libraryVersionNotifier.removeListener(_onLibraryChanged);
    widget.orchestrator.noticeNotifier.removeListener(_onOrchestratorNotice);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _refreshFilterCounts() {
    _genreCounts = widget.database.getGenreCounts();
    _directoryCounts = widget.database.getDirectoryCounts();
    if (_selectedGenre != null &&
        !_genreCounts.any(
          (g) => g.genre.toLowerCase() == _selectedGenre!.toLowerCase(),
        )) {
      _selectedGenre = null;
    }
    if (_selectedDirectory != null &&
        !_directoryCounts.any(
          (d) =>
              d.directory.toLowerCase() == _selectedDirectory!.toLowerCase(),
        )) {
      _selectedDirectory = null;
    }
  }

  void _refreshSearch() {
    final page = widget.database.searchTracksPage(
      _searchController.text,
      genre: _selectedGenre,
      directory: _selectedDirectory,
      limit: _libraryPageSize,
      offset: 0,
      excludeHiddenDuplicates: widget.orchestrator.snapshot.autoFilterDuplicates,
    );
    final dupCounts = widget.database.getDuplicateCountsByTrackIds(
      page.tracks.map((t) => t.id),
    );
    setState(() {
      _libraryResults = page.tracks;
      _libraryHasMore = page.hasMore;
      _libraryTotalCount = page.totalCount;
      _libraryDuplicateCounts = dupCounts;
    });
  }

  void _loadMoreLibrary() {
    if (!_libraryHasMore) return;
    final page = widget.database.searchTracksPage(
      _searchController.text,
      genre: _selectedGenre,
      directory: _selectedDirectory,
      limit: _libraryPageSize,
      offset: _libraryResults.length,
      excludeHiddenDuplicates: widget.orchestrator.snapshot.autoFilterDuplicates,
    );
    final extraDups = widget.database.getDuplicateCountsByTrackIds(
      page.tracks.map((t) => t.id),
    );
    setState(() {
      _libraryResults = [..._libraryResults, ...page.tracks];
      _libraryHasMore = page.hasMore;
      _libraryTotalCount = page.totalCount;
      _libraryDuplicateCounts = {
        ..._libraryDuplicateCounts,
        ...extraDups,
      };
    });
  }

  String _shortDirLabel(String dir) {
    final base = p.basename(dir);
    return base.isNotEmpty ? base : dir;
  }

  Future<void> _openFilterPicker({
    required String title,
    required String allLabel,
    required String? selectedValue,
    required List<({String value, String label, int count})> items,
    required ValueChanged<String?> onSelected,
  }) async {
    final picked = await showDialog<({bool cleared, String? value})>(
      context: context,
      builder: (_) => _FilterPickerDialog(
        title: title,
        allLabel: allLabel,
        selectedValue: selectedValue,
        items: items,
      ),
    );
    if (picked == null || !mounted) return;
    onSelected(picked.cleared ? null : picked.value);
    _refreshSearch();
  }

  Future<void> _pickAndScanFolder() async {
    String? folderPath;
    widget.orchestrator.audioEngine.setVisualizationActive(false);
    try {
      folderPath = await getDirectoryPath(
        confirmButtonText: 'Select Music Folder',
      );
    } catch (e) {
      _showToast('Could not open folder picker: $e');
      return;
    } finally {
      widget.orchestrator.audioEngine.setVisualizationActive(true);
    }
    if (folderPath == null || folderPath.isEmpty) return;
    await _scanFolderPath(folderPath);
  }

  Future<void> _scanWindowsMusicFolder() async {
    final home = Platform.environment['USERPROFILE'];
    if (home == null) return;
    final musicDir = p.join(home, 'Music');
    if (!Directory(musicDir).existsSync()) {
      _showToast('Windows Music folder not found at $musicDir');
      return;
    }
    await _scanFolderPath(musicDir);
  }

  Future<void> _scanFolderPath(String folderPath) async {
    if (_isScanning) return;
    final wasLibraryEmpty = widget.database.countTracks() == 0;
    setState(() {
      _isScanning = true;
      _scanBanner = 'Starting background scan for $folderPath...';
    });
    try {
      final total = await widget.scanner.scanFolders(
        [folderPath],
        onProgress: (prog) {
          if (!mounted) return;
          setState(() {
            _scanBanner =
                'Background scanning ${prog.scannedFiles}/${prog.totalFiles} files (${prog.indexedTracks} indexed)';
          });
        },
      );
      widget.orchestrator.notifyLibraryMutated();
      _refreshFilterCounts();
      _refreshSearch();
      if (wasLibraryEmpty && mounted) {
        setState(() => _rightTab = 1);
      }
      _showToast('Indexed $total tracks from library.');
      if (widget.orchestrator.snapshot.autoFilterDuplicates ||
          widget.database.getDuplicateSummary().groupCount > 0) {
        unawaited(widget.orchestrator.scanForDuplicates());
      }
    } catch (e) {
      _showToast('Scan error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isScanning = false;
          _scanBanner = null;
        });
      }
    }
  }

  Future<void> _enqueueFromKiosk(Track track) async {
    final res = await widget.orchestrator.enqueueTrack(
      track: track,
      guestId: 'kiosk',
      guestName: 'Kiosk',
      bypassLimits: true,
    );
    if (!res.accepted && res.rejectionReason != null) {
      _showToast(
        res.rejectionReason!,
        duration: const Duration(milliseconds: 3500),
      );
    } else {
      _showToast(res.infoMessage ?? 'Queued "${track.title}"');
    }
  }

  Future<void> _handlePlayNowFromKiosk(Track track) async {
    final queueCount = widget.orchestrator.snapshot.queue.length;
    if (queueCount == 0) {
      await widget.orchestrator.playTrackNow(
        track,
        requestedBy: 'Kiosk',
        forceStandardCrossfade: true,
      );
      return;
    }

    var clearQueue = false;
    final pal = context.palette;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: pal.border),
          ),
          title: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: pal.accent, size: 22),
              const SizedBox(width: 8),
              const Expanded(child: Text('Songs Waiting in Queue')),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '"${track.title}"',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  track.displaySubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: pal.textSecondary),
                ),
                const SizedBox(height: 12),
                Text(
                  'There ${queueCount == 1 ? 'is 1 song' : 'are $queueCount songs'} waiting in the queue. By default, this track will be set as the next song so the queue stays intact.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: pal.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: pal.canvas,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: pal.border),
                  ),
                  child: CheckboxListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    controlAffinity: ListTileControlAffinity.leading,
                    value: clearQueue,
                    onChanged: (v) =>
                        setDialogState(() => clearQueue = v ?? false),
                    title: Text(
                      'Clear existing queue ($queueCount ${queueCount == 1 ? 'song' : 'songs'})',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      'Only applies if you choose "Play Right Now"',
                      style: TextStyle(fontSize: 11, color: pal.textMuted),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(ctx).pop('play_now'),
              icon: const Icon(Icons.play_arrow, size: 16),
              label: const Text('Play Right Now'),
            ),
            FilledButton.icon(
              autofocus: true,
              onPressed: () => Navigator.of(ctx).pop('set_next'),
              icon: const Icon(Icons.queue_play_next, size: 16),
              label: const Text('Set as Next Song'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'set_next') {
      await widget.orchestrator.setTrackAsNext(
        track,
        guestId: 'kiosk',
        guestName: 'Kiosk',
      );
      _showToast('Set "${track.title}" to play next (queue kept intact)');
    } else if (action == 'play_now') {
      await widget.orchestrator.playTrackNow(
        track,
        requestedBy: 'Kiosk',
        clearQueue: clearQueue,
        forceStandardCrossfade: true,
      );
      _showToast(
        clearQueue
            ? 'Crossfading to "${track.title}" (queue cleared)'
            : 'Crossfading to "${track.title}" (queue kept intact)',
      );
    }
  }

  void _showToast(
    String msg, {
    Duration duration = const Duration(seconds: 2),
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: duration),
    );
  }

  bool _trackHasArtwork(Track track) {
    final art = track.artworkPath;
    return art != null && art.isNotEmpty && File(art).existsSync();
  }

  bool _trackHasLyrics(Track track, Set<String> cachedLyricsIds) {
    if (track.hasEmbeddedLyrics) return true;
    if (cachedLyricsIds.contains(track.id)) return true;
    final dir = p.dirname(track.filePath);
    final base = p.basenameWithoutExtension(track.filePath);
    for (final ext in const ['.lrc', '.txt']) {
      if (File(p.join(dir, '$base$ext')).existsSync()) {
        return true;
      }
    }
    return false;
  }

  String _formatDuration(int ms) {
    final totalSec = (ms / 1000).floor().clamp(0, 86400);
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
          setState(() => _rightTab = 1);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _searchFocus.requestFocus();
          });
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (widget.orchestrator.snapshot.isStageMode) {
            widget.orchestrator.setStageMode(false);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: widget.orchestrator,
          builder: (context, _) {
            final snap = widget.orchestrator.snapshot;
            if (snap.isStageMode) {
              return _buildStageMode(pal, snap);
            }
            return Scaffold(
              backgroundColor: pal.canvas,
              body: Column(
                children: [
                  _buildTopBar(pal, snap),
                  if (_scanBanner != null)
                    Container(
                      width: double.infinity,
                      color: pal.raised,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: pal.accent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _scanBanner!,
                            style: TextStyle(
                              fontSize: 12,
                              color: pal.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          const handleSize = PaneResizeHandle.hitThickness;
                          final usable =
                              math.max(1.0, constraints.maxWidth - handleSize);
                          final minLeft = math.min(420.0, usable * 0.45);
                          final maxLeft = math.max(
                            minLeft,
                            usable - math.min(280.0, usable * 0.35),
                          );
                          final leftWidth =
                              (_leftPaneFraction * usable).clamp(minLeft, maxLeft);
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: leftWidth,
                                child: _buildNowPlayingPane(pal, snap),
                              ),
                              PaneResizeHandle(
                                axis: Axis.vertical,
                                tooltip:
                                    'Drag to resize panes • Double-click to reset',
                                onDragDelta: (dx) {
                                  setState(() {
                                    _leftPaneFraction =
                                        ((leftWidth + dx).clamp(minLeft, maxLeft)) /
                                            usable;
                                  });
                                },
                                onDragEnd: () {
                                  widget.database.setSetting(
                                    'kiosk_left_pane_ratio',
                                    _leftPaneFraction.toStringAsFixed(4),
                                  );
                                },
                                onDoubleTap: () {
                                  setState(
                                    () => _leftPaneFraction =
                                        _defaultLeftPaneFraction,
                                  );
                                  widget.database.setSetting(
                                    'kiosk_left_pane_ratio',
                                    _defaultLeftPaneFraction.toStringAsFixed(4),
                                  );
                                },
                              ),
                              Expanded(
                                child: _buildRightPanel(pal, snap),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopBar(JukeboxPalette pal, PlaybackSnapshot snap) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => WindowControls.startDrag(),
      onDoubleTap: _toggleMaximize,
      child: Container(
        padding: const EdgeInsets.only(left: 16, right: 8, top: 8, bottom: 8),
        decoration: BoxDecoration(
          color: pal.surface,
          border: Border(bottom: BorderSide(color: pal.border)),
        ),
        child: Row(
          children: [
            TurntableIcon(
              size: 28,
              isDark: pal.isDark,
              accentColor: pal.accent,
            ),
            const SizedBox(width: 10),
            Text(
              "Guido's Jukebox",
              style: TextStyle(
                color: pal.textPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(width: 8),
            VersionCpuPill(
              onTap: () => WindowControls.openUrl(AppInfo.githubRepoUrl),
            ),
            const Spacer(),
          OutlinedButton.icon(
            onPressed: _isScanning ? null : _pickAndScanFolder,
            icon: const Icon(Icons.folder_open, size: 16),
            label: const Text('Add Folder'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _isScanning ? null : _scanWindowsMusicFolder,
            icon: const Icon(Icons.library_music_outlined, size: 16),
            label: const Text('Scan Music'),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Switch Color Scheme',
            onSelected: widget.onSelectTheme,
            itemBuilder: (context) => [
              const PopupMenuItem<String>(
                enabled: false,
                child: Text(
                  'DARK SCHEMES',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
              ...JukeboxThemes.all.where((t) => t.isDark).map(_themeMenuItem),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                enabled: false,
                child: Text(
                  'BRIGHT SCHEMES',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
              ...JukeboxThemes.all.where((t) => !t.isDark).map(_themeMenuItem),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: pal.raised,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: pal.border),
              ),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: pal.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    pal.name,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: pal.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more, size: 16, color: pal.textSecondary),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (_) => QrJoinDialog(
                  lanUrl: widget.lanServer.lanUrl,
                  stageUrl: widget.lanServer.stageUrl,
                  hostUrl: widget.lanServer.hostUrl,
                  connectedGuests: widget.lanServer.connectedGuestCount,
                  uploadsEnabled: snap.guestUploadsEnabled,
                  wifiSsid: snap.wifiSsid,
                  wifiPassword: snap.wifiPassword,
                  wifiSecurity: snap.wifiSecurity,
                ),
              );
            },
            icon: const Icon(Icons.qr_code_2, size: 16),
            label: const Text('Guest QR'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () => widget.orchestrator.setStageMode(true),
            icon: const Icon(Icons.fullscreen, size: 16),
            label: const Text('Stage'),
          ),
          const SizedBox(width: 8),
          _buildAlertsButton(pal, snap),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (_) => HostSettingsDialog(
                  orchestrator: widget.orchestrator,
                  database: widget.database,
                  scanner: widget.scanner,
                  hostUrl: widget.lanServer.hostUrl,
                ),
              );
            },
            icon: Icon(
              snap.canHostControl ? Icons.tune : Icons.lock_outline,
              size: 16,
            ),
            label: Text(snap.hostPinEnabled && !snap.hostPinUnlocked
                ? 'Unlock PIN'
                : 'Settings'),
          ),
          if (WindowControls.isSupported) ...[
            const SizedBox(width: 10),
            Container(width: 1, height: 22, color: pal.border),
            const SizedBox(width: 6),
            ..._buildWindowControlButtons(pal),
          ],
        ],
      ),
    ),
    );
  }

  Widget _buildAlertsButton(JukeboxPalette pal, PlaybackSnapshot snap) {
    final pendingPhotos = snap.partyPhotos.where((ph) => !ph.approved).length;
    final pendingWishes = snap.wishList
        .where(
          (w) =>
              w.status == WishListStatus.pending ||
              w.status == WishListStatus.fetching ||
              w.status == WishListStatus.failed,
        )
        .length;
    final pendingUploads = snap.pendingUploads.length;
    final alertCount = pendingPhotos + pendingWishes + pendingUploads;
    final hasAlerts = alertCount > 0;

    final tooltipParts = <String>[];
    if (pendingPhotos > 0) tooltipParts.add('$pendingPhotos photo(s)');
    if (pendingWishes > 0) tooltipParts.add('$pendingWishes song request(s)');
    if (pendingUploads > 0) tooltipParts.add('$pendingUploads upload(s)');
    final tooltip = hasAlerts
        ? 'Pending: ${tooltipParts.join(', ')}'
        : 'Host Hub: Announcements, Soundboard, Photos & Requests';

    return Tooltip(
      message: tooltip,
      child: Material(
        color: hasAlerts ? pal.accent.withValues(alpha: 0.18) : pal.raised,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            showDialog<void>(
              context: context,
              builder: (_) => HostAlertsDialog(
                orchestrator: widget.orchestrator,
              ),
            );
          },
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: hasAlerts ? pal.accent : pal.border,
                width: hasAlerts ? 1.4 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  hasAlerts
                      ? Icons.notifications_active
                      : Icons.notifications_none,
                  size: 18,
                  color: hasAlerts ? pal.accent : pal.textSecondary,
                ),
                if (hasAlerts) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5.5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: pal.accent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$alertCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _themeMenuItem(JukeboxPalette theme) {
    final active = theme.id == widget.activePalette.id;
    return PopupMenuItem<String>(
      value: theme.id,
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: theme.accent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(theme.name)),
          if (active) const Icon(Icons.check, size: 16),
        ],
      ),
    );
  }

  Widget _buildNowPlayingPane(JukeboxPalette pal, PlaybackSnapshot snap) {
    final track = snap.currentTrack;
    final nextUpTrack =
        snap.nextTrack ?? (snap.queue.isNotEmpty ? snap.queue.first.track : null);
    final dur = snap.durationMs > 0 ? snap.durationMs : 1;

    final hasResolvedLyrics = snap.currentLyrics?.showInStageView ?? false;
    final autoHiddenNoLyrics = track != null &&
        snap.currentLyrics != null &&
        !hasResolvedLyrics;
    final showLyrics = !_userHidLyrics && !autoHiddenNoLyrics;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!showLyrics && _largeCoverMode) ...[
            // Large cover + compact NEXT UP + full-height expanded visualizer when lyrics are hidden
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onSecondaryTap: track != null
                        ? () => _showTrackMetadata(track)
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildDeckBadgeRow(pal, snap),
                        const SizedBox(height: 8),
                        SmartMarqueeText(
                          track?.title ?? 'No track playing',
                          style: TextStyle(
                            color: pal.textPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 3),
                        SmartMarqueeText(
                          track?.displaySubtitle ??
                              'Click "Scan Music" or "Add Folder" to load tracks',
                          style: TextStyle(
                            color: pal.textSecondary,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _buildNextTrackMiniCard(pal, nextUpTrack, height: 80),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const handleSize = PaneResizeHandle.hitThickness;
                  final usable =
                      math.max(1.0, constraints.maxWidth - handleSize);
                  final minCol = math.min(140.0, usable * 0.30);
                  final maxCol = math.max(minCol, usable * 0.64);
                  final coverColWidth =
                      (_largeCoverWidthFraction * usable).clamp(minCol, maxCol);
                  final maxCoverSide = math.max(96.0, constraints.maxHeight);
                  final coverSize =
                      math.min(coverColWidth, maxCoverSide).clamp(96.0, maxCoverSide);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: coverColWidth,
                        child: Center(
                          child: _buildClickableArtwork(
                            pal,
                            track,
                            coverSize,
                            expanded: true,
                          ),
                        ),
                      ),
                      PaneResizeHandle(
                        axis: Axis.vertical,
                        tooltip:
                            'Drag to resize cover & visualizer • Double-click to reset',
                        onDragDelta: (dx) {
                          setState(() {
                            _largeCoverWidthFraction =
                                ((coverColWidth + dx).clamp(minCol, maxCol)) /
                                    usable;
                          });
                        },
                        onDragEnd: () {
                          widget.database.setSetting(
                            'kiosk_large_cover_width_ratio',
                            _largeCoverWidthFraction.toStringAsFixed(4),
                          );
                        },
                        onDoubleTap: () {
                          setState(
                            () => _largeCoverWidthFraction =
                                _defaultLargeCoverWidthFraction,
                          );
                          widget.database.setSetting(
                            'kiosk_large_cover_width_ratio',
                            _defaultLargeCoverWidthFraction.toStringAsFixed(4),
                          );
                        },
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildVisualizerHeader(
                              pal,
                              snap,
                              compact: true,
                              showLyrics: showLyrics,
                              autoHiddenNoLyrics: autoHiddenNoLyrics,
                            ),
                            const SizedBox(height: 8),
                            Expanded(
                              child: AudioVisualizer(
                                frameListenable: widget
                                    .orchestrator.audioEngine.frameNotifier,
                                preset: snap.activePreset,
                                colorScheme: snap.activeColorScheme,
                                isPlaying: snap.isPlaying,
                                onTap: widget
                                    .orchestrator.cycleVisualizerColorScheme,
                                expandHeight: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ] else if (!showLyrics) ...[
            // Normal cover + full-canvas expanded visualizer when lyrics are hidden
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _buildClickableArtwork(pal, track, 96, expanded: false),
                const SizedBox(width: 14),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onSecondaryTap: track != null
                        ? () => _showTrackMetadata(track)
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildDeckBadgeRow(pal, snap),
                        const SizedBox(height: 8),
                        SmartMarqueeText(
                          track?.title ?? 'No track playing',
                          style: TextStyle(
                            color: pal.textPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 3),
                        SmartMarqueeText(
                          track?.displaySubtitle ??
                              'Click "Scan Music" or "Add Folder" to load tracks',
                          style: TextStyle(
                            color: pal.textSecondary,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _buildNextTrackMiniCard(pal, nextUpTrack, height: 84),
              ],
            ),
            const SizedBox(height: 16),
            _buildVisualizerHeader(
              pal,
              snap,
              showLyrics: showLyrics,
              autoHiddenNoLyrics: autoHiddenNoLyrics,
            ),
            const SizedBox(height: 10),
            Expanded(
              child: AudioVisualizer(
                frameListenable: widget.orchestrator.audioEngine.frameNotifier,
                preset: snap.activePreset,
                colorScheme: snap.activeColorScheme,
                isPlaying: snap.isPlaying,
                onTap: widget.orchestrator.cycleVisualizerColorScheme,
                expandHeight: true,
              ),
            ),
          ] else ...[
            Expanded(
              child: LayoutBuilder(
                builder: (context, area) {
                  final lyricsHeaderAndBox = <Widget>[
                    Row(
                      children: [
                        Text(
                          'SONG LYRICS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.7,
                            color: pal.textMuted,
                          ),
                        ),
                        const Spacer(),
                        if (track != null) ...[
                          OutlinedButton.icon(
                            onPressed: () =>
                                _openLyricsSearch(track, snap.durationMs),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              minimumSize: const Size(0, 26),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.search, size: 13),
                            label: const Text(
                              'Search Lyrics',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (snap.currentLyrics != null)
                          _pill(
                            pal,
                            snap.currentLyrics!.sourceLabel,
                            highlighted: snap.currentLyrics!.hasLyrics,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: pal.canvas,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: pal.border),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ValueListenableBuilder<int>(
                              valueListenable:
                                  widget.orchestrator.positionNotifier,
                              builder: (context, posMs, _) =>
                                  ValueListenableBuilder<int>(
                                valueListenable:
                                    widget.orchestrator.lyricsOffsetNotifier,
                                builder: (context, offsetMs, _) => LyricsPanel(
                                  lyrics: snap.currentLyrics,
                                  positionMs: posMs,
                                  durationMs: snap.durationMs,
                                  offsetMs: offsetMs,
                                ),
                              ),
                            ),
                            if (snap.currentLyrics?.isSynced ?? false)
                              Positioned(
                                top: 8,
                                right: 8,
                                child: _buildLyricsSyncOverlay(pal),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ];

                  if (_largeCoverMode) {
                    final maxTopH = math.max(176.0, area.maxHeight - 150.0);
                    final topH = _largeCoverHeight.clamp(156.0, maxTopH);
                    final coverSize = math
                        .min(topH, area.maxWidth * 0.42)
                        .clamp(120.0, topH);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: topH,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              _buildClickableArtwork(
                                pal,
                                track,
                                coverSize,
                                expanded: true,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onSecondaryTap: track != null
                                                ? () =>
                                                    _showTrackMetadata(track)
                                                : null,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                _buildDeckBadgeRow(pal, snap),
                                                const SizedBox(height: 8),
                                                SmartMarqueeText(
                                                  track?.title ??
                                                      'No track playing',
                                                  style: TextStyle(
                                                    color: pal.textPrimary,
                                                    fontSize: 21,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: -0.4,
                                                  ),
                                                ),
                                                const SizedBox(height: 3),
                                                SmartMarqueeText(
                                                  track?.displaySubtitle ??
                                                      'Click "Scan Music" or "Add Folder" to load tracks',
                                                  style: TextStyle(
                                                    color: pal.textSecondary,
                                                    fontSize: 13.5,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        _buildNextTrackMiniCard(
                                          pal,
                                          nextUpTrack,
                                          height: 80,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    _buildVisualizerHeader(
                                      pal,
                                      snap,
                                      compact: true,
                                      showLyrics: showLyrics,
                                      autoHiddenNoLyrics: autoHiddenNoLyrics,
                                    ),
                                    const SizedBox(height: 6),
                                    Expanded(
                                      child: AudioVisualizer(
                                        frameListenable: widget.orchestrator
                                            .audioEngine.frameNotifier,
                                        preset: snap.activePreset,
                                        colorScheme: snap.activeColorScheme,
                                        isPlaying: snap.isPlaying,
                                        onTap: widget.orchestrator
                                            .cycleVisualizerColorScheme,
                                        expandHeight: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        PaneResizeHandle(
                          axis: Axis.horizontal,
                          tooltip:
                              'Drag to resize cover & lyrics • Double-click to reset',
                          onDragDelta: (dy) {
                            setState(() {
                              _largeCoverHeight =
                                  (topH + dy).clamp(156.0, maxTopH);
                            });
                          },
                          onDragEnd: () {
                            widget.database.setSetting(
                              'kiosk_large_cover_height',
                              _largeCoverHeight.toStringAsFixed(1),
                            );
                          },
                          onDoubleTap: () {
                            setState(
                              () =>
                                  _largeCoverHeight = _defaultLargeCoverHeight,
                            );
                            widget.database.setSetting(
                              'kiosk_large_cover_height',
                              _defaultLargeCoverHeight.toStringAsFixed(1),
                            );
                          },
                        ),
                        ...lyricsHeaderAndBox,
                      ],
                    );
                  }

                  final remH = math.max(220.0, area.maxHeight - 165.0);
                  final maxVisH = math.max(96.0, remH - 120.0);
                  final visH = _visualizerHeight.clamp(72.0, maxVisH);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          _buildClickableArtwork(
                            pal,
                            track,
                            88,
                            expanded: false,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onSecondaryTap: track != null
                                  ? () => _showTrackMetadata(track)
                                  : null,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildDeckBadgeRow(pal, snap),
                                  const SizedBox(height: 8),
                                  SmartMarqueeText(
                                    track?.title ?? 'No track playing',
                                    style: TextStyle(
                                      color: pal.textPrimary,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.4,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  SmartMarqueeText(
                                    track?.displaySubtitle ??
                                        'Click "Scan Music" or "Add Folder" to load tracks',
                                    style: TextStyle(
                                      color: pal.textSecondary,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          _buildNextTrackMiniCard(pal, nextUpTrack, height: 84),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _buildVisualizerHeader(
                        pal,
                        snap,
                        showLyrics: showLyrics,
                        autoHiddenNoLyrics: autoHiddenNoLyrics,
                      ),
                      const SizedBox(height: 10),
                      AudioVisualizer(
                        frameListenable:
                            widget.orchestrator.audioEngine.frameNotifier,
                        preset: snap.activePreset,
                        colorScheme: snap.activeColorScheme,
                        isPlaying: snap.isPlaying,
                        onTap: widget.orchestrator.cycleVisualizerColorScheme,
                        height: visH,
                      ),
                      PaneResizeHandle(
                        axis: Axis.horizontal,
                        tooltip:
                            'Drag to resize visualizer & lyrics • Double-click to reset',
                        onDragDelta: (dy) {
                          setState(() {
                            _visualizerHeight =
                                (visH + dy).clamp(72.0, maxVisH);
                          });
                        },
                        onDragEnd: () {
                          widget.database.setSetting(
                            'kiosk_visualizer_height',
                            _visualizerHeight.toStringAsFixed(1),
                          );
                        },
                        onDoubleTap: () {
                          setState(
                            () => _visualizerHeight = _defaultVisualizerHeight,
                          );
                          widget.database.setSetting(
                            'kiosk_visualizer_height',
                            _defaultVisualizerHeight.toStringAsFixed(1),
                          );
                        },
                      ),
                      ...lyricsHeaderAndBox,
                    ],
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 14),
          SongMixTimeline(
            positionListenable: widget.orchestrator.positionNotifier,
            blendProgressListenable: widget.orchestrator.blendProgressNotifier,
            currentTrack: track,
            previousTrack: snap.previousTrack,
            nextTrack: nextUpTrack,
            followingTrack: snap.followingTrack,
            currentAnalysis: snap.currentAnalysis,
            previousAnalysis: snap.previousAnalysis,
            nextAnalysis: snap.nextAnalysis,
            followingAnalysis: snap.followingAnalysis,
            followingBlendoverPlan: snap.followingBlendoverPlan,
            currentSilenceSpans: snap.currentSilenceSpans,
            previousEndedAtPosMs: snap.previousEndedAtPosMs,
            previousEndOffsetInCurrentMs: snap.previousEndOffsetInCurrentMs,
            previousBlendDurationMs: snap.previousBlendDurationMs,
            introAdaptiveCurve: snap.introAdaptiveCurve,
            colorScheme: snap.waveformColorScheme,
            onTapColorScheme: widget.orchestrator.cycleWaveformColorScheme,
            blendoverPlan: snap.blendoverPlan,
            durationMs: snap.durationMs > 0 ? snap.durationMs : dur,
            isPlaying: snap.isPlaying,
            isBlending: snap.isBlending,
            onSeek: track == null
                ? null
                : (posMs) => widget.orchestrator.seekTo(posMs),
          ),
          const SizedBox(height: 6),
          ValueListenableBuilder<int>(
            valueListenable: widget.orchestrator.positionNotifier,
            builder: (context, posMs, _) {
              final plan = snap.blendoverPlan;
              final blendText = plan != null
                  ? (plan.isBeatAware
                      ? 'Beat-Safe Blend: ${(plan.blendDurationMs / 1000).toStringAsFixed(1)}s (Base ${snap.blendDurationSec.toStringAsFixed(1)}s)'
                      : 'Blend: ${(plan.blendDurationMs / 1000).toStringAsFixed(1)}s Equal-Power')
                  : 'Blend: ${snap.blendDurationSec.toStringAsFixed(1)}s Equal-Power';
              return Row(
                children: [
                  Text(
                    _formatDuration(posMs),
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: pal.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    blendText,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: (plan?.isBeatAware ?? false)
                          ? pal.accent
                          : pal.textMuted,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _formatDuration(snap.durationMs),
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: pal.textSecondary,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Tooltip(
                message: snap.canSkipBack
                    ? 'Crossfade back to previous song (keeps queue intact)'
                    : 'No previous song to go back to yet',
                child: SizedBox(
                  width: 38,
                  height: 36,
                  child: OutlinedButton(
                    onPressed: (snap.canHostControl && snap.canSkipBack)
                        ? widget.orchestrator.blendPrevious
                        : null,
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                    ),
                    child: const Icon(Icons.skip_previous, size: 19),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: widget.orchestrator.togglePlayPause,
                icon: Icon(snap.isPlaying ? Icons.pause : Icons.play_arrow),
                label: Text(snap.isPlaying ? 'Pause' : 'Play'),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: snap.canHostControl
                    ? () => widget.orchestrator.blendNext(manualSkip: true)
                    : null,
                icon: const Icon(Icons.skip_next),
                label: const Text('Blend Next'),
              ),
              const Spacer(),
              Tooltip(
                message: snap.karaokeProcessing
                    ? 'Processing Karaoke audio...'
                    : (snap.karaokeEnabled
                        ? 'Disable Karaoke vocal reduction'
                        : 'Karaoke Mode — reduce center vocals (200 Hz–4 kHz) while keeping bass and highs intact'),
                child: snap.karaokeEnabled
                    ? FilledButton.tonalIcon(
                        onPressed: (snap.canHostControl && !snap.karaokeProcessing)
                            ? widget.orchestrator.toggleKaraokeMode
                            : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: pal.accent.withValues(alpha: 0.2),
                          foregroundColor: pal.accent,
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: Icon(
                          snap.karaokeProcessing
                              ? Icons.hourglass_top
                              : Icons.mic_off,
                          size: 16,
                        ),
                        label: Text(
                          snap.karaokeProcessing ? 'Karaoke...' : 'Karaoke',
                        ),
                      )
                    : OutlinedButton.icon(
                        onPressed: (snap.canHostControl && !snap.karaokeProcessing)
                            ? widget.orchestrator.toggleKaraokeMode
                            : null,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: Icon(
                          snap.karaokeProcessing
                              ? Icons.hourglass_top
                              : Icons.mic_off_outlined,
                          size: 16,
                        ),
                        label: Text(
                          snap.karaokeProcessing ? 'Karaoke...' : 'Karaoke',
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: snap.isSpeechDucked
                    ? 'Restore music volume'
                    : 'Speech Duck — smoothly lower music to 15%',
                child: snap.isSpeechDucked
                    ? FilledButton.tonalIcon(
                        onPressed: snap.canHostControl
                            ? widget.orchestrator.toggleSpeechDuck
                            : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: pal.accent.withValues(alpha: 0.2),
                          foregroundColor: pal.accent,
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.record_voice_over, size: 16),
                        label: const Text('Ducked'),
                      )
                    : OutlinedButton.icon(
                        onPressed: snap.canHostControl
                            ? widget.orchestrator.toggleSpeechDuck
                            : null,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(
                          Icons.record_voice_over_outlined,
                          size: 16,
                        ),
                        label: const Text('Duck'),
                      ),
              ),
              const SizedBox(width: 10),
              Icon(Icons.volume_up, size: 18, color: pal.textSecondary),
              if (snap.maxVolumeCeiling < 0.995) ...[
                const SizedBox(width: 4),
                Text(
                  'MAX ${(snap.maxVolumeCeiling * 100).round()}%',
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: pal.accent,
                  ),
                ),
              ],
              SizedBox(
                width: 132,
                child: Slider(
                  value: snap.volume.clamp(0.0, snap.maxVolumeCeiling),
                  min: 0,
                  max: snap.maxVolumeCeiling.clamp(0.3, 1.0),
                  onChanged: snap.canHostControl
                      ? widget.orchestrator.setVolume
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRightPanel(JukeboxPalette pal, PlaybackSnapshot snap) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment<int>(
                      value: 0,
                      label: Text('Up Next (${snap.queue.length})'),
                    ),
                    ButtonSegment<int>(
                      value: 1,
                      label: Text('Library ($_libraryTotalCount)'),
                    ),
                  ],
                  selected: {_rightTab},
                  onSelectionChanged: (s) => setState(() => _rightTab = s.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _rightTab == 0
                ? _buildQueueList(pal, snap)
                : _buildLibraryList(pal),
          ),
        ],
      ),
    );
  }

  Widget _buildQueueList(JukeboxPalette pal, PlaybackSnapshot snap) {
    if (snap.queue.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.queue_music, size: 40, color: pal.textMuted),
            const SizedBox(height: 10),
            Text(
              'Queue is empty',
              style: TextStyle(
                color: pal.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              snap.autoDjEnabled
                  ? 'Auto-DJ will pick the next track automatically, or add one from Library / QR.'
                  : 'Switch to Library or scan the Guest QR code to add tracks.',
              textAlign: TextAlign.center,
              style: TextStyle(color: pal.textMuted, fontSize: 12.5),
            ),
          ],
        ),
      );
    }

    final queueTrackIds = snap.queue.map((e) => e.track.id).toList();
    final cachedLyricsIds = widget.database.getTrackIdsWithCachedLyrics(
      queueTrackIds,
    );
    final queueDupCounts = widget.database.getDuplicateCountsByTrackIds(
      queueTrackIds,
    );
    return AnimatedQueueList(
      entries: snap.queue,
      canHostControl: snap.canHostControl,
      onToggleVote: (entryId) => widget.orchestrator.toggleVote(
        entryId: entryId,
        guestId: 'kiosk',
      ),
      onRemove: widget.orchestrator.removeQueueEntry,
      onSecondaryTap: _showTrackMetadata,
      hasArtwork: _trackHasArtwork,
      hasLyrics: (track) => _trackHasLyrics(track, cachedLyricsIds),
      hasDuplicate: (track) => (queueDupCounts[track.id] ?? 0) > 1,
    );
  }

  Widget _buildLibraryList(JukeboxPalette pal) {
    final hasActiveFilters = _selectedGenre != null ||
        _selectedDirectory != null ||
        _searchController.text.trim().isNotEmpty;

    final searchBar = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: 36,
        child: TextField(
          controller: _searchController,
          focusNode: _searchFocus,
          onChanged: (_) => _refreshSearch(),
          style: TextStyle(fontSize: 13, color: pal.textPrimary),
          decoration: InputDecoration(
            hintText: 'Search tracks, artists, albums... (Ctrl+K)',
            hintStyle: TextStyle(fontSize: 12.5, color: pal.textMuted),
            prefixIcon: Icon(
              Icons.search,
              size: 18,
              color: pal.textMuted,
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: Icon(
                      Icons.close,
                      size: 16,
                      color: pal.textMuted,
                    ),
                    onPressed: () {
                      _searchController.clear();
                      _refreshSearch();
                    },
                  )
                : null,
            contentPadding: EdgeInsets.zero,
            filled: true,
            fillColor: pal.raised,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: pal.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: pal.accent),
            ),
          ),
        ),
      ),
    );

    final filterBar = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        searchBar,
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: _filterChipButton(
                  pal,
                  icon: Icons.category_outlined,
                  label: _selectedGenre ?? 'Genre',
                  active: _selectedGenre != null,
                  onTap: () => _openFilterPicker(
                    title: 'Filter by Genre',
                    allLabel: 'All Genres',
                    selectedValue: _selectedGenre,
                    items: _genreCounts
                        .map(
                          (g) => (
                            value: g.genre,
                            label: g.genre,
                            count: g.count,
                          ),
                        )
                        .toList(),
                    onSelected: (v) => _selectedGenre = v,
                  ),
                  onClear: _selectedGenre != null
                      ? () {
                          _selectedGenre = null;
                          _refreshSearch();
                        }
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _filterChipButton(
                  pal,
                  icon: Icons.folder_outlined,
                  label: _selectedDirectory != null
                      ? _shortDirLabel(_selectedDirectory!)
                      : 'Folder',
                  active: _selectedDirectory != null,
                  onTap: () => _openFilterPicker(
                    title: 'Filter by Folder',
                    allLabel: 'All Folders',
                    selectedValue: _selectedDirectory,
                    items: _directoryCounts
                        .map(
                          (d) => (
                            value: d.directory,
                            label: d.directory,
                            count: d.count,
                          ),
                        )
                        .toList(),
                    onSelected: (v) => _selectedDirectory = v,
                  ),
                  onClear: _selectedDirectory != null
                      ? () {
                          _selectedDirectory = null;
                          _refreshSearch();
                        }
                      : null,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (_libraryResults.isEmpty) {
      return Column(
        children: [
          filterBar,
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.library_music_outlined,
                    size: 40,
                    color: pal.textMuted,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    hasActiveFilters
                        ? 'No matching tracks'
                        : 'No tracks indexed yet',
                    style: TextStyle(
                      color: pal.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (hasActiveFilters)
                    OutlinedButton.icon(
                      onPressed: () {
                        _searchController.clear();
                        _selectedGenre = null;
                        _selectedDirectory = null;
                        _refreshSearch();
                      },
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                      label: const Text('Clear Filters'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: _scanWindowsMusicFolder,
                      icon: const Icon(Icons.folder_copy_outlined, size: 16),
                      label: const Text('Scan Windows Music Folder'),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        filterBar,
        Expanded(
          child: ListView.separated(
            itemCount: _libraryResults.length + (_libraryHasMore ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              if (_libraryHasMore && index == _libraryResults.length) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: OutlinedButton.icon(
                      onPressed: _loadMoreLibrary,
                      icon: const Icon(Icons.expand_more, size: 16),
                      label: Text(
                        'Show More (${_libraryResults.length} of $_libraryTotalCount)',
                      ),
                    ),
                  ),
                );
              }
              final track = _libraryResults[index];
              final dupCount = _libraryDuplicateCounts[track.id] ?? 0;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onSecondaryTap: () => _showTrackMetadata(track),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: pal.raised,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: pal.border),
                  ),
                  child: Row(
                    children: [
                      _buildArtworkBox(pal, track, 40),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: pal.textPrimary,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                if (track.hasEmbeddedLyrics) ...[
                                  const SizedBox(width: 6),
                                  Tooltip(
                                    message: 'Embedded lyrics in file',
                                    child: Icon(
                                      Icons.lyrics_outlined,
                                      size: 14,
                                      color: pal.accent.withValues(alpha: 0.88),
                                    ),
                                  ),
                                ],
                                if (dupCount > 1) ...[
                                  const SizedBox(width: 5),
                                  Tooltip(
                                    message:
                                        'Duplicate found ($dupCount versions) — right-click to compare or swap',
                                    child: Icon(
                                      Icons.copy_all_outlined,
                                      size: 14,
                                      color: pal.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            Text(
                              track.displaySubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: pal.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Play / Blend Now',
                        icon: Icon(
                          Icons.play_circle_outline,
                          color: pal.textSecondary,
                        ),
                        onPressed: () => _handlePlayNowFromKiosk(track),
                      ),
                      FilledButton(
                        onPressed: () => _enqueueFromKiosk(track),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child:
                            const Text('Queue', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _filterChipButton(
    JukeboxPalette pal, {
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
    VoidCallback? onClear,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: active ? pal.accent.withValues(alpha: 0.14) : pal.raised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? pal.accent : pal.border),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? pal.accent : pal.textSecondary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active ? pal.accent : pal.textSecondary,
                ),
              ),
            ),
            if (onClear != null)
              GestureDetector(
                onTap: onClear,
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(Icons.close, size: 14, color: pal.accent),
                ),
              )
            else
              Icon(Icons.expand_more, size: 15, color: pal.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildStageMode(JukeboxPalette pal, PlaybackSnapshot snap) {
    final track = snap.currentTrack;
    final dur = snap.durationMs > 0 ? snap.durationMs : 1;
    final hasResolvedLyrics = snap.currentLyrics?.showInStageView ?? false;
    final autoHiddenNoLyrics = track != null &&
        snap.currentLyrics != null &&
        !hasResolvedLyrics;
    final showLyrics = !_userHidLyrics && !autoHiddenNoLyrics;

    final upcomingItems = <(Track, String)>[
      if (snap.queue.isNotEmpty)
        ...snap.queue.take(3).map((e) => (e.track, e.guestName))
      else if (snap.nextTrack != null)
        (snap.nextTrack!, 'Auto-DJ'),
    ];

    return Scaffold(
      backgroundColor: pal.canvas,
      body: Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: showLyrics ? 0.45 : 0.90,
              child: AudioVisualizer(
                frameListenable: widget.orchestrator.audioEngine.frameNotifier,
                preset: snap.activePreset,
                colorScheme: snap.activeColorScheme,
                isPlaying: snap.isPlaying,
                onTap: widget.orchestrator.cycleVisualizerColorScheme,
                expandHeight: true,
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onPanStart: (_) => WindowControls.startDrag(),
                    onDoubleTap: _toggleMaximize,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildArtworkBox(pal, track, 74),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SmartMarqueeText(
                                track?.title ?? "Guido's Jukebox",
                                style: TextStyle(
                                  color: pal.textPrimary,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SmartMarqueeText(
                                track?.displaySubtitle ?? 'Party Stage Mode',
                                style: TextStyle(
                                  color: pal.textSecondary,
                                  fontSize: 15,
                                ),
                              ),
                              if (track != null &&
                                  snap.currentDedication != null &&
                                  snap.currentDedication!.trim().isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: pal.accent.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: pal.accent.withValues(alpha: 0.55),
                                    ),
                                  ),
                                  child: Text(
                                    '\u201C${snap.currentDedication!.trim()}\u201D',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: pal.textPrimary,
                                      fontSize: 12.5,
                                      fontStyle: FontStyle.italic,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (snap.currentLyrics != null) ...[
                          _pill(
                            pal,
                            snap.currentLyrics!.sourceLabel,
                            highlighted: snap.currentLyrics!.hasLyrics,
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (snap.isBlending) ...[
                          ValueListenableBuilder<double>(
                            valueListenable:
                                widget.orchestrator.blendProgressNotifier,
                            builder: (context, prog, _) => _blendProgressPill(
                              pal,
                              prog,
                              incomingDeck: snap.activeDeck,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (snap.showQrInStageView) ...[
                          Tooltip(
                            message:
                                'Click for full QR dialog • Right-click to copy QR image',
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => showDialog<void>(
                                  context: context,
                                  builder: (_) => QrJoinDialog(
                                    lanUrl: widget.lanServer.lanUrl,
                                    stageUrl: widget.lanServer.stageUrl,
                                    hostUrl: widget.lanServer.hostUrl,
                                    connectedGuests:
                                        widget.lanServer.connectedGuestCount,
                                    uploadsEnabled: snap.guestUploadsEnabled,
                                    wifiSsid: snap.wifiSsid,
                                    wifiPassword: snap.wifiPassword,
                                    wifiSecurity: snap.wifiSecurity,
                                  ),
                                ),
                                onSecondaryTap: () async {
                                  final messenger =
                                      ScaffoldMessenger.of(context);
                                  final copiedImage =
                                      await copyQrCodeImageToClipboard(
                                    widget.lanServer.lanUrl,
                                  );
                                  if (!mounted) return;
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        copiedImage
                                            ? 'QR code image copied to clipboard!'
                                            : 'Copied QR URL to clipboard: ${widget.lanServer.lanUrl}',
                                      ),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: pal.surface.withValues(alpha: 0.90),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: pal.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (snap.wifiSsid.trim().isNotEmpty) ...[
                                        Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: QrImageView(
                                            data: buildWifiQrPayload(
                                              ssid: snap.wifiSsid,
                                              password: snap.wifiPassword,
                                              security: snap.wifiSecurity,
                                            ),
                                            size: 96,
                                            padding: EdgeInsets.zero,
                                            backgroundColor: Colors.white,
                                            eyeStyle: const QrEyeStyle(
                                              eyeShape: QrEyeShape.square,
                                              color: Color(0xFF111214),
                                            ),
                                            dataModuleStyle:
                                                const QrDataModuleStyle(
                                              dataModuleShape:
                                                  QrDataModuleShape.square,
                                              color: Color(0xFF111214),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '1. JOIN WI-FI',
                                              style: TextStyle(
                                                fontFamily: 'monospace',
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 0.8,
                                                color: pal.accent,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              snap.wifiSsid.trim(),
                                              style: TextStyle(
                                                fontFamily: 'monospace',
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                                color: pal.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(width: 16),
                                      ],
                                      Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: QrImageView(
                                          data: widget.lanServer.lanUrl,
                                          size: 96,
                                          padding: EdgeInsets.zero,
                                          backgroundColor: Colors.white,
                                          eyeStyle: const QrEyeStyle(
                                            eyeShape: QrEyeShape.square,
                                            color: Color(0xFF111214),
                                          ),
                                          dataModuleStyle:
                                              const QrDataModuleStyle(
                                            dataModuleShape:
                                                QrDataModuleShape.square,
                                            color: Color(0xFF111214),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            snap.wifiSsid.trim().isNotEmpty
                                                ? '2. OPEN JUKEBOX'
                                                : 'SCAN TO JOIN',
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.8,
                                              color: pal.accent,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            widget.lanServer.lanUrl,
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: pal.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Tooltip(
                          message: 'Exit Stage Mode (Esc)',
                          child: SizedBox(
                            width: 38,
                            height: 38,
                            child: OutlinedButton(
                              onPressed: () =>
                                  widget.orchestrator.setStageMode(false),
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                side: BorderSide(color: pal.border),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: Icon(
                                Icons.fullscreen_exit,
                                size: 20,
                                color: pal.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        if (WindowControls.isSupported) ...[
                          const SizedBox(width: 8),
                          ..._buildWindowControlButtons(pal),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: showLyrics
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              ValueListenableBuilder<int>(
                                valueListenable:
                                    widget.orchestrator.positionNotifier,
                                builder: (context, posMs, _) =>
                                    ValueListenableBuilder<int>(
                                  valueListenable:
                                      widget.orchestrator.lyricsOffsetNotifier,
                                  builder: (context, offsetMs, _) =>
                                      LyricsPanel(
                                    lyrics: snap.currentLyrics,
                                    positionMs: posMs,
                                    durationMs: snap.durationMs,
                                    offsetMs: offsetMs,
                                    stageMode: true,
                                  ),
                                ),
                              ),
                              if (snap.currentLyrics?.isSynced ?? false)
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  child: _buildLyricsSyncOverlay(pal),
                                ),
                            ],
                          )
                        : Center(
                            child: IgnorePointer(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildArtworkBox(pal, track, 220),
                                  const SizedBox(height: 18),
                                  Text(
                                    track?.title ?? "Guido's Jukebox",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: pal.textPrimary,
                                      fontSize: 34,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    track?.displaySubtitle ?? '',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: pal.textSecondary,
                                      fontSize: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 14),
                  ValueListenableBuilder<int>(
                    valueListenable: widget.orchestrator.positionNotifier,
                    builder: (context, posMs, _) {
                      final frac = snap.durationMs > 0
                          ? (posMs / dur).clamp(0.0, 1.0)
                          : 0.0;
                      return Column(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              height: 8,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: pal.raised.withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: pal.border),
                              ),
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: frac,
                                child: Container(color: pal.accent),
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Text(
                                _formatDuration(posMs),
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: pal.textSecondary,
                                ),
                              ),
                              const Spacer(),
                              if (snap.currentRequestedBy != null)
                                Text(
                                  'By ${snap.currentRequestedBy}',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11.5,
                                    color: pal.textMuted,
                                  ),
                                ),
                              const Spacer(),
                              Text(
                                _formatDuration(snap.durationMs),
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: pal.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: List.generate(3, (i) {
                      final item =
                          i < upcomingItems.length ? upcomingItems[i] : null;
                      return Expanded(
                        child: Container(
                          margin: EdgeInsets.only(right: i < 2 ? 10 : 0),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: pal.surface.withValues(
                              alpha: item != null ? 0.88 : 0.45,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: pal.border),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 24,
                                height: 24,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: pal.raised,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: pal.border),
                                ),
                                child: Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    color: pal.accent,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (item != null) ...[
                                _buildArtworkBox(pal, item.$1, 34),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item?.$1.title ?? '—',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: item != null
                                            ? pal.textPrimary
                                            : pal.textMuted,
                                      ),
                                    ),
                                    Text(
                                      item != null
                                          ? '${item.$1.artist} • ${item.$2}'
                                          : 'Open slot in queue',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: pal.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
          ),
          if (snap.reactionsEnabled)
            Positioned(
              left: 24,
              bottom: 112,
              child: IgnorePointer(
                child: ValueListenableBuilder<StageReactionEvent?>(
                  valueListenable: widget.orchestrator.reactionNotifier,
                  builder: (context, ev, _) {
                    if (ev == null) return const SizedBox.shrink();
                    final ageMs =
                        DateTime.now().millisecondsSinceEpoch - ev.timestampMs;
                    if (ageMs > 4500) return const SizedBox.shrink();
                    return AnimatedOpacity(
                      opacity: ageMs > 3000 ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 500),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: pal.surface.withValues(alpha: 0.90),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: pal.accent.withValues(alpha: 0.65),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              ev.emoji,
                              style: const TextStyle(fontSize: 22),
                            ),
                            if (ev.guestName.trim().isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                ev.guestName,
                                style: TextStyle(
                                  color: pal.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (snap.activeStageAnnouncement != null &&
              snap.activeStageAnnouncement!.trim().isNotEmpty)
            Positioned(
              top: 32,
              left: 32,
              right: 32,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 36,
                      vertical: 28,
                    ),
                    decoration: BoxDecoration(
                      color: pal.canvas.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: pal.accent, width: 3),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.65),
                          blurRadius: 48,
                          offset: const Offset(0, 18),
                        ),
                      ],
                    ),
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'ANNOUNCEMENT',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 2.2,
                                  color: pal.accent,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                snap.activeStageAnnouncement!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: pal.textPrimary,
                                  fontSize: 48,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15,
                                  letterSpacing: -0.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          top: -8,
                          right: -12,
                          child: IconButton(
                            tooltip: 'Dismiss announcement',
                            icon: Icon(Icons.close, color: pal.textMuted),
                            onPressed:
                                widget.orchestrator.clearStageAnnouncement,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDeckBadgeRow(JukeboxPalette pal, PlaybackSnapshot snap) {
    return Row(
      children: [
        snap.isBlending
            ? ValueListenableBuilder<double>(
                valueListenable: widget.orchestrator.blendProgressNotifier,
                builder: (context, prog, _) => _blendProgressPill(
                  pal,
                  prog,
                  incomingDeck: snap.activeDeck,
                ),
              )
            : _pill(
                pal,
                snap.activeDeck == DeckSlot.deckA ? 'DECK A' : 'DECK B',
                highlighted: true,
              ),
        const SizedBox(width: 8),
        if (snap.currentRequestedBy != null)
          Flexible(child: _pill(pal, 'By ${snap.currentRequestedBy}')),
      ],
    );
  }

  Widget _buildVisualizerHeader(
    JukeboxPalette pal,
    PlaybackSnapshot snap, {
    bool compact = false,
    bool showLyrics = true,
    bool autoHiddenNoLyrics = false,
  }) {
    final track = snap.currentTrack;
    return VisualizerHeaderBar(
      activePreset: snap.activePreset,
      onSelectPreset: widget.orchestrator.setVisualizerPreset,
      onToggleLyrics: () => setState(() => _userHidLyrics = !_userHidLyrics),
      onSearchLyrics: track != null
          ? () => _openLyricsSearch(track, snap.durationMs)
          : null,
      compact: compact,
      showLyrics: showLyrics,
      autoHiddenNoLyrics: autoHiddenNoLyrics,
      hasCurrentTrack: track != null,
    );
  }

  List<Widget> _buildWindowControlButtons(JukeboxPalette pal) {
    return [
      _windowBtn(
        icon: Icons.remove,
        tooltip: 'Minimize',
        color: pal.textSecondary,
        hoverBg: pal.raised,
        onTap: WindowControls.minimize,
      ),
      _windowBtn(
        icon: _isMaximized ? Icons.filter_none : Icons.crop_square,
        iconSize: _isMaximized ? 13 : 15,
        tooltip: _isMaximized ? 'Restore' : 'Maximize',
        color: pal.textSecondary,
        hoverBg: pal.raised,
        onTap: _toggleMaximize,
      ),
      _windowBtn(
        icon: Icons.close,
        tooltip: 'Close',
        color: pal.textSecondary,
        hoverBg: pal.danger,
        hoverColor: Colors.white,
        onTap: _confirmAndClose,
      ),
    ];
  }

  Future<void> _confirmAndClose() async {
    if (!widget.orchestrator.snapshot.isPlaying) {
      await WindowControls.close();
      return;
    }
    final pal = widget.activePalette;
    final shouldClose = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: pal.accent),
            const SizedBox(width: 8),
            Text(
              'Music is Playing',
              style: TextStyle(
                color: pal.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        content: Text(
          "Music is currently playing. Close Guido's Jukebox and stop the party?\n\nYour queue will be restored paused next time you open the app.",
          style: TextStyle(color: pal.textSecondary, fontSize: 13.5),
        ),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Playing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'Close App',
              style: TextStyle(color: pal.danger),
            ),
          ),
        ],
      ),
    );
    if (shouldClose == true) {
      await WindowControls.close();
    }
  }

  Widget _windowBtn({
    required IconData icon,
    required String tooltip,
    required Color color,
    required Color hoverBg,
    Color? hoverColor,
    double iconSize = 16,
    required VoidCallback onTap,
  }) {
    return _HoverWindowButton(
      icon: icon,
      tooltip: tooltip,
      color: color,
      hoverBg: hoverBg,
      hoverColor: hoverColor ?? color,
      iconSize: iconSize,
      onTap: onTap,
    );
  }

  Widget _buildNextTrackMiniCard(
    JukeboxPalette pal,
    Track? nextTrack, {
    required double height,
  }) {
    final nextHasArt = nextTrack != null && _trackHasArtwork(nextTrack);
    final nextHasLyrics = nextTrack != null &&
        _trackHasLyrics(
          nextTrack,
          widget.database.getTrackIdsWithCachedLyrics([nextTrack.id]),
        );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTap:
          nextTrack != null ? () => _showTrackMetadata(nextTrack) : null,
      child: Container(
        width: 176,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: pal.raised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: pal.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                _buildArtworkBox(pal, nextTrack, 28),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'NEXT UP',
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: nextTrack != null ? pal.accent : pal.textMuted,
                    ),
                  ),
                ),
                if (nextHasArt)
                  Tooltip(
                    message: 'Cover art available',
                    child: Icon(
                      Icons.image_outlined,
                      size: 13,
                      color: pal.accent.withValues(alpha: 0.88),
                    ),
                  ),
                if (nextHasLyrics) ...[
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Lyrics available',
                    child: Icon(
                      Icons.lyrics_outlined,
                      size: 13,
                      color: pal.accent.withValues(alpha: 0.88),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            SmartMarqueeText(
              nextTrack?.title ?? 'Auto-DJ Ready',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: nextTrack != null ? pal.textPrimary : pal.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            SmartMarqueeText(
              nextTrack?.artist ?? 'Queue a track anytime',
              style: TextStyle(fontSize: 11, color: pal.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClickableArtwork(
    JukeboxPalette pal,
    Track? track,
    double size, {
    required bool expanded,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => setState(() => _largeCoverMode = !_largeCoverMode),
        onSecondaryTap: track != null ? () => _showTrackMetadata(track) : null,
        child: Stack(
          children: [
            _buildArtworkBox(pal, track, size),
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: pal.canvas.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: pal.border),
                ),
                child: Icon(
                  expanded ? Icons.close_fullscreen : Icons.open_in_full,
                  size: 13,
                  color: pal.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _blendProgressPill(
    JukeboxPalette pal,
    double progress, {
    required DeckSlot incomingDeck,
  }) {
    final p = progress.clamp(0.0, 1.0);
    final pct = (p * 100).round();
    final label = incomingDeck == DeckSlot.deckB
        ? 'MIX A → B  $pct%'
        : 'MIX B → A  $pct%';
    return SizedBox(
      width: 152,
      height: 24,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          decoration: BoxDecoration(
            color: pal.raised,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: pal.accent),
          ),
          child: Stack(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: p,
                  heightFactor: 1.0,
                  child: Container(
                    color: pal.accent.withValues(alpha: 0.42),
                  ),
                ),
              ),
              Center(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLyricsSyncOverlay(JukeboxPalette pal) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.orchestrator.lyricsOffsetNotifier,
      builder: (context, offsetMs, _) {
        final sec = offsetMs / 1000.0;
        final label = offsetMs == 0
            ? '0.0s'
            : '${sec > 0 ? '+' : ''}${sec.toStringAsFixed(1)}s';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          decoration: BoxDecoration(
            color: pal.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: pal.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: 'Move lyrics back 0.5s (later)',
                child: InkWell(
                  onTap: () => widget.orchestrator.nudgeLyricsOffset(-500),
                  borderRadius: BorderRadius.circular(5),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.chevron_left,
                          size: 13,
                          color: pal.textSecondary,
                        ),
                        Text(
                          '-0.5s',
                          style: TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            color: pal.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: 'Click to reset lyrics sync offset',
                child: InkWell(
                  onTap: widget.orchestrator.resetLyricsOffset,
                  borderRadius: BorderRadius.circular(5),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: offsetMs != 0
                          ? pal.accent.withValues(alpha: 0.16)
                          : pal.raised,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: offsetMs != 0
                            ? pal.accent.withValues(alpha: 0.6)
                            : pal.border,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 10,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                        color: offsetMs != 0 ? pal.accent : pal.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: 'Move lyrics ahead 0.5s (earlier)',
                child: InkWell(
                  onTap: () => widget.orchestrator.nudgeLyricsOffset(500),
                  borderRadius: BorderRadius.circular(5),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '+0.5s',
                          style: TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            color: pal.textSecondary,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 13,
                          color: pal.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildArtworkBox(JukeboxPalette pal, Track? track, double size) {
    final path = track?.artworkPath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (file.existsSync()) {
        final stat = file.statSync();
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            file,
            key: ValueKey(
              '${track?.id ?? ''}:$path:${stat.modified.millisecondsSinceEpoch}:${stat.size}',
            ),
            width: size,
            height: size,
            fit: BoxFit.cover,
          ),
        );
      }
    }
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.14),
      decoration: BoxDecoration(
        color: pal.raised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: TurntableIcon(
        size: size * 0.72,
        isDark: pal.isDark,
        accentColor: pal.accent,
      ),
    );
  }

  Widget _pill(JukeboxPalette pal, String text, {bool highlighted = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlighted ? pal.accent.withValues(alpha: 0.15) : pal.raised,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: highlighted ? pal.accent : pal.border),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w700,
          color: highlighted ? pal.accent : pal.textSecondary,
        ),
      ),
    );
  }
}

class _HoverWindowButton extends StatefulWidget {
  const _HoverWindowButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.hoverBg,
    required this.hoverColor,
    required this.iconSize,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final Color hoverBg;
  final Color hoverColor;
  final double iconSize;
  final VoidCallback onTap;

  @override
  State<_HoverWindowButton> createState() => _HoverWindowButtonState();
}

class _HoverWindowButtonState extends State<_HoverWindowButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 34,
            height: 30,
            decoration: BoxDecoration(
              color: _hovered ? widget.hoverBg : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: _hovered ? widget.hoverColor : widget.color,
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterPickerDialog extends StatefulWidget {
  const _FilterPickerDialog({
    required this.title,
    required this.allLabel,
    required this.selectedValue,
    required this.items,
  });

  final String title;
  final String allLabel;
  final String? selectedValue;
  final List<({String value, String label, int count})> items;

  @override
  State<_FilterPickerDialog> createState() => _FilterPickerDialogState();
}

class _FilterPickerDialogState extends State<_FilterPickerDialog> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final q = _query.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.items
        : widget.items
            .where((it) => it.label.toLowerCase().contains(q))
            .toList();

    return Dialog(
      backgroundColor: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: pal.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: pal.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, size: 18, color: pal.textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: TextStyle(fontSize: 13, color: pal.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Filter list...',
                  prefixIcon:
                      Icon(Icons.search, size: 18, color: pal.textMuted),
                  filled: true,
                  fillColor: pal.raised,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: pal.border),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: filtered.length + 1,
                  itemBuilder: (ctx, index) {
                    if (index == 0) {
                      final active = widget.selectedValue == null;
                      return ListTile(
                        dense: true,
                        selected: active,
                        title: Text(
                          widget.allLabel,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: active ? pal.accent : pal.textPrimary,
                          ),
                        ),
                        trailing: active
                            ? Icon(Icons.check, size: 16, color: pal.accent)
                            : null,
                        onTap: () => Navigator.of(ctx).pop(
                          (cleared: true, value: null),
                        ),
                      );
                    }
                    final item = filtered[index - 1];
                    final active = widget.selectedValue?.toLowerCase() ==
                        item.value.toLowerCase();
                    return ListTile(
                      dense: true,
                      selected: active,
                      title: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w500,
                          color: active ? pal.accent : pal.textPrimary,
                        ),
                      ),
                      trailing: Text(
                        '${item.count}',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: pal.textMuted,
                        ),
                      ),
                      onTap: () => Navigator.of(ctx).pop(
                        (cleared: false, value: item.value),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
