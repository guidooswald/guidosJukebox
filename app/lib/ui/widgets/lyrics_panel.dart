import 'package:material_ui/material_ui.dart';

import '../../core/models/lyrics_data.dart';
import '../../domain/lrc_parser.dart';
import '../core/jukebox_themes.dart';

/// Displays synchronized scrolling lyrics (or plain lyrics) synced to active deck playback.
class LyricsPanel extends StatefulWidget {
  const LyricsPanel({
    super.key,
    required this.lyrics,
    required this.positionMs,
    this.stageMode = false,
  });

  final LyricsData? lyrics;
  final int positionMs;
  final bool stageMode;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<LyricsPanel> {
  final ScrollController _scrollController = ScrollController();
  int _lastActiveIdx = -1;

  @override
  void didUpdateWidget(covariant LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lines = widget.lyrics?.lines ?? const [];
    if (lines.isEmpty) return;

    final idx = LrcParser.activeLineIndex(lines, widget.positionMs);
    if (idx != _lastActiveIdx && idx >= 0 && _scrollController.hasClients) {
      _lastActiveIdx = idx;
      final itemHeight = widget.stageMode ? 52.0 : 34.0;
      final targetOffset =
          (idx * itemHeight - (_scrollController.position.viewportDimension * 0.35))
              .clamp(0.0, _scrollController.position.maxScrollExtent);
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final data = widget.lyrics;

    if (data == null) {
      return Center(
        child: Text(
          'Select or queue a track to load lyrics.',
          style: TextStyle(color: p.textMuted, fontSize: 13),
        ),
      );
    }

    if (!data.hasLyrics) {
      return Center(
        child: Text(
          'Instrumental or no lyrics available for this track.',
          style: TextStyle(color: p.textMuted, fontSize: 13),
        ),
      );
    }

    if (data.isSynced && data.lines.isNotEmpty) {
      final activeIdx = LrcParser.activeLineIndex(data.lines, widget.positionMs);
      return ListView.builder(
        controller: _scrollController,
        padding: EdgeInsets.symmetric(
          vertical: widget.stageMode ? 24 : 10,
          horizontal: 12,
        ),
        itemCount: data.lines.length,
        itemBuilder: (context, index) {
          final isActive = index == activeIdx;
          final isPast = index < activeIdx;
          return AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            style: TextStyle(
              fontSize: widget.stageMode
                  ? (isActive ? 28 : 20)
                  : (isActive ? 17 : 13.5),
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
              color: isActive
                  ? p.textPrimary
                  : (isPast ? p.textMuted : p.textSecondary),
              height: 1.45,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: widget.stageMode ? 8 : 4),
              child: Text(
                data.lines[index].text,
                textAlign:
                    widget.stageMode ? TextAlign.center : TextAlign.left,
              ),
            ),
          );
        },
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Text(
        data.plainText,
        textAlign: widget.stageMode ? TextAlign.center : TextAlign.left,
        style: TextStyle(
          color: p.textSecondary,
          fontSize: widget.stageMode ? 18 : 13.5,
          height: 1.55,
        ),
      ),
    );
  }
}
