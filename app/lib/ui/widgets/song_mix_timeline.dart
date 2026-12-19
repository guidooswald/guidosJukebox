import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/blendover_curve.dart';
import '../../core/models/track.dart';
import '../../core/models/track_analysis.dart';
import '../core/jukebox_themes.dart';

/// Full-song scrolling multi-band waveform timeline (Bass / Vocals / Instruments)
/// displaying 20% playback history, 80% upcoming track, and the live mix-in overlap
/// with the next track.
class SongMixTimeline extends StatefulWidget {
  const SongMixTimeline({
    super.key,
    required this.positionListenable,
    required this.blendProgressListenable,
    required this.currentTrack,
    required this.nextTrack,
    required this.currentAnalysis,
    required this.nextAnalysis,
    required this.blendoverPlan,
    required this.durationMs,
    required this.isPlaying,
    required this.isBlending,
    this.onSeek,
    this.height = 88,
  });

  final ValueListenable<int> positionListenable;
  final ValueListenable<double> blendProgressListenable;
  final Track? currentTrack;
  final Track? nextTrack;
  final TrackAnalysis? currentAnalysis;
  final TrackAnalysis? nextAnalysis;
  final BlendoverPlan? blendoverPlan;
  final int durationMs;
  final bool isPlaying;
  final bool isBlending;
  final ValueChanged<int>? onSeek;
  final double height;

  @override
  State<SongMixTimeline> createState() => _SongMixTimelineState();
}

