import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/models/party_curation.dart';
import '../../domain/wishlist_fetcher.dart';
import '../core/jukebox_themes.dart';

/// Reusable panel to review, edit search criteria, pick exact results, fetch (via `yt-dlp`), or dismiss guest Wish List requests.
class WishListPanel extends StatefulWidget {
  const WishListPanel({
    super.key,
    required this.orchestrator,
  });

  final DualDeckOrchestrator orchestrator;

  @override
  State<WishListPanel> createState() => _WishListPanelState();
}

class _WishListPanelState extends State<WishListPanel> {
  static const String _wingetCmd = 'winget install yt-dlp.yt-dlp';
  String? _ytDlpPath;
  bool _checkedYtDlp = false;

  final Map<int, TextEditingController> _queryCtrls = {};
  final Map<int, List<WishListCandidate>> _candidates = {};
  final Map<int, String?> _searchErrors = {};
  final Set<int> _searchingIds = {};

  @override
  void initState() {
    super.initState();
    _checkYtDlp();
  }

  @override
  void dispose() {
    for (final c in _queryCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrlFor(WishListItem item) {
    return _queryCtrls.putIfAbsent(
      item.id,
      () => TextEditingController(text: item.query),
    );
  }

  Future<void> _checkYtDlp() async {
    final fetcher = widget.orchestrator.wishListFetcher;
    if (fetcher == null) {
      if (mounted) setState(() => _checkedYtDlp = true);
      return;
    }
    final found = await fetcher.findYtDlpExecutable(
      configuredPath: widget.orchestrator.snapshot.ytDlpPath,
    );
    if (mounted) {
      setState(() {
        _ytDlpPath = found;
        _checkedYtDlp = true;
      });
    }
  }

  Future<void> _runSearch(WishListItem item) async {
    final query = _ctrlFor(item).text.trim();
    if (query.isEmpty) return;
    setState(() {
      _searchingIds.add(item.id);
      _searchErrors[item.id] = null;
      _candidates[item.id] = const [];
    });
    final res = await widget.orchestrator.searchWishListCandidates(
      query: query,
    );
    if (!mounted) return;
    setState(() {
      _searchingIds.remove(item.id);
      _candidates[item.id] = res.candidates;
      _searchErrors[item.id] = res.error;
    });
  }

  String _formatDur(int sec) {
    if (sec <= 0) return '?:??';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Color _statusColor(JukeboxPalette p, WishListStatus status) {
    switch (status) {
      case WishListStatus.queued:
        return const Color(0xFF34B37E);
      case WishListStatus.fetching:
        return p.accent;
      case WishListStatus.failed:
      case WishListStatus.rejected:
        return p.danger;
      case WishListStatus.pending:
        return const Color(0xFFE0A44B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final items = widget.orchestrator.snapshot.wishList;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
                if (_checkedYtDlp)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: (_ytDlpPath != null
                              ? const Color(0xFF34B37E)
                              : const Color(0xFFE0A44B))
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: (_ytDlpPath != null
                                ? const Color(0xFF34B37E)
                                : const Color(0xFFE0A44B))
                            .withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _ytDlpPath != null
                              ? Icons.check_circle_outline
                              : Icons.info_outline,
                          size: 16,
                          color: _ytDlpPath != null
                              ? const Color(0xFF34B37E)
                              : const Color(0xFFE0A44B),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _ytDlpPath != null
                                ? 'yt-dlp ready: $_ytDlpPath'
                                : 'yt-dlp not found. Run "$_wingetCmd" in PowerShell or set the path in Settings.',
                            style: TextStyle(
                              fontSize: 11.8,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        if (_ytDlpPath == null) ...[
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                const ClipboardData(text: _wingetCmd),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Copied: $_wingetCmd'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            },
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.copy, size: 14),
                            label: const Text('Copy Command'),
                          ),
                        ],
                      ],
                    ),
                  ),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            'No guest Wish List requests yet.\nWhen guests search for a song not in your library, they can request it here.',
                            style: TextStyle(color: p.textMuted, fontSize: 13),
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.separated(
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final item = items[i];
                            final color = _statusColor(p, item.status);
                            final isFetching =
                                item.status == WishListStatus.fetching;
                            final isSearching = _searchingIds.contains(item.id);
                            final candidates = _candidates[item.id] ?? const [];
                            final searchErr = _searchErrors[item.id];
                            final ctrl = _ctrlFor(item);
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: p.raised,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color.withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          item.status.label,
                                          style: TextStyle(
                                            color: color,
                                            fontSize: 9.5,
                                            fontFamily: 'monospace',
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Requested by ${item.guestName}',
                                          style: TextStyle(
                                            color: p.textSecondary,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Dismiss request',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: isFetching
                                            ? null
                                            : () => widget.orchestrator
                                                .rejectWishListItem(item.id),
                                        icon: Icon(
                                          Icons.close,
                                          size: 18,
                                          color: p.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: ctrl,
                                          enabled: !isFetching &&
                                              item.status !=
                                                  WishListStatus.queued,
                                          onSubmitted: (_) => _runSearch(item),
                                          decoration: InputDecoration(
                                            hintText:
                                                'Edit search query or paste URL...',
                                            isDense: true,
                                            filled: true,
                                            fillColor: p.surface,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (item.status !=
                                          WishListStatus.queued) ...[
                                        const SizedBox(width: 8),
                                        FilledButton.tonalIcon(
                                          onPressed: (isFetching || isSearching)
                                              ? null
                                              : () => _runSearch(item),
                                          icon: Icon(
                                            isSearching
                                                ? Icons.hourglass_top
                                                : Icons.search,
                                            size: 16,
                                          ),
                                          label: Text(
                                            isSearching
                                                ? 'Searching...'
                                                : 'Search',
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        OutlinedButton(
                                          onPressed: isFetching
                                              ? null
                                              : () => widget.orchestrator
                                                  .approveAndFetchWishListItem(
                                                    item.id,
                                                    overrideQuery: ctrl.text,
                                                  ),
                                          child: Text(
                                            isFetching
                                                ? 'Fetching...'
                                                : 'Quick Fetch',
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (item.errorMessage != null &&
                                      item.errorMessage!.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      item.errorMessage!,
                                      style: TextStyle(
                                        color: p.danger,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                  if (searchErr != null &&
                                      searchErr.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      searchErr,
                                      style: TextStyle(
                                        color: p.danger,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                  if (candidates.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      decoration: BoxDecoration(
                                        color: p.surface,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: p.border),
                                      ),
                                      child: Column(
                                        children: [
                                          for (var c = 0;
                                              c < candidates.length;
                                              c++) ...[
                                            if (c > 0)
                                              Divider(
                                                height: 1,
                                                color: p.border,
                                              ),
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 7,
                                              ),
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          candidates[c].title,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            color:
                                                                p.textPrimary,
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                        Text(
                                                          '${candidates[c].channel} • ${_formatDur(candidates[c].durationSec)}',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            color: p.textMuted,
                                                            fontSize: 11,
                                                          ),
                                                        ),
                                                      ],
                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  FilledButton.tonal(
                                                    onPressed: isFetching
                                                        ? null
                                                        : () {
                                                            setState(() {
                                                              _candidates.remove(
                                                                item.id,
                                                              );
                                                            });
                                                            widget.orchestrator
                                                                .approveAndFetchWishListItem(
                                                              item.id,
                                                              overrideQuery:
                                                                  ctrl.text,
                                                              selectedUrl:
                                                                  candidates[c]
                                                                      .url,
                                                              selectedTitle:
                                                                  candidates[c]
                                                                      .title,
                                                            );
                                                          },
                                                    style: FilledButton
                                                        .styleFrom(
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                    ),
                                                    child: const Text(
                                                      'Select & Queue',
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
      },
    );
  }
}

/// Host dialog wrapper around [WishListPanel].
class WishListDialog extends StatelessWidget {
  const WishListDialog({
    super.key,
    required this.orchestrator,
  });

  final DualDeckOrchestrator orchestrator;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.playlist_add, color: p.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Song Wish List',
              style: TextStyle(
                color: p.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 720,
        height: 540,
        child: WishListPanel(orchestrator: orchestrator),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Close', style: TextStyle(color: p.accent)),
        ),
      ],
    );
  }
}
