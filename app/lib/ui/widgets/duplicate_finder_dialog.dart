import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../audio/dual_deck_orchestrator.dart';
import '../../data/jukebox_database.dart';
import '../../domain/duplicate_finder.dart';
import '../core/jukebox_themes.dart';
import '../core/window_controls.dart';
import 'track_metadata_dialog.dart';

/// Settings dialog for scanning, filtering, comparing, and swapping duplicate recordings.
class DuplicateFinderDialog extends StatefulWidget {
  const DuplicateFinderDialog({
    super.key,
    required this.database,
    required this.orchestrator,
  });

  final JukeboxDatabase database;
  final DualDeckOrchestrator orchestrator;

  @override
  State<DuplicateFinderDialog> createState() => _DuplicateFinderDialogState();
}

class _DuplicateFinderDialogState extends State<DuplicateFinderDialog> {
  static const int _pageSize = 50;

  final TextEditingController _searchController = TextEditingController();
  bool _scanning = false;
  DuplicateScanProgress? _progress;
  String? _statusMessage;
  bool _statusIsError = false;
  ({int groupCount, int extraFileCount}) _summary = (
    groupCount: 0,
    extraFileCount: 0,
  );
  List<DuplicateGroup> _groups = const [];
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _reloadGroups(reset: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _reloadGroups({required bool reset}) {
    final offset = reset ? 0 : _groups.length;
    final fetched = widget.database.getDuplicateGroups(
      query: _searchController.text,
      limit: _pageSize + 1,
      offset: offset,
    );
    final hasMore = fetched.length > _pageSize;
    final page = hasMore ? fetched.sublist(0, _pageSize) : fetched;
    setState(() {
      _summary = widget.database.getDuplicateSummary();
      _groups = reset ? page : [..._groups, ...page];
      _hasMore = hasMore;
    });
  }

  Future<void> _runScan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _statusMessage = 'Grouping tracks by normalized artist & title...';
      _statusIsError = false;
      _progress = null;
    });
    try {
      final result = await widget.orchestrator.scanForDuplicates(
        onProgress: (prog) {
          if (!mounted) return;
          setState(() {
            _progress = prog;
            _statusMessage = prog.totalCandidates > 0
                ? 'Inspecting quality ${prog.scannedTracks}/${prog.totalCandidates} across ${prog.duplicateGroups} group(s)...'
                : 'No duplicate groups found.';
          });
        },
      );
      if (!mounted) return;
      _reloadGroups(reset: true);
      setState(() {
        _statusMessage = result.groupsFound == 0
            ? 'Scan complete — no duplicate recordings found.'
            : 'Scan complete — ${result.groupsFound} duplicate group(s), ${result.duplicateFiles} extra file(s).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = 'Duplicate scan failed: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  void _swapVersion(DuplicateGroup group, DuplicateTrackInfo target) {
    final prevPrimary = group.primary;
    final ok = widget.orchestrator.swapPreferredDuplicate(
      fromTrackId: prevPrimary.track.id,
      toTrackId: target.track.id,
    );
    if (ok) {
      _reloadGroups(reset: true);
      setState(() {
        _statusIsError = false;
        _statusMessage =
            'Swapped "${target.track.title}" to ${_formatLabel(target.track.filePath)} (${_formatSize(target.fileSizeBytes)}).';
      });
    }
  }

  void _openMetadata(DuplicateTrackInfo info) {
    showDialog<void>(
      context: context,
      builder: (_) => TrackMetadataDialog(
        track: info.track,
        database: widget.database,
        orchestrator: widget.orchestrator,
      ),
    ).then((_) {
      if (mounted) _reloadGroups(reset: true);
    });
  }

  static String _formatLabel(String filePath) {
    final ext = p.extension(filePath).replaceFirst('.', '').toUpperCase();
    return ext.isEmpty ? 'AUDIO' : ext;
  }

  static String _formatSize(int bytes) {
    if (bytes <= 0) return 'Unknown size';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(2)} MB';
    return '${(bytes / 1024.0).toStringAsFixed(0)} KB';
  }

  static String _formatDuration(int ms) {
    if (ms <= 0) return '--:--';
    final totalSec = (ms / 1000).floor();
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;

    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final autoFilter = widget.orchestrator.snapshot.autoFilterDuplicates;
        final prog = _progress;
        final progressValue =
            (prog != null && prog.totalCandidates > 0)
                ? (prog.scannedTracks / prog.totalCandidates).clamp(0.0, 1.0)
                : null;

        return Dialog(
          backgroundColor: pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: pal.border),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740, maxHeight: 720),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.copy_all_outlined, color: pal.accent, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Duplicate Finder',
                              style: TextStyle(
                                color: pal.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${_summary.groupCount} duplicate group(s) • ${_summary.extraFileCount} extra file(s)',
                              style: TextStyle(
                                color: pal.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close, size: 18, color: pal.textMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: pal.raised,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: pal.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text(
                              'Automatically Filter Duplicates',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: const Text(
                              'Keeps the better audio quality or larger file in Library, Web UI, and Auto-DJ',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            value: autoFilter,
                            onChanged: (v) {
                              widget.orchestrator.setAutoFilterDuplicates(v);
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        FilledButton.icon(
                          onPressed: _scanning ? null : _runScan,
                          icon: _scanning
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.search, size: 16),
                          label: Text(_scanning ? 'Scanning...' : 'Scan Now'),
                        ),
                      ],
                    ),
                  ),
                  if (_scanning) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: progressValue,
                      color: pal.accent,
                      backgroundColor: pal.raised,
                    ),
                  ],
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        color: _statusIsError ? pal.danger : pal.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 36,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => _reloadGroups(reset: true),
                      style: TextStyle(fontSize: 13, color: pal.textPrimary),
                      decoration: InputDecoration(
                        hintText: 'Filter duplicate groups by title, artist, path...',
                        hintStyle: TextStyle(
                          fontSize: 12.5,
                          color: pal.textMuted,
                        ),
                        prefixIcon: Icon(
                          Icons.filter_list,
                          size: 17,
                          color: pal.textMuted,
                        ),
                        contentPadding: EdgeInsets.zero,
                        filled: true,
                        fillColor: pal.raised,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: _groups.isEmpty
                        ? Center(
                            child: Text(
                              _summary.groupCount == 0
                                  ? 'No duplicates indexed yet. Click "Scan Now" to inspect your library.'
                                  : 'No duplicate groups match your filter.',
                              style: TextStyle(
                                color: pal.textMuted,
                                fontSize: 13,
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _groups.length + (_hasMore ? 1 : 0),
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              if (_hasMore && index == _groups.length) {
                                return Center(
                                  child: OutlinedButton.icon(
                                    onPressed: () =>
                                        _reloadGroups(reset: false),
                                    icon: const Icon(
                                      Icons.expand_more,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Show More (${_groups.length} of ${_summary.groupCount})',
                                    ),
                                  ),
                                );
                              }
                              final group = _groups[index];
                              return _buildGroupCard(pal, group);
                            },
                          ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text('Done', style: TextStyle(color: pal.accent)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGroupCard(JukeboxPalette pal, DuplicateGroup group) {
    final primary = group.primary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${primary.track.title} — ${primary.track.artist}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: pal.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
              Text(
                '${group.tracks.length} versions',
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: pal.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final info in group.tracks) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: pal.canvas,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: info.isPrimary ? pal.accent : pal.border,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _badge(
                              pal,
                              info.isPrimary ? 'ACTIVE' : 'ALT',
                              active: info.isPrimary,
                            ),
                            const SizedBox(width: 6),
                            _badge(pal, _formatLabel(info.track.filePath)),
                            const SizedBox(width: 8),
                            Text(
                              [
                                if (info.bitrateKbps > 0)
                                  '${info.bitrateKbps} kbps',
                                _formatSize(info.fileSizeBytes),
                                _formatDuration(info.track.durationMs),
                              ].join(' • '),
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: pal.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          info.track.filePath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: pal.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Inspect metadata',
                    icon: Icon(
                      Icons.info_outline,
                      size: 16,
                      color: pal.textSecondary,
                    ),
                    onPressed: () => _openMetadata(info),
                  ),
                  IconButton(
                    tooltip: 'Show in File Explorer',
                    icon: Icon(
                      Icons.folder_open,
                      size: 16,
                      color: pal.textSecondary,
                    ),
                    onPressed: () =>
                        WindowControls.revealInExplorer(info.track.filePath),
                  ),
                  if (!info.isPrimary)
                    OutlinedButton(
                      onPressed: () => _swapVersion(group, info),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 28),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text(
                        'Use This',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _badge(JukeboxPalette pal, String text, {bool active = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: active ? pal.accent.withValues(alpha: 0.16) : pal.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: active ? pal.accent : pal.border),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w700,
          color: active ? pal.accent : pal.textSecondary,
        ),
      ),
    );
  }
}
