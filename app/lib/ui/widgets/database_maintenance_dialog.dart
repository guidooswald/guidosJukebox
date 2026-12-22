import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../data/jukebox_database.dart';
import '../../data/library_scanner.dart';
import '../core/jukebox_themes.dart';
import '../core/window_controls.dart';

/// Database statistics inspector and maintenance control dialog launched from Settings.
class DatabaseMaintenanceDialog extends StatefulWidget {
  const DatabaseMaintenanceDialog({
    super.key,
    required this.database,
    required this.scanner,
    required this.orchestrator,
  });

  final JukeboxDatabase database;
  final LibraryScanner scanner;
  final DualDeckOrchestrator orchestrator;

  @override
  State<DatabaseMaintenanceDialog> createState() =>
      _DatabaseMaintenanceDialogState();
}

class _DatabaseMaintenanceDialogState extends State<DatabaseMaintenanceDialog> {
  late DatabaseStats _stats;
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  void _loadStats() {
    _stats = widget.database.getStats(
      artworkDirectory: widget.scanner.artworkDirectory,
    );
  }

  void _refreshStats() {
    setState(() {
      _loadStats();
    });
  }

  void _setStatus(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
      _loadStats();
    });
  }

  Future<void> _removeUnavailableSongs() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = 'Checking indexed files for missing or unplayable tracks...';
      _statusIsError = false;
    });
    await Future<void>.delayed(Duration.zero);
    try {
      final removedIds = await widget.scanner.purgeUnplayableTracksInBackground(
        onProgress: (checked, total) {
          if (!mounted) return;
          setState(() {
            _statusMessage =
                'Checking ${_formatCount(checked)} / ${_formatCount(total)} indexed file(s)...';
          });
        },
      );
      if (removedIds.isNotEmpty) {
        widget.orchestrator.onTracksRemoved(removedIds);
      } else {
        widget.orchestrator.notifyLibraryMutated();
      }
      final removed = removedIds.length;
      _setStatus(
        removed == 0
            ? 'All indexed tracks are playable and available on disk.'
            : 'Removed $removed unavailable/unplayable track(s) from the database.',
      );
    } catch (e) {
      _setStatus('Cleanup failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rescanFolders() async {
    if (_busy) return;
    var folders = _stats.indexedFolders;
    if (folders.isEmpty) {
      widget.orchestrator.audioEngine.setVisualizationActive(false);
      String? picked;
      try {
        picked = await getDirectoryPath(
          confirmButtonText: 'Select Music Folder to Scan',
        );
      } catch (e) {
        _setStatus('Could not open folder picker: $e', isError: true);
        return;
      } finally {
        widget.orchestrator.audioEngine.setVisualizationActive(true);
      }
      if (picked == null || picked.isEmpty) return;
      folders = [picked];
    }

    setState(() {
      _busy = true;
      _statusMessage = 'Re-scanning ${folders.length} library folder(s)...';
      _statusIsError = false;
    });
    try {
      final total = await widget.scanner.scanFolders(
        folders,
        onProgress: (prog) {
          if (!mounted) return;
          setState(() {
            _statusMessage =
                'Scanning ${prog.scannedFiles}/${prog.totalFiles} files (${prog.indexedTracks} indexed)...';
          });
        },
      );
      widget.orchestrator.notifyLibraryMutated();
      _setStatus('Re-scan complete — $total playable track(s) indexed.');
    } catch (e) {
      _setStatus('Re-scan failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _optimizeAndVacuum() async {
    if (_busy) return;
    final beforeBytes = _stats.dbSizeBytes;
    setState(() {
      _busy = true;
      _statusMessage = 'Rebuilding FTS5 search index and compacting database...';
      _statusIsError = false;
    });
    await Future<void>.delayed(Duration.zero);
    try {
      final rebuilt = widget.database.rebuildFtsAndVacuum();
      final afterStats = widget.database.getStats(
        artworkDirectory: widget.scanner.artworkDirectory,
      );
      _setStatus(
        'Optimized ($rebuilt FTS entries rebuilt) — ${_formatBytes(beforeBytes)} → ${_formatBytes(afterStats.dbSizeBytes)}.',
      );
    } catch (e) {
      _setStatus('Optimization failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearLyricsCache() {
    if (_busy) return;
    final count = widget.database.clearLyricsCache();
    _setStatus('Cleared $count cached lyrics entry/entries.');
  }

  void _clearAnalysisCache() {
    if (_busy) return;
    final count = widget.database.clearAnalysisCache();
    _setStatus(
      'Cleared $count waveform/beat analysis cache entry/entries (tracks will re-analyze on play).',
    );
  }

  void _clearPlayHistory() {
    if (_busy) return;
    final count = widget.database.clearPlayHistory();
    widget.orchestrator.clearPlayHistoryCooldowns();
    _setStatus('Cleared $count play history record(s).');
  }

  Future<void> _confirmAndRemoveFolder(String folder) async {
    if (_busy) return;
    final pal = context.palette;
    final trackCount = widget.database.countTracksInFolder(folder);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: pal.danger),
        ),
        title: Row(
          children: [
            Icon(Icons.folder_delete_outlined, color: pal.danger),
            const SizedBox(width: 8),
            const Text('Remove Music Folder'),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Text(
            'Remove "$folder" and its ${_formatCount(trackCount)} indexed track(s) from the library, queue, and caches?\n\nYour audio files on disk will NOT be deleted.',
            style: const TextStyle(fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: pal.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.delete_outline, size: 16),
            label: const Text('Remove Folder'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = 'Removing "$folder" from the library...';
      _statusIsError = false;
    });
    await Future<void>.delayed(Duration.zero);
    try {
      final result = widget.database.removeFolder(
        folder,
        artworkDirectory: widget.scanner.artworkDirectory,
      );
      widget.orchestrator.onTracksRemoved(result.removedTrackIds);
      _setStatus(
        'Removed folder "$folder" and ${_formatCount(result.removedTracks)} indexed track(s) from the library.',
      );
    } catch (e) {
      _setStatus('Failed to remove folder: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndPurgeAll() async {
    if (_busy) return;
    final pal = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: pal.danger),
        ),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: pal.danger),
            const SizedBox(width: 8),
            const Text('Confirm Complete Purge'),
          ],
        ),
        content: const SizedBox(
          width: 420,
          child: Text(
            'This will stop playback, clear the active queue, and permanently remove all indexed songs, cached artwork, waveform/beat analyses, lyrics cache, play history, and remembered library folders.\n\nYour audio files on disk will NOT be touched. Host settings (theme, crossfade, PIN) are preserved.',
            style: TextStyle(fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: pal.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.delete_forever_outlined, size: 16),
            label: const Text('Purge Database'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = 'Purging database and clearing caches...';
      _statusIsError = false;
    });
    try {
      await widget.orchestrator.stopAndClearPlaybackForPurge();
      widget.database.purgeEntireLibrary(
        artworkDirectory: widget.scanner.artworkDirectory,
      );
      _setStatus(
        'Database purged cleanly. Use "Add Folder" or "Re-scan" to index tracks again.',
      );
    } catch (e) {
      _setStatus('Purge failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final formatsText = _stats.formatBreakdown.isEmpty
        ? 'No indexed files'
        : _stats.formatBreakdown.entries
            .take(4)
            .map((e) => '${e.value} ${e.key}')
            .join(' • ');

    return Dialog(
      backgroundColor: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: pal.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.storage_outlined, color: pal.accent, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Database Maintenance',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: pal.textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh Stats',
                    onPressed: _busy ? null : _refreshStats,
                    icon: Icon(Icons.refresh, size: 18, color: pal.textSecondary),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, size: 18, color: pal.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_stats.dbFilePath != null) ...[
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  decoration: BoxDecoration(
                    color: pal.canvas,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: pal.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          _stats.dbFilePath!,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: pal.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () =>
                            WindowControls.revealInExplorer(_stats.dbFilePath!),
                        icon: const Icon(Icons.folder_open, size: 14),
                        label: const Text(
                          'Show in Explorer',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Live Stats Grid (3 × 2)
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _statCard(
                            pal,
                            label: 'TRACKS INDEXED',
                            value: _formatCount(_stats.trackCount),
                            sub: formatsText,
                          ),
                          _statCard(
                            pal,
                            label: 'DATABASE SIZE',
                            value: _formatBytes(_stats.dbSizeBytes),
                            sub: 'SQLite + WAL + FTS5',
                          ),
                          _statCard(
                            pal,
                            label: 'ARTWORK CACHE',
                            value: '${_formatCount(_stats.artworkCacheFiles)} files',
                            sub:
                                '${_formatBytes(_stats.artworkCacheBytes)} • ${_formatCount(_stats.tracksWithArtworkCount)} linked',
                          ),
                          _statCard(
                            pal,
                            label: 'WAVEFORM / BEAT CACHE',
                            value: _formatCount(_stats.trackAnalysisCount),
                            sub: 'Tracks pre-analyzed',
                          ),
                          _statCard(
                            pal,
                            label: 'LYRICS CACHE',
                            value: _formatCount(_stats.lyricsCacheCount),
                            sub: 'Cached lyrics lookups',
                          ),
                          _statCard(
                            pal,
                            label: 'PLAY HISTORY & FTS',
                            value: '${_formatCount(_stats.playHistoryCount)} plays',
                            sub: 'FTS rows: ${_formatCount(_stats.ftsCount)}',
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'TRACKED LIBRARY FOLDERS',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: pal.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (_stats.indexedFolders.isEmpty)
                        Text(
                          'No folders recorded yet — click "Re-scan Library Folders" to pick one.',
                          style: TextStyle(fontSize: 12, color: pal.textMuted),
                        )
                      else
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _stats.indexedFolders.map((folder) {
                            final count =
                                widget.database.countTracksInFolder(folder);
                            return Container(
                              padding: const EdgeInsets.fromLTRB(9, 4, 4, 4),
                              decoration: BoxDecoration(
                                color: pal.raised,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: pal.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      folder,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'monospace',
                                        color: pal.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _formatCount(count),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontFamily: 'monospace',
                                      color: pal.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Tooltip(
                                    message: 'Remove folder from library',
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(4),
                                      onTap: _busy
                                          ? null
                                          : () =>
                                              _confirmAndRemoveFolder(folder),
                                      child: Padding(
                                        padding: const EdgeInsets.all(2),
                                        child: Icon(
                                          Icons.close,
                                          size: 14,
                                          color: _busy
                                              ? pal.textMuted
                                              : pal.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: _statusIsError
                                ? pal.danger.withValues(alpha: 0.12)
                                : pal.accent.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _statusIsError ? pal.danger : pal.accent,
                            ),
                          ),
                          child: Row(
                            children: [
                              if (_busy) ...[
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: pal.accent,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: Text(
                                  _statusMessage!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: _statusIsError
                                        ? pal.danger
                                        : pal.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Divider(height: 1, color: pal.border),
                      const SizedBox(height: 14),
                      Text(
                        'MAINTENANCE TASKS',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: pal.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _busy ? null : _removeUnavailableSongs,
                            icon: const Icon(
                              Icons.cleaning_services_outlined,
                              size: 16,
                            ),
                            label: const Text('Remove Unavailable Songs'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _rescanFolders,
                            icon: const Icon(Icons.refresh, size: 16),
                            label: const Text('Re-scan Library Folders'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _optimizeAndVacuum,
                            icon: const Icon(Icons.compress, size: 16),
                            label: const Text('Rebuild FTS & Vacuum'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: _busy ? null : _clearAnalysisCache,
                            child: const Text('Clear Waveform/Beat Cache'),
                          ),
                          OutlinedButton(
                            onPressed: _busy ? null : _clearLyricsCache,
                            child: const Text('Clear Lyrics Cache'),
                          ),
                          OutlinedButton(
                            onPressed: _busy ? null : _clearPlayHistory,
                            child: const Text('Clear Play History'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: pal.danger.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: pal.danger.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Complete Database Purge',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: pal.danger,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Wipes all tracks, queue, artwork, analysis, lyrics cache, and play history. Audio files on disk are kept.',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: pal.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: pal.danger,
                              ),
                              onPressed: _busy ? null : _confirmAndPurgeAll,
                              icon: const Icon(
                                Icons.delete_forever_outlined,
                                size: 16,
                              ),
                              label: const Text('Purge All'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: Text('Done', style: TextStyle(color: pal.accent)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statCard(
    JukeboxPalette pal, {
    required String label,
    required String value,
    required String sub,
  }) {
    return Container(
      width: 204,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: pal.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              color: pal.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: pal.textSecondary),
          ),
        ],
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  static String _formatCount(int value) {
    final digits = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return buf.toString();
  }
}
