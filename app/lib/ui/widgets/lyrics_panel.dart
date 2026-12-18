import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/lyrics_data.dart';
import '../../domain/lrc_parser.dart';
import '../core/jukebox_themes.dart';

/// Displays synchronized scrolling lyrics centered accurately via GlobalKey ensuring exact line alignment.
class LyricsPanel extends StatefulWidget {
  const LyricsPanel({
    super.key,
    required this.lyrics,
    required this.positionMs,
    this.offsetMs = 0,
    this.stageMode = false,
  });

  final LyricsData? lyrics;
  final int positionMs;
  final int offsetMs;
  final bool stageMode;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<LyricsPanel> {
  final ScrollController _scrollController = ScrollController();
  List<GlobalKey> _lineKeys = const [];
  int _lastActiveIdx = -1;
  String? _lastTrackId;

  @override
  void initState() {
    super.initState();
    _rebuildKeys();
  }

  void _rebuildKeys() {
    final lines = widget.lyrics?.lines ?? const [];
    _lineKeys = List<GlobalKey>.generate(lines.length, (_) => GlobalKey());
    _lastTrackId = widget.lyrics?.trackId;
    _lastActiveIdx = -1;
  }

  @override
  void didUpdateWidget(covariant LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lyrics?.trackId != _lastTrackId ||
        (widget.lyrics?.lines.length ?? 0) != _lineKeys.length) {
      _rebuildKeys();
    }

    final lines = widget.lyrics?.lines ?? const [];
    if (lines.isEmpty) return;

    final effectivePos = math.max(0, widget.positionMs + widget.offsetMs);
    final idx = LrcParser.activeLineIndex(lines, effectivePos);
    if (idx != _lastActiveIdx && idx >= 0 && idx < _lineKeys.length) {
      _lastActiveIdx = idx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || idx >= _lineKeys.length) return;
        final ctx = _lineKeys[idx].currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.36,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        }
      });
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
      final effectivePos = math.max(0, widget.positionMs + widget.offsetMs);
      final activeIdx = LrcParser.activeLineIndex(data.lines, effectivePos);
      return SingleChildScrollView(
        controller: _scrollController,
        padding: EdgeInsets.symmetric(
          vertical: widget.stageMode ? 28 : 14,
          horizontal: 14,
        ),
        child: Column(
          crossAxisAlignment: widget.stageMode
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < data.lines.length; index++)
              AnimatedDefaultTextStyle(
                key: _lineKeys[index],
                duration: const Duration(milliseconds: 180),
                style: TextStyle(
                  fontSize: widget.stageMode
                      ? (index == activeIdx ? 28 : 20)
                      : (index == activeIdx ? 16.5 : 13.5),
                  fontWeight:
                      index == activeIdx ? FontWeight.w700 : FontWeight.w500,
                  color: index == activeIdx
                      ? p.textPrimary
                      : (index < activeIdx ? p.textMuted : p.textSecondary),
                  height: 1.45,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: widget.stageMode ? 8 : 4.5,
                  ),
                  child: Text(
                    data.lines[index].text,
                    textAlign:
                        widget.stageMode ? TextAlign.center : TextAlign.left,
                  ),
                ),
              ),
          ],
        ),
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
