import 'package:material_ui/material_ui.dart';

import '../../core/models/queue_entry.dart';
import '../../core/models/track.dart';
import '../core/jukebox_themes.dart';

/// Queue list that smoothly animates row reordering after upvotes and locks slot #1.
class AnimatedQueueList extends StatefulWidget {
  const AnimatedQueueList({
    super.key,
    required this.entries,
    required this.canHostControl,
    required this.onToggleVote,
    required this.onRemove,
    required this.onSecondaryTap,
    this.hasArtwork,
    this.hasLyrics,
    this.hasDuplicate,
  });

  final List<QueueEntry> entries;
  final bool canHostControl;
  final ValueChanged<String> onToggleVote;
  final ValueChanged<String> onRemove;
  final ValueChanged<Track> onSecondaryTap;
  final bool Function(Track track)? hasArtwork;
  final bool Function(Track track)? hasLyrics;
  final bool Function(Track track)? hasDuplicate;

  @override
  State<AnimatedQueueList> createState() => _AnimatedQueueListState();
}

class _AnimatedQueueListState extends State<AnimatedQueueList>
    with TickerProviderStateMixin {
  static const double _fallbackStride = 68.0;
  static const double _separatorHeight = 8.0;

  late final AnimationController _moveController;
  late final AnimationController _highlightController;
  final GlobalKey _firstRowKey = GlobalKey();

  Map<String, int> _previousIndexById = {};
  Map<String, double> _pendingDeltaYById = {};
  Set<String> _promotedIds = {};

  @override
  void initState() {
    super.initState();
    _moveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      value: 1.0,
    );
    _highlightController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
      value: 1.0,
    );
    _previousIndexById = {
      for (var i = 0; i < widget.entries.length; i++) widget.entries[i].id: i,
    };
  }

  double _measureStride() {
    final ctx = _firstRowKey.currentContext;
    final box = ctx?.findRenderObject();
    if (box is RenderBox && box.hasSize && box.size.height > 20) {
      return box.size.height + _separatorHeight;
    }
    return _fallbackStride;
  }

  @override
  void didUpdateWidget(covariant AnimatedQueueList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final stride = _measureStride();
    final nextDeltas = <String, double>{};
    final nextPromoted = <String>{};

    for (var newIdx = 0; newIdx < widget.entries.length; newIdx++) {
      final entry = widget.entries[newIdx];
      final oldIdx = _previousIndexById[entry.id];
      if (oldIdx != null && oldIdx != newIdx) {
        nextDeltas[entry.id] = (oldIdx - newIdx) * stride;
        if (newIdx < oldIdx) {
          nextPromoted.add(entry.id);
        }
      }
    }

    _previousIndexById = {
      for (var i = 0; i < widget.entries.length; i++) widget.entries[i].id: i,
    };

    if (nextDeltas.isNotEmpty) {
      _pendingDeltaYById = nextDeltas;
      _promotedIds = nextPromoted;
      _moveController.forward(from: 0.0);
      if (nextPromoted.isNotEmpty) {
        _highlightController.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _moveController.dispose();
    _highlightController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;

    return AnimatedBuilder(
      animation: Listenable.merge([_moveController, _highlightController]),
      builder: (context, _) {
        final moveT = Curves.easeOutCubic.transform(_moveController.value);
        final highlightFade =
            1.0 - Curves.easeOut.transform(_highlightController.value);

        return ListView.separated(
          itemCount: widget.entries.length,
          separatorBuilder: (_, _) => const SizedBox(height: _separatorHeight),
          itemBuilder: (context, index) {
            final entry = widget.entries[index];
            final isLockedNext = index == 0 && !entry.isAutoDj;
            final isOwn = !entry.isAutoDj && entry.guestId == 'kiosk';
            final voted = entry.voterIds.contains('kiosk');
            final showArtwork = widget.hasArtwork != null
                ? widget.hasArtwork!(entry.track)
                : (entry.track.artworkPath != null &&
                    entry.track.artworkPath!.isNotEmpty);
            final showLyrics = widget.hasLyrics != null
                ? widget.hasLyrics!(entry.track)
                : entry.track.hasEmbeddedLyrics;
            final showDuplicate = widget.hasDuplicate != null
                ? widget.hasDuplicate!(entry.track)
                : false;

            final deltaY = _pendingDeltaYById[entry.id] ?? 0.0;
            final currentOffsetY = deltaY * (1.0 - moveT);
            final isPromoted = _promotedIds.contains(entry.id);
            final flash = isPromoted ? highlightFade : 0.0;

            final bgColor = flash > 0.01
                ? Color.lerp(
                    pal.raised,
                    pal.accent.withValues(alpha: 0.16),
                    flash,
                  )!
                : pal.raised;
            final borderColor = flash > 0.01
                ? Color.lerp(pal.border, pal.accent, flash)!
                : (isLockedNext
                    ? pal.accent.withValues(alpha: 0.55)
                    : pal.border);

            return Transform.translate(
              key: ValueKey('queue_item_${entry.id}'),
              offset: Offset(0, currentOffsetY),
              child: GestureDetector(
                key: index == 0 ? _firstRowKey : null,
                behavior: HitTestBehavior.opaque,
                onSecondaryTap: () => widget.onSecondaryTap(entry.track),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isLockedNext
                              ? pal.accent.withValues(alpha: 0.14)
                              : pal.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isLockedNext ? pal.accent : pal.border,
                          ),
                        ),
                        child: isLockedNext
                            ? Icon(
                                Icons.lock_outline,
                                size: 13.5,
                                color: pal.accent,
                              )
                            : Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: pal.textSecondary,
                                ),
                              ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    entry.track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: pal.textPrimary,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                if (showArtwork) ...[
                                  const SizedBox(width: 6),
                                  Tooltip(
                                    message: 'Cover art available',
                                    child: Icon(
                                      Icons.image_outlined,
                                      size: 13.5,
                                      color: pal.accent.withValues(alpha: 0.88),
                                    ),
                                  ),
                                ],
                                if (showLyrics) ...[
                                  const SizedBox(width: 5),
                                  Tooltip(
                                    message: 'Lyrics available',
                                    child: Icon(
                                      Icons.lyrics_outlined,
                                      size: 13.5,
                                      color: pal.accent.withValues(alpha: 0.88),
                                    ),
                                  ),
                                ],
                                if (showDuplicate) ...[
                                  const SizedBox(width: 5),
                                  Tooltip(
                                    message:
                                        'Duplicate versions available — right-click to compare or swap',
                                    child: Icon(
                                      Icons.copy_all_outlined,
                                      size: 13.5,
                                      color: pal.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${entry.track.artist} • ${entry.guestName} (R${entry.roundIndex})',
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
                      if (isLockedNext)
                        Tooltip(
                          message:
                              'Locked as next song — upvotes move songs up to #2 max',
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: pal.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: pal.accent.withValues(alpha: 0.6),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.lock_outline,
                                  size: 12,
                                  color: pal.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'NEXT',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                    color: pal.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Tooltip(
                          message: isOwn
                              ? 'You cannot upvote your own song'
                              : 'Upvote song',
                          child: OutlinedButton(
                            onPressed: isOwn
                                ? null
                                : () => widget.onToggleVote(entry.id),
                            style: OutlinedButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              side: BorderSide(
                                color: voted ? pal.accent : pal.border,
                              ),
                            ),
                            child: Text(
                              '▲ ${entry.voteScore}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                color: isOwn
                                    ? pal.textMuted
                                    : (voted ? pal.accent : pal.textPrimary),
                              ),
                            ),
                          ),
                        ),
                      if (widget.canHostControl) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Remove from queue',
                          icon: Icon(
                            Icons.close,
                            size: 16,
                            color: pal.textMuted,
                          ),
                          onPressed: () => widget.onRemove(entry.id),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
