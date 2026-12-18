import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Displays single-line text statically when it fits, and smoothly scrolls back-and-forth when it overflows.
class SmartMarqueeText extends StatefulWidget {
  const SmartMarqueeText(
    this.text, {
    super.key,
    required this.style,
    this.speedPxPerSec = 36.0,
    this.pauseAtEnds = const Duration(milliseconds: 1800),
  });

  final String text;
  final TextStyle style;
  final double speedPxPerSec;
  final Duration pauseAtEnds;

  @override
  State<SmartMarqueeText> createState() => _SmartMarqueeTextState();
}

class _SmartMarqueeTextState extends State<SmartMarqueeText> {
  final ScrollController _scroll = ScrollController();
  Timer? _loopTimer;
  double _lastMaxScroll = 0.0;
  bool _isAnimating = false;

  @override
  void didUpdateWidget(covariant SmartMarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _stopLoop();
      if (_scroll.hasClients) {
        _scroll.jumpTo(0.0);
      }
      _scheduleLoop();
    }
  }

  @override
  void dispose() {
    _stopLoop();
    _scroll.dispose();
    super.dispose();
  }

  void _stopLoop() {
    _loopTimer?.cancel();
    _loopTimer = null;
    _isAnimating = false;
  }

  void _scheduleLoop() {
    _loopTimer?.cancel();
    if (_lastMaxScroll <= 2.0) return;
    _loopTimer = Timer(widget.pauseAtEnds, () {
      unawaited(_runCycle());
    });
  }

  Future<void> _runCycle() async {
    if (!mounted || !_scroll.hasClients || _lastMaxScroll <= 2.0 || _isAnimating) {
      return;
    }
    _isAnimating = true;
    try {
      while (mounted && _scroll.hasClients && _lastMaxScroll > 2.0) {
        final distance = _lastMaxScroll;
        final ms = ((distance / widget.speedPxPerSec) * 1000).round().clamp(900, 12000);
        await _scroll.animateTo(
          distance,
          duration: Duration(milliseconds: ms),
          curve: Curves.easeInOut,
        );
        if (!mounted || !_scroll.hasClients) break;
        await Future<void>.delayed(widget.pauseAtEnds);
        if (!mounted || !_scroll.hasClients) break;
        await _scroll.animateTo(
          0.0,
          duration: Duration(milliseconds: (ms * 0.65).round().clamp(700, 8000)),
          curve: Curves.easeInOut,
        );
        if (!mounted || !_scroll.hasClients) break;
        await Future<void>.delayed(widget.pauseAtEnds);
      }
    } catch (_) {
      // Ignore canceled scroll animations on disposal/resize.
    } finally {
      _isAnimating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
        )..layout();

        final textWidth = painter.width;
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : textWidth;
        final overflow = (textWidth - maxWidth).clamp(0.0, double.infinity);

        if (overflow <= 2.0) {
          _lastMaxScroll = 0.0;
          _stopLoop();
          return Text(
            widget.text,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: widget.style,
          );
        }

        if ((overflow - _lastMaxScroll).abs() > 2.0) {
          _lastMaxScroll = overflow;
          WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleLoop());
        } else if (!_isAnimating && _loopTimer == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleLoop());
        }

        return ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            colors: [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0.0, 0.03, 0.94, 1.0],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            child: Text(
              widget.text,
              maxLines: 1,
              softWrap: false,
              style: widget.style,
            ),
          ),
        );
      },
    );
  }
}
