import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/models/party_curation.dart';
import '../core/jukebox_themes.dart';

/// Displays Party Session Recap statistics, chronological play log, and M3U/CSV export.
class PartyHistoryDialog extends StatefulWidget {
  const PartyHistoryDialog({
    super.key,
    required this.orchestrator,
  });

  final DualDeckOrchestrator orchestrator;

  @override
  State<PartyHistoryDialog> createState() => _PartyHistoryDialogState();
}

class _PartyHistoryDialogState extends State<PartyHistoryDialog> {
  String? _statusMsg;

  Future<void> _exportFile({
    required String suggestedName,
    required String extension,
    required String label,
    required String contents,
  }) async {
    try {
      final location = await getSaveLocation(
        suggestedName: suggestedName,
        acceptedTypeGroups: [
          XTypeGroup(label: label, extensions: [extension]),
        ],
      );
      if (location == null) return;
      final file = File(location.path);
      await file.writeAsString(contents, flush: true);
      if (mounted) {
        setState(() => _statusMsg = 'Exported to ${file.path}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMsg = 'Export failed: $e');
      }
    }
  }

  String _fmtClock(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final PartyRecapStats stats = widget.orchestrator.getPartyRecapStats();
        return AlertDialog(
          title: Row(
            children: [
              Icon(Icons.history, color: p.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Party History & Recap',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 600,
            height: 490,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _statCard(p, 'PLAYED', '${stats.totalPlayed}'),
                    const SizedBox(width: 8),
                    _statCard(p, 'SKIPPED', '${stats.skippedCount}'),
                    const SizedBox(width: 8),
                    _statCard(p, 'GUESTS', '${stats.uniqueGuests}'),
                  ],
                ),
                if (stats.topGuests.isNotEmpty || stats.topGenres.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final g in stats.topGuests.take(4))
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'DJ: ${g.name} (${g.count})',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      for (final g in stats.topGenres.take(4))
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${g.genre} (${g.count})',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                Expanded(
                  child: stats.entries.isEmpty
                      ? Center(
                          child: Text(
                            'No songs played yet in this session.',
                            style: TextStyle(color: p.textMuted, fontSize: 13),
                          ),
                        )
                      : ListView.separated(
                          itemCount: stats.entries.length,
                          separatorBuilder: (_, _) =>
                              Divider(height: 1, color: p.border),
                          itemBuilder: (_, i) {
                            final e = stats.entries[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 48,
                                    child: Text(
                                      _fmtClock(e.startedAtMs),
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11.5,
                                        color: p.textMuted,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          e.title,
                                          style: TextStyle(
                                            color: p.textPrimary,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Text(
                                          '${e.artist} • ${e.guestName}${e.wasSkipped ? ' • skipped' : ''}',
                                          style: TextStyle(
                                            color: p.textSecondary,
                                            fontSize: 11.5,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                if (_statusMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _statusMsg!,
                    style: TextStyle(color: p.accent, fontSize: 11.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          actions: [
            OutlinedButton.icon(
              onPressed: () {
                widget.orchestrator.startNewPartySession();
                setState(() => _statusMsg = 'Started new party session recap');
              },
              icon: const Icon(Icons.restart_alt, size: 16),
              label: const Text('New Session'),
            ),
            OutlinedButton.icon(
              onPressed: stats.entries.isEmpty
                  ? null
                  : () => _exportFile(
                        suggestedName: 'party-playlist.m3u',
                        extension: 'm3u',
                        label: 'M3U Playlist',
                        contents: stats.toM3u(),
                      ),
              icon: const Icon(Icons.queue_music, size: 16),
              label: const Text('Export M3U'),
            ),
            FilledButton.icon(
              onPressed: stats.entries.isEmpty
                  ? null
                  : () => _exportFile(
                        suggestedName: 'party-history.csv',
                        extension: 'csv',
                        label: 'CSV History',
                        contents: stats.toCsv(),
                      ),
              icon: const Icon(Icons.download, size: 16),
              label: const Text('Export CSV'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Close', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
  }

  Widget _statCard(JukeboxPalette p, String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: p.raised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.border),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                color: p.accent,
                fontSize: 22,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                color: p.textMuted,
                fontSize: 10,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
