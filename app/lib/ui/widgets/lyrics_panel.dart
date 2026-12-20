import 'dart:math' as math;

import 'package:flutter/rendering.dart';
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
    this.durationMs = 0,
    this.offsetMs = 0,
    this.stageMode = false,
  });

  final LyricsData? lyrics;
  final int positionMs;
  final int durationMs;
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
  bool _userScrolledPlain = false;
  bool _isAutoScrolling = false;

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
    _userScrolledPlain = false;
  }

  @override
  void didUpdateWidget(covariant LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trackChanged = widget.lyrics?.trackId != _lastTrackId;
    if (trackChanged || (widget.lyrics?.lines.length ?? 0) != _lineKeys.length) {
      _rebuildKeys();
      if (trackChanged && _scrollController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          _isAutoScrolling = true;
          try {
            _scrollController.jumpTo(0);
          } finally {
            _isAutoScrolling = false;
          }
        });
      }
    }

    final data = widget.lyrics;
    if (data == null || !data.hasLyrics) return;

    if (!data.isSynced) {
      if (!_userScrolledPlain && widget.durationMs > 0) {
        final frac = (widget.positionMs / widget.durationMs).clamp(0.0, 1.0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _userScrolledPlain || !_scrollController.hasClients) {
            return;
          }
          final maxExtent = _scrollController.position.maxScrollExtent;
          if (maxExtent <= 0) return;
          final target = frac * maxExtent;
          if ((_scrollController.offset - target).abs() >= 1.0) {
            _isAutoScrolling = true;
            try {
              _scrollController.jumpTo(target);
            } finally {
              _isAutoScrolling = false;
            }
          }
        });
      }
      return;
    }

    final lines = data.lines;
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
        padding: EdgeInsets.fromLTRB(
          14,
          36,
          14,
          widget.stageMode ? 28 : 14,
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

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (!_isAutoScrolling &&
            notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) {
          _userScrolledPlain = true;
        }
        return false;
      },
      child: SingleChildScrollView(
        controller: _scrollController,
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
      ),
    );
  }
}
