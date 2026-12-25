import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/models/party_curation.dart';
import '../core/jukebox_themes.dart';

/// Host dialog to review, fetch (via `yt-dlp`), or dismiss guest Wish List requests.
class WishListDialog extends StatefulWidget {
  const WishListDialog({
    super.key,
    required this.orchestrator,
  });

  final DualDeckOrchestrator orchestrator;

  @override
  State<WishListDialog> createState() => _WishListDialogState();
}

class _WishListDialogState extends State<WishListDialog> {
  String? _ytDlpPath;
  bool _checkedYtDlp = false;

  @override
  void initState() {
    super.initState();
    _checkYtDlp();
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
            width: 600,
            height: 460,
            child: Column(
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
                                : 'yt-dlp not found. Install via "winget install yt-dlp.yt-dlp" or set the executable path in Settings.',
                            style: TextStyle(
                              fontSize: 11.8,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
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
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final item = items[i];
                            final color = _statusColor(p, item.status);
                            final isFetching =
                                item.status == WishListStatus.fetching;
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: p.raised,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: p.border),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 1.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color:
                                                    color.withValues(alpha: 0.14),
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
                                                item.query,
                                                style: TextStyle(
                                                  color: p.textPrimary,
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 13,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'Requested by ${item.guestName}',
                                          style: TextStyle(
                                            color: p.textSecondary,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                        if (item.errorMessage != null &&
                                            item.errorMessage!.isNotEmpty) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            item.errorMessage!,
                                            style: TextStyle(
                                              color: p.danger,
                                              fontSize: 11.5,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (item.status != WishListStatus.queued)
                                    FilledButton.tonalIcon(
                                      onPressed: isFetching
                                          ? null
                                          : () => widget.orchestrator
                                              .approveAndFetchWishListItem(
                                                item.id,
                                              ),
                                      icon: const Icon(
                                        Icons.download_outlined,
                                        size: 16,
                                      ),
                                      label: Text(
                                        isFetching
                                            ? 'Fetching...'
                                            : 'Fetch & Queue',
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    tooltip: 'Dismiss request',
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
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Close', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
  }
}