class _SongMixTimelineState extends State<SongMixTimeline>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  int _lastAnchorPosMs = 0;
  DateTime _lastAnchorTime = DateTime.now();
  double _smoothPosMs = 0.0;
  bool _isDragging = false;
  double? _dragPosMs;

  @override
  void initState() {
    super.initState();
    _lastAnchorPosMs = widget.positionListenable.value;
    _smoothPosMs = _lastAnchorPosMs.toDouble();
    _lastAnchorTime = DateTime.now();
    widget.positionListenable.addListener(_onPositionAnchor);
    _ticker = createTicker(_onTick);
    if (widget.isPlaying) {
      _ticker.start();
    }
  }

  void _onPositionAnchor() {
    _lastAnchorPosMs = widget.positionListenable.value;
    _lastAnchorTime = DateTime.now();
    if (!widget.isPlaying || _isDragging) {
      _smoothPosMs = _lastAnchorPosMs.toDouble();
      if (mounted) setState(() {});
    }
  }

  void _onTick(Duration _) {
    if (!mounted) return;
    if (_isDragging && _dragPosMs != null) {
      _smoothPosMs = _dragPosMs!;
    } else if (widget.isPlaying) {
      final elapsed =
          DateTime.now().difference(_lastAnchorTime).inMilliseconds;
      // Smoothly extrapolate between 50ms audio engine polls.
      final extrapolated = _lastAnchorPosMs + elapsed.clamp(0, 120);
      final maxDur = widget.durationMs > 0 ? widget.durationMs : extrapolated;
      _smoothPosMs = extrapolated.clamp(0, maxDur).toDouble();
    } else {
      _smoothPosMs = _lastAnchorPosMs.toDouble();
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant SongMixTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionListenable != widget.positionListenable) {
      oldWidget.positionListenable.removeListener(_onPositionAnchor);
      widget.positionListenable.addListener(_onPositionAnchor);
      _lastAnchorPosMs = widget.positionListenable.value;
      _smoothPosMs = _lastAnchorPosMs.toDouble();
      _lastAnchorTime = DateTime.now();
    }
    if (oldWidget.currentTrack?.id != widget.currentTrack?.id) {
      _lastAnchorPosMs = widget.positionListenable.value;
      _smoothPosMs = _lastAnchorPosMs.toDouble();
      _lastAnchorTime = DateTime.now();
    }
    if (widget.isPlaying && !_ticker.isActive) {
      _lastAnchorTime = DateTime.now();
      _ticker.start();
    } else if (!widget.isPlaying && _ticker.isActive) {
      _ticker.stop();
      _smoothPosMs = widget.positionListenable.value.toDouble();
    }
  }

  @override
  void dispose() {
    widget.positionListenable.removeListener(_onPositionAnchor);
    _ticker.dispose();
    super.dispose();
  }

  void _seekFromLocalX(double localX, double width) {
    if (widget.onSeek == null || widget.durationMs <= 0 || width <= 0) return;
    final playheadX = width * 0.20;
    final upcomingSpanMs = math.max(30000, widget.durationMs).toDouble();
    final pxPerMs = (width * 0.80) / upcomingSpanMs;
    final targetMs = (_smoothPosMs + (localX - playheadX) / pxPerMs)
        .round()
        .clamp(0, widget.durationMs);
    _dragPosMs = targetMs.toDouble();
    _smoothPosMs = targetMs.toDouble();
    _lastAnchorPosMs = targetMs;
    _lastAnchorTime = DateTime.now();
    widget.onSeek!(targetMs);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final canSeek = widget.onSeek != null &&
        widget.currentTrack != null &&
        widget.durationMs > 0;

    final bassColor =
        pal.isDark ? const Color(0xFFE85D2A) : const Color(0xFFD1481B);
    final vocalColor =
        pal.isDark ? const Color(0xFF2D9CDB) : const Color(0xFF1A7BB5);
    final instColor =
        pal.isDark ? const Color(0xFF34C78B) : const Color(0xFF1E9B67);

    final effectiveDur = widget.durationMs > 0
        ? widget.durationMs
        : (widget.currentAnalysis?.durationMs ?? 0);
    final plan = widget.blendoverPlan;
    final blendMs = plan?.blendDurationMs ?? 6000;
    final triggerMs = plan?.triggerPositionMs ??
        math.max(0, effectiveDur - math.min(blendMs, (effectiveDur * 0.45).round()));

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final child = Container(
          height: widget.height,
          width: double.infinity,
          decoration: BoxDecoration(
            color: pal.canvas,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: pal.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _SongMixTimelinePainter(
                  palette: pal,
                  bassColor: bassColor,
                  vocalColor: vocalColor,
                  instColor: instColor,
                  smoothPosMs: _smoothPosMs,
                  durationMs: effectiveDur,
                  triggerMs: triggerMs,
                  blendMs: blendMs,
                  isBeatAware: plan?.isBeatAware ?? false,
                  outgoingBeatEndMs: plan?.outgoingBeatEndMs,
                  incomingBeatStartMs: plan?.incomingBeatStartMs,
                  currentAnalysis: widget.currentAnalysis,
                  nextAnalysis: widget.nextAnalysis,
                  hasCurrentTrack: widget.currentTrack != null,
                  hasNextTrack: widget.nextTrack != null,
                  isBlending: widget.isBlending,
                ),
              ),
              // Compact HUD legend & status badges
              Positioned(
                top: 5,
                left: 8,
                right: 8,
                child: IgnorePointer(
                  child: Row(
                    children: [
                      _legendDot(bassColor, 'Bass', pal),
                      const SizedBox(width: 8),
                      _legendDot(vocalColor, 'Vocals', pal),
                      const SizedBox(width: 8),
                      _legendDot(instColor, 'Instruments', pal),
                      if (plan != null && widget.currentTrack != null) ...[
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: plan.isBeatAware
                                ? pal.accent.withValues(alpha: 0.16)
                                : pal.surface.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: plan.isBeatAware
                                  ? pal.accent.withValues(alpha: 0.7)
                                  : pal.border,
                            ),
                          ),
                          child: Text(
                            plan.isBeatAware
                                ? 'BEAT-SAFE ${(plan.blendDurationMs / 1000).toStringAsFixed(1)}s'
                                : 'MIX ${(plan.blendDurationMs / 1000).toStringAsFixed(1)}s',
                            style: TextStyle(
                              fontSize: 9,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              color: plan.isBeatAware
                                  ? pal.accent
                                  : pal.textMuted,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      if (widget.nextTrack != null)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: width * 0.36),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: pal.surface.withValues(alpha: 0.88),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: pal.border),
                            ),
                            child: Text(
                              'NEXT → ${widget.nextTrack!.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w600,
                                color: pal.textSecondary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (widget.currentTrack == null)
                Center(
                  child: Text(
                    'Full-song mix timeline ready — load a track to inspect bass, vocals & instruments',
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: pal.textMuted,
                    ),
                  ),
                ),
            ],
          ),
        );

        if (!canSeek) return child;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _seekFromLocalX(d.localPosition.dx, width),
            onHorizontalDragStart: (d) {
              _isDragging = true;
              _seekFromLocalX(d.localPosition.dx, width);
            },
            onHorizontalDragUpdate: (d) =>
                _seekFromLocalX(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) {
              _isDragging = false;
              _dragPosMs = null;
            },
            onHorizontalDragCancel: () {
              _isDragging = false;
              _dragPosMs = null;
            },
            child: child,
          ),
        );
      },
    );
  }

  Widget _legendDot(Color color, String label, JukeboxPalette pal) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 3.5),
        Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
            color: pal.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _SongMixTimelinePainter extends CustomPainter {
  _SongMixTimelinePainter({
    required this.palette,
    required this.bassColor,
    required this.vocalColor,
    required this.instColor,
    required this.smoothPosMs,
    required this.durationMs,
    required this.triggerMs,
    required this.blendMs,
    required this.isBeatAware,
    required this.outgoingBeatEndMs,
    required this.incomingBeatStartMs,
    required this.currentAnalysis,
    required this.nextAnalysis,
    required this.hasCurrentTrack,
    required this.hasNextTrack,
    required this.isBlending,
  });

  final JukeboxPalette palette;
  final Color bassColor;
  final Color vocalColor;
  final Color instColor;
  final double smoothPosMs;
  final int durationMs;
  final int triggerMs;
  final int blendMs;
  final bool isBeatAware;
  final int? outgoingBeatEndMs;
  final int? incomingBeatStartMs;
  final TrackAnalysis? currentAnalysis;
  final TrackAnalysis? nextAnalysis;
  final bool hasCurrentTrack;
  final bool hasNextTrack;
  final bool isBlending;

  @override
  void paint(Canvas canvas, Size size) {
    final playheadX = size.width * 0.20;
    const topHudPad = 21.0;
    const bottomPad = 6.0;
    final trackTop = topHudPad;
    final trackBottom = size.height - bottomPad;
    final trackHeight = math.max(18.0, trackBottom - trackTop);
    final midY = trackTop + trackHeight * 0.5;
    final maxHalfAmp = trackHeight * 0.46;

    // 20% history region background subtle tint
    canvas.drawRect(
      Rect.fromLTWH(0, 0, playheadX, size.height),
      Paint()..color = palette.surface.withValues(alpha: 0.36),
    );

    // Subtle horizontal center baseline
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = palette.border.withValues(alpha: 0.55)
        ..strokeWidth = 1,
    );

    if (!hasCurrentTrack || durationMs <= 0) {
      _drawPlayhead(canvas, size, playheadX);
      return;
    }

    final upcomingSpanMs = math.max(30000, durationMs).toDouble();
    final pxPerMs = (size.width * 0.80) / upcomingSpanMs;

    final mixStartX = playheadX + (triggerMs - smoothPosMs) * pxPerMs;
    final mixEndX = playheadX + (durationMs - smoothPosMs) * pxPerMs;

    // Shade the crossfade mix corridor
    if (mixEndX > 0 && mixStartX < size.width && blendMs > 0) {
      final left = mixStartX.clamp(0.0, size.width);
      final right = mixEndX.clamp(0.0, size.width);
      if (right > left) {
        canvas.drawRect(
          Rect.fromLTWH(left, trackTop, right - left, trackHeight),
          Paint()
            ..color = palette.accent.withValues(alpha: isBlending ? 0.16 : 0.10),
        );
        final borderPaint = Paint()
          ..color = palette.accent.withValues(alpha: 0.45)
          ..strokeWidth = 1;
        canvas.drawLine(
          Offset(left, trackTop),
          Offset(right, trackTop),
          borderPaint,
        );
        canvas.drawLine(
          Offset(left, trackBottom),
          Offset(right, trackBottom),
          borderPaint,
        );
      }
    }

    // Draw outgoing (current) track multi-band waveform
    _drawTrackWaveform(
      canvas: canvas,
      size: size,
      playheadX: playheadX,
      trackStartMs: 0.0,
      trackDurationMs: durationMs.toDouble(),
      pxPerMs: pxPerMs,
      analysis: currentAnalysis,
      baseCenterY: midY,
      maxHalfAmp: maxHalfAmp,
      isOutgoing: true,
      hasOverlap: hasNextTrack && blendMs > 0,
    );

    // Draw incoming (next) track multi-band waveform starting at triggerMs
    if (hasNextTrack) {
      final nextDur = (nextAnalysis?.durationMs ?? 0) > 0
          ? nextAnalysis!.durationMs.toDouble()
          : math.max(30000.0, durationMs * 0.75);
      _drawTrackWaveform(
        canvas: canvas,
        size: size,
        playheadX: playheadX,
        trackStartMs: triggerMs.toDouble(),
        trackDurationMs: nextDur,
        pxPerMs: pxPerMs,
        analysis: nextAnalysis,
        baseCenterY: midY,
        maxHalfAmp: maxHalfAmp,
        isOutgoing: false,
        hasOverlap: blendMs > 0,
      );
    }

    // Crossfade cos / sin envelope overlay curves through the mix zone
    if (blendMs > 0 && mixEndX > mixStartX) {
      _drawCrossfadeCurves(
        canvas: canvas,
        startX: mixStartX,
        endX: mixEndX,
        top: trackTop + 2,
        bottom: trackBottom - 2,
        clipWidth: size.width,
      );
    }

    // Optional beat-boundary markers when beat detection is enabled
    if (isBeatAware) {
      if (outgoingBeatEndMs != null) {
        final bx = playheadX + (outgoingBeatEndMs! - smoothPosMs) * pxPerMs;
        if (bx >= 0 && bx <= size.width) {
          _drawDashedVertical(
            canvas,
            bx,
            trackTop,
            trackBottom,
            bassColor.withValues(alpha: 0.85),
          );
        }
      }
      if (hasNextTrack && incomingBeatStartMs != null) {
        final bx = playheadX +
            (triggerMs + incomingBeatStartMs! - smoothPosMs) * pxPerMs;
        if (bx >= 0 && bx <= size.width) {
          _drawDashedVertical(
            canvas,
            bx,
            trackTop,
            trackBottom,
            instColor.withValues(alpha: 0.85),
          );
        }
      }
    }

    _drawPlayhead(canvas, size, playheadX);
  }

  void _drawTrackWaveform({
    required Canvas canvas,
    required Size size,
    required double playheadX,
    required double trackStartMs,
    required double trackDurationMs,
    required double pxPerMs,
    required TrackAnalysis? analysis,
    required double baseCenterY,
    required double maxHalfAmp,
    required bool isOutgoing,
    required bool hasOverlap,
  }) {
    final startX = playheadX + (trackStartMs - smoothPosMs) * pxPerMs;
    final endX =
        playheadX + (trackStartMs + trackDurationMs - smoothPosMs) * pxPerMs;
    if (endX <= 0 || startX >= size.width) return;

    final drawStart = startX.clamp(0.0, size.width).floor();
    final drawEnd = endX.clamp(0.0, size.width).ceil();
    final step = 2.0;

    final binCount = analysis?.binCount ?? 0;
    final analysisDur = (analysis?.durationMs ?? 0) > 0
        ? analysis!.durationMs.toDouble()
        : trackDurationMs;

    final instPaint = Paint()..strokeWidth = 1.6;
    final vocalPaint = Paint()..strokeWidth = 1.6;
    final bassPaint = Paint()..strokeWidth = 1.6;

    for (var x = drawStart.toDouble(); x < drawEnd; x += step) {
      final worldMs = smoothPosMs + (x - playheadX) / pxPerMs;
      final localMs = worldMs - trackStartMs;
      if (localMs < 0 || localMs > trackDurationMs) continue;

      double fadeMul = 1.0;
      double centerY = baseCenterY;
      double laneScale = 1.0;

      if (hasOverlap && blendMs > 0) {
        if (isOutgoing && localMs >= triggerMs) {
          final p = ((localMs - triggerMs) / blendMs).clamp(0.0, 1.0);
          fadeMul = BlendoverCurve.outgoingGain(p);
          // Shift outgoing subtly upward in the mix zone so both tracks read clearly.
          centerY = baseCenterY - (maxHalfAmp * 0.28) * p;
          laneScale = 0.85;
        } else if (!isOutgoing && localMs <= blendMs) {
          final p = (localMs / blendMs).clamp(0.0, 1.0);
          fadeMul = BlendoverCurve.incomingGain(p);
          // Shift incoming subtly downward while fading in, then center.
          centerY = baseCenterY + (maxHalfAmp * 0.28) * (1.0 - p);
          laneScale = 0.85;
        }
      }

      double bassNorm;
      double vocalNorm;
      double instNorm;

      if (analysis != null && binCount > 0) {
        final idx = ((localMs / math.max(1.0, analysisDur)) * (binCount - 1))
            .round()
            .clamp(0, binCount - 1);
        bassNorm = analysis.bassBins[idx] / 255.0;
        vocalNorm = analysis.vocalBins[idx] / 255.0;
        instNorm = analysis.instrumentBins[idx] / 255.0;
      } else {
        // Gentle placeholder envelope while track analysis completes.
        const pulse = 0.24;
        bassNorm = pulse * 0.85;
        vocalNorm = pulse * 0.60;
        instNorm = pulse * 0.35;
      }

      final isHistory = x < playheadX;
      final baseAlpha = (analysis != null ? 0.90 : 0.32) *
          (isHistory ? 0.42 : 1.0) *
          (0.25 + 0.75 * fadeMul);

      final maxH = maxHalfAmp * laneScale * fadeMul;
      // Stacked outward symmetric bands: bass core -> vocals mid -> instruments outer.
      final totalNorm =
          (bassNorm * 0.50 + vocalNorm * 0.35 + instNorm * 0.25).clamp(0.0, 1.0);
      final outerH = math.max(1.5, totalNorm * maxH);
      final midH = math.max(1.2, (bassNorm * 0.50 + vocalNorm * 0.35).clamp(0.0, 1.0) * maxH);
      final innerH = math.max(1.0, (bassNorm * 0.50).clamp(0.0, 1.0) * maxH);

      final colX = x + 0.8;
      // Instruments (outermost layer)
      instPaint.color = instColor.withValues(alpha: baseAlpha * 0.88);
      canvas.drawLine(
        Offset(colX, centerY - outerH),
        Offset(colX, centerY + outerH),
        instPaint,
      );
      // Vocals (middle layer)
      vocalPaint.color = vocalColor.withValues(alpha: baseAlpha * 0.92);
      canvas.drawLine(
        Offset(colX, centerY - midH),
        Offset(colX, centerY + midH),
        vocalPaint,
      );
      // Bass (inner punchy core)
      bassPaint.color = bassColor.withValues(alpha: baseAlpha);
      canvas.drawLine(
        Offset(colX, centerY - innerH),
        Offset(colX, centerY + innerH),
        bassPaint,
      );
    }
  }

  void _drawCrossfadeCurves({
    required Canvas canvas,
    required double startX,
    required double endX,
    required double top,
    required double bottom,
    required double clipWidth,
  }) {
    final span = math.max(1.0, endX - startX);
    final h = bottom - top;
    final outPath = Path();
    final inPath = Path();
    const steps = 20;
    var started = false;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = startX + t * span;
      if (x < -8 || x > clipWidth + 8) continue;
      final outY = bottom - BlendoverCurve.outgoingGain(t) * h;
      final inY = bottom - BlendoverCurve.incomingGain(t) * h;
      if (!started) {
        outPath.moveTo(x, outY);
        inPath.moveTo(x, inY);
        started = true;
      } else {
        outPath.lineTo(x, outY);
        inPath.lineTo(x, inY);
      }
    }
    if (!started) return;

    canvas.drawPath(
      outPath,
      Paint()
        ..color = palette.textPrimary.withValues(alpha: 0.62)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawPath(
      inPath,
      Paint()
        ..color = palette.accent.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  void _drawDashedVertical(
    Canvas canvas,
    double x,
    double top,
    double bottom,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    for (var y = top; y < bottom; y += 6) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x, math.min(bottom, y + 3)),
        paint,
      );
    }
  }

  void _drawPlayhead(Canvas canvas, Size size, double playheadX) {
    canvas.drawLine(
      Offset(playheadX, 0),
      Offset(playheadX, size.height),
      Paint()
        ..color = palette.textPrimary
        ..strokeWidth = 1.8,
    );
    final tri = Path()
      ..moveTo(playheadX - 4.5, 0)
      ..lineTo(playheadX + 4.5, 0)
      ..lineTo(playheadX, 6.5)
      ..close();
    canvas.drawPath(tri, Paint()..color = palette.textPrimary);
  }

  @override
  bool shouldRepaint(covariant _SongMixTimelinePainter oldDelegate) => true;
}
