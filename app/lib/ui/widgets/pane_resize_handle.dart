import 'package:material_ui/material_ui.dart';

import '../core/jukebox_themes.dart';

/// Draggable industrial Hi-Fi splitter bar for resizing adjacent Kiosk panes.
///
/// Use [Axis.vertical] for a vertical divider dragged left/right (between
/// side-by-side panes) and [Axis.horizontal] for a horizontal divider dragged
/// up/down (between stacked panes). Double-click resets via [onDoubleTap].
class PaneResizeHandle extends StatefulWidget {
  const PaneResizeHandle({
    super.key,
    required this.axis,
    required this.onDragDelta,
    this.onDragEnd,
    this.onDoubleTap,
    this.tooltip = 'Drag to resize • Double-click to reset',
  });

  final Axis axis;
  final ValueChanged<double> onDragDelta;
  final VoidCallback? onDragEnd;
  final VoidCallback? onDoubleTap;
  final String tooltip;

  static const double hitThickness = 14.0;

  @override
  State<PaneResizeHandle> createState() => _PaneResizeHandleState();
}

class _PaneResizeHandleState extends State<PaneResizeHandle> {
  bool _hovering = false;
  bool _dragging = false;

  bool get _isVertical => widget.axis == Axis.vertical;

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final active = _hovering || _dragging;

    final pillWidth = _isVertical ? (active ? 4.0 : 3.0) : (active ? 44.0 : 36.0);
    final pillHeight =
        _isVertical ? (active ? 44.0 : 36.0) : (active ? 4.0 : 3.0);

    final handleBody = MouseRegion(
      cursor: _isVertical
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onDoubleTap,
        onHorizontalDragStart: _isVertical
            ? (_) => setState(() => _dragging = true)
            : null,
        onHorizontalDragUpdate: _isVertical
            ? (details) => widget.onDragDelta(details.delta.dx)
            : null,
        onHorizontalDragEnd: _isVertical
            ? (_) {
                setState(() => _dragging = false);
                widget.onDragEnd?.call();
              }
            : null,
        onHorizontalDragCancel: _isVertical
            ? () {
                setState(() => _dragging = false);
                widget.onDragEnd?.call();
              }
            : null,
        onVerticalDragStart: !_isVertical
            ? (_) => setState(() => _dragging = true)
            : null,
        onVerticalDragUpdate: !_isVertical
            ? (details) => widget.onDragDelta(details.delta.dy)
            : null,
        onVerticalDragEnd: !_isVertical
            ? (_) {
                setState(() => _dragging = false);
                widget.onDragEnd?.call();
              }
            : null,
        onVerticalDragCancel: !_isVertical
            ? () {
                setState(() => _dragging = false);
                widget.onDragEnd?.call();
              }
            : null,
        child: SizedBox(
          width: _isVertical ? PaneResizeHandle.hitThickness : double.infinity,
          height: _isVertical ? double.infinity : PaneResizeHandle.hitThickness,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: pillWidth,
              height: pillHeight,
              decoration: BoxDecoration(
                color: active ? pal.accent : pal.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip.isEmpty) return handleBody;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: handleBody,
    );
  }
}
