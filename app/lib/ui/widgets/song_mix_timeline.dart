import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/blendover_curve.dart';
import '../../core/models/track.dart';
import '../../core/models/track_analysis.dart';
import '../core/jukebox_themes.dart';

/// Pre-computed static multi-band waveform silhouette in track-local coordinates
/// (`x` in seconds, `y` in normalized `[-1.0, +1.0]`). Translated rigidly across
/// the canvas at 60fps so waveforms never shimmer or resample during scrolling
/// or zooming.
class _TrackWaveformGeometry {
  const _TrackWaveformGeometry({
    required this.trackId,
    required this.analysis,
    required this.durationMs,
    required this.triggerMs,
    required this.blendMs,
    required this.hasOverlap,
    required this.isOutgoing,
    required this.instPath,
    required this.vocalPath,
    required this.bassPath,
  });

  final String trackId;
  final TrackAnalysis? analysis;
  final int durationMs;
  final int triggerMs;
  final int blendMs;
  final bool hasOverlap;
  final bool isOutgoing;
  final Path instPath;
  final Path vocalPath;
  final Path bassPath;

  static _TrackWaveformGeometry build({
    required String trackId,
    required TrackAnalysis? analysis,
    required int durationMs,
    required int triggerMs,
    required int blendMs,
    required bool hasOverlap,
    required bool isOutgoing,
    required List<double> adaptiveInCurve,
  }) {
    final safeDurMs = math.max(1000, durationMs);
    final durSec = safeDurMs / 1000.0;

    final int binCount;
    final bool hasRealData = analysis != null && analysis.binCount > 0;
    if (hasRealData) {
      binCount = math.min(analysis.binCount, 2400);
    } else {
      binCount = 48;
    }

    final xs = List<double>.filled(binCount, 0.0);
    final centers = List<double>.filled(binCount, 0.0);
    final instH = List<double>.filled(binCount, 0.0);
    final vocalH = List<double>.filled(binCount, 0.0);
    final bassH = List<double>.filled(binCount, 0.0);

    final srcCount = analysis?.binCount ?? 0;
    final hasMulti = analysis?.isMultiBand ?? false;

    for (var i = 0; i < binCount; i++) {
      final frac = binCount > 1 ? i / (binCount - 1) : 0.0;
      final localMs = frac * safeDurMs;
      xs[i] = frac * durSec;

      double fadeMul = 1.0;
      double centerY = 0.0;
      double laneScale = 1.0;

      if (hasOverlap && blendMs > 0) {
        if (isOutgoing && localMs >= triggerMs) {
          final p = ((localMs - triggerMs) / blendMs).clamp(0.0, 1.0);
          fadeMul = BlendoverCurve.outgoingGain(p);
          centerY = -0.25 * p;
          laneScale = 0.84;
        } else if (!isOutgoing && localMs <= blendMs) {
          final p = (localMs / blendMs).clamp(0.0, 1.0);
          fadeMul = _sampleCurve(adaptiveInCurve, p);
          centerY = 0.25 * (1.0 - p);
          laneScale = 0.84;
        }
      }

      double bassNorm;
      double vocalNorm;
      double instNorm;

      if (hasRealData) {
        final srcIdx = (frac * (srcCount - 1)).round().clamp(0, srcCount - 1);
        bassNorm = analysis.bassBins[srcIdx] / 255.0;
        vocalNorm = hasMulti ? analysis.vocalBins[srcIdx] / 255.0 : bassNorm;
        instNorm = hasMulti ? analysis.instrumentBins[srcIdx] / 255.0 : bassNorm;
      } else {
        // Static low-amplitude placeholder ribbon while background analysis runs.
        bassNorm = 0.22;
        vocalNorm = 0.16;
        instNorm = 0.10;
      }

      final scale = laneScale * fadeMul;
      final b = bassNorm * 0.50;
      final v = vocalNorm * 0.35;
      final h = instNorm * 0.25;

      centers[i] = centerY;
      instH[i] = math.max(0.018, (b + v + h).clamp(0.0, 1.0) * scale);
      vocalH[i] = math.max(0.014, (b + v).clamp(0.0, 1.0) * scale);
      bassH[i] = math.max(0.010, b.clamp(0.0, 1.0) * scale);
    }

    return _TrackWaveformGeometry(
      trackId: trackId,
      analysis: analysis,
      durationMs: safeDurMs,
      triggerMs: triggerMs,
      blendMs: blendMs,
      hasOverlap: hasOverlap,
      isOutgoing: isOutgoing,
      instPath: _buildSymmetricPath(xs, centers, instH),
      vocalPath: _buildSymmetricPath(xs, centers, vocalH),
      bassPath: _buildSymmetricPath(xs, centers, bassH),
    );
  }

  static Path _buildSymmetricPath(
    List<double> xs,
    List<double> centers,
    List<double> halfHeights,
  ) {
    final path = Path();
    final n = xs.length;
    if (n == 0) return path;
    path.moveTo(xs[0], centers[0] - halfHeights[0]);
    for (var i = 1; i < n; i++) {
      path.lineTo(xs[i], centers[i] - halfHeights[i]);
    }
    for (var i = n - 1; i >= 0; i--) {
      path.lineTo(xs[i], centers[i] + halfHeights[i]);
    }
    path.close();
    return path;
  }

  static double _sampleCurve(List<double> curve, double t) {
    if (curve.isEmpty) return BlendoverCurve.incomingGain(t);
    if (curve.length == 1) return curve.first;
    final pos = t.clamp(0.0, 1.0) * (curve.length - 1);
    final lo = pos.floor();
    final hi = pos.ceil();
    if (lo == hi) return curve[lo];
    final frac = pos - lo;
    return curve[lo] + (curve[hi] - curve[lo]) * frac;
  }
}

/// Static pre-computed multi-band waveform timeline (Bass / Vocals / Instruments)
/// that glides rigidly past a fixed Now Playing bar (20% history / 80% upcoming).
/// Supports mousewheel zoom, trackpad/touch pinch-to-zoom, click/drag seeking,
/// and starts with a 5-minute visible window.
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

  static const double defaultWindowMs = 5 * 60 * 1000.0; // 5 minutes
  static const double minWindowMs = 20 * 1000.0; // 20 seconds
  static const double maxWindowMs = 20 * 60 * 1000.0; // 20 minutes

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

  double _visibleWindowMs = SongMixTimeline.defaultWindowMs;
  double _scaleBaseWindowMs = SongMixTimeline.defaultWindowMs;
  bool _isPinching = false;
  bool _isDragging = false;
  double? _dragPosMs;

  _TrackWaveformGeometry? _currentGeom;
  _TrackWaveformGeometry? _nextGeom;
  List<double> _adaptiveInCurve = const [0.0, 1.0];
  int _cachedEffectiveDurMs = 0;
  int _cachedTriggerMs = 0;
  int _cachedBlendMs = 0;

  @override
  void initState() {
    super.initState();
    _lastAnchorPosMs = widget.positionListenable.value;
    _smoothPosMs = _lastAnchorPosMs.toDouble();
    _lastAnchorTime = DateTime.now();
    widget.positionListenable.addListener(_onPositionAnchor);
    _rebuildGeometriesIfNeeded(force: true);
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
      final extrapolated = _lastAnchorPosMs + elapsed.clamp(0, 120);
      final maxDur =
          _cachedEffectiveDurMs > 0 ? _cachedEffectiveDurMs : extrapolated;
      _smoothPosMs = extrapolated.clamp(0, maxDur).toDouble();
    } else {
      _smoothPosMs = _lastAnchorPosMs.toDouble();
    }
    setState(() {});
  }

  (int, int, int) _computeTiming() {
    final effectiveDur = widget.durationMs > 0
        ? widget.durationMs
        : (widget.currentAnalysis?.durationMs ?? 0);
    final plan = widget.blendoverPlan;
    final blendMs = plan?.blendDurationMs ?? 6000;
    final triggerMs = plan?.triggerPositionMs ??
        math.max(
          0,
          effectiveDur - math.min(blendMs, (effectiveDur * 0.45).round()),
        );
    return (effectiveDur, triggerMs, blendMs);
  }

  void _rebuildGeometriesIfNeeded({bool force = false}) {
    final (effectiveDur, triggerMs, blendMs) = _computeTiming();
    final hasNext = widget.nextTrack != null;
    final hasOverlap = hasNext && blendMs > 0;
    final timingChanged = effectiveDur != _cachedEffectiveDurMs ||
        triggerMs != _cachedTriggerMs ||
        blendMs != _cachedBlendMs;

    _cachedEffectiveDurMs = effectiveDur;
    _cachedTriggerMs = triggerMs;
    _cachedBlendMs = blendMs;

    final currentTrack = widget.currentTrack;
    final curAnalysis = widget.currentAnalysis;
    final needAdaptiveCurve = force ||
        timingChanged ||
        !identical(_currentGeom?.analysis, curAnalysis);

    if (needAdaptiveCurve) {
      _adaptiveInCurve = BlendoverCurve.buildAdaptiveIncomingCurve(
        steps: 32,
        triggerMs: triggerMs,
        blendDurationMs: math.max(1, blendMs),
        outgoingAnalysis: curAnalysis,
      );
    }

    if (currentTrack == null || effectiveDur <= 0) {
      _currentGeom = null;
    } else if (force ||
        _currentGeom == null ||
        _currentGeom!.trackId != currentTrack.id ||
        !identical(_currentGeom!.analysis, curAnalysis) ||
        _currentGeom!.durationMs != effectiveDur ||
        _currentGeom!.triggerMs != triggerMs ||
        _currentGeom!.blendMs != blendMs ||
        _currentGeom!.hasOverlap != hasOverlap) {
      _currentGeom = _TrackWaveformGeometry.build(
        trackId: currentTrack.id,
        analysis: curAnalysis,
        durationMs: effectiveDur,
        triggerMs: triggerMs,
        blendMs: blendMs,
        hasOverlap: hasOverlap,
        isOutgoing: true,
        adaptiveInCurve: _adaptiveInCurve,
      );
    }

    final nextTrack = widget.nextTrack;
    final nextAnalysis = widget.nextAnalysis;
    if (nextTrack == null) {
      _nextGeom = null;
    } else {
      final nextDur = (nextAnalysis?.durationMs ?? 0) > 0
          ? nextAnalysis!.durationMs
          : math.max(30000, (effectiveDur * 0.75).round());
      if (force ||
          needAdaptiveCurve ||
          _nextGeom == null ||
          _nextGeom!.trackId != nextTrack.id ||
          !identical(_nextGeom!.analysis, nextAnalysis) ||
          _nextGeom!.durationMs != nextDur ||
          _nextGeom!.triggerMs != triggerMs ||
          _nextGeom!.blendMs != blendMs ||
          _nextGeom!.hasOverlap != (blendMs > 0)) {
        _nextGeom = _TrackWaveformGeometry.build(
          trackId: nextTrack.id,
          analysis: nextAnalysis,
          durationMs: nextDur,
          triggerMs: triggerMs,
          blendMs: blendMs,
          hasOverlap: blendMs > 0,
          isOutgoing: false,
          adaptiveInCurve: _adaptiveInCurve,
        );
      }
    }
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
    _rebuildGeometriesIfNeeded();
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

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
        final scroll = ev as PointerScrollEvent;
        final factor = math.pow(1.0015, scroll.scrollDelta.dy).toDouble();
        setState(() {
          _visibleWindowMs = (_visibleWindowMs * factor).clamp(
            SongMixTimeline.minWindowMs,
            SongMixTimeline.maxWindowMs,
          );
        });
      });
    } else if (event is PointerScaleEvent) {
      if (event.scale <= 0) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
        final scaleEv = ev as PointerScaleEvent;
        setState(() {
          _visibleWindowMs = (_visibleWindowMs / scaleEv.scale).clamp(
            SongMixTimeline.minWindowMs,
            SongMixTimeline.maxWindowMs,
          );
        });
      });
    }
  }

  void _resetZoom() {
    setState(() {
      _visibleWindowMs = SongMixTimeline.defaultWindowMs;
    });
  }

  void _seekFromLocalX(double localX, double width) {
    if (widget.onSeek == null || _cachedEffectiveDurMs <= 0 || width <= 0) {
      return;
    }
    final playheadX = width * 0.20;
    final pxPerMs = width / _visibleWindowMs;
    final targetMs = (_smoothPosMs + (localX - playheadX) / pxPerMs)
        .round()
        .clamp(0, _cachedEffectiveDurMs);
    _dragPosMs = targetMs.toDouble();
    _smoothPosMs = targetMs.toDouble();
    _lastAnchorPosMs = targetMs;
    _lastAnchorTime = DateTime.now();
    widget.onSeek!(targetMs);
    setState(() {});
  }

  static String _formatWindowLabel(double windowMs) {
    final seconds = windowMs / 1000.0;
    if (seconds < 90) {
      return '${seconds.round()}s';
    }
    return '${(seconds / 60.0).toStringAsFixed(1)}m';
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final canSeek = widget.onSeek != null &&
        widget.currentTrack != null &&
        _cachedEffectiveDurMs > 0;

    final bassColor =
        pal.isDark ? const Color(0xFFE85D2A) : const Color(0xFFD1481B);
    final vocalColor =
        pal.isDark ? const Color(0xFF2D9CDB) : const Color(0xFF1A7BB5);
    final instColor =
        pal.isDark ? const Color(0xFF34C78B) : const Color(0xFF1E9B67);

    final plan = widget.blendoverPlan;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final canvasLayer = CustomPaint(
          painter: _SongMixTimelinePainter(
            palette: pal,
            bassColor: bassColor,
            vocalColor: vocalColor,
            instColor: instColor,
            smoothPosMs: _smoothPosMs,
            visibleWindowMs: _visibleWindowMs,
            durationMs: _cachedEffectiveDurMs,
            triggerMs: _cachedTriggerMs,
            blendMs: _cachedBlendMs,
            isBeatAware: plan?.isBeatAware ?? false,
            outgoingBeatEndMs: plan?.outgoingBeatEndMs,
            incomingBeatStartMs: plan?.incomingBeatStartMs,
            currentGeom: _currentGeom,
            nextGeom: _nextGeom,
            adaptiveInCurve: _adaptiveInCurve,
            hasCurrentTrack: widget.currentTrack != null,
            hasNextTrack: widget.nextTrack != null,
            isBlending: widget.isBlending,
          ),
        );

        final interactiveLayer = MouseRegion(
          cursor: canSeek ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: canSeek
                ? (d) => _seekFromLocalX(d.localPosition.dx, width)
                : null,
            onScaleStart: (details) {
              _scaleBaseWindowMs = _visibleWindowMs;
              _isPinching = details.pointerCount >= 2;
              _isDragging = false;
            },
            onScaleUpdate: (details) {
              if (details.pointerCount >= 2 ||
                  (details.scale - 1.0).abs() > 0.01) {
                _isPinching = true;
                _isDragging = false;
                setState(() {
                  _visibleWindowMs = (_scaleBaseWindowMs / details.scale).clamp(
                    SongMixTimeline.minWindowMs,
                    SongMixTimeline.maxWindowMs,
                  );
                });
              } else if (!_isPinching && canSeek) {
                _isDragging = true;
                _seekFromLocalX(details.localFocalPoint.dx, width);
              }
            },
            onScaleEnd: (_) {
              _isPinching = false;
              _isDragging = false;
              _dragPosMs = null;
            },
            child: canvasLayer,
          ),
        );

        return Listener(
          onPointerSignal: _handlePointerSignal,
          child: Container(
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
                interactiveLayer,
                // Compact HUD legend & status badges (zoom pill is independently clickable)
                Positioned(
                  top: 5,
                  left: 8,
                  right: 8,
                  child: Row(
                    children: [
                      IgnorePointer(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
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
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message:
                            'Scroll or pinch to zoom — click to reset to 5m',
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _resetZoom,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: pal.surface.withValues(alpha: 0.88),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: pal.border),
                              ),
                              child: Text(
                                _formatWindowLabel(_visibleWindowMs),
                                style: TextStyle(
                                  fontSize: 9,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                  color: pal.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (widget.nextTrack != null)
                        IgnorePointer(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: width * 0.32),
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
                        ),
                    ],
                  ),
                ),
                if (widget.currentTrack == null)
                  IgnorePointer(
                    child: Center(
                      child: Text(
                        'Full-song mix timeline ready — load a track to inspect bass, vocals & instruments',
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: pal.textMuted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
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
    required this.visibleWindowMs,
    required this.durationMs,
    required this.triggerMs,
    required this.blendMs,
    required this.isBeatAware,
    required this.outgoingBeatEndMs,
    required this.incomingBeatStartMs,
    required this.currentGeom,
    required this.nextGeom,
    required this.adaptiveInCurve,
    required this.hasCurrentTrack,
    required this.hasNextTrack,
    required this.isBlending,
  });

  final JukeboxPalette palette;
  final Color bassColor;
  final Color vocalColor;
  final Color instColor;
  final double smoothPosMs;
  final double visibleWindowMs;
  final int durationMs;
  final int triggerMs;
  final int blendMs;
  final bool isBeatAware;
  final int? outgoingBeatEndMs;
  final int? incomingBeatStartMs;
  final _TrackWaveformGeometry? currentGeom;
  final _TrackWaveformGeometry? nextGeom;
  final List<double> adaptiveInCurve;
  final bool hasCurrentTrack;
  final bool hasNextTrack;
  final bool isBlending;

  @override
  void paint(Canvas canvas, Size size) {
    final playheadX = size.width * 0.20;
    const topHudPad = 21.0;
    const bottomRulerPad = 14.0;
    final trackTop = topHudPad;
    final trackBottom = size.height - bottomRulerPad;
    final trackHeight = math.max(18.0, trackBottom - trackTop);
    final midY = trackTop + trackHeight * 0.5;
    final maxHalfAmp = trackHeight * 0.46;

    // Subtle 20% history tint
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

    final pxPerMs = size.width / visibleWindowMs;
    final pxPerSec = pxPerMs * 1000.0;

    final mixStartX = playheadX + (triggerMs - smoothPosMs) * pxPerMs;
    final mixEndX = playheadX + (durationMs - smoothPosMs) * pxPerMs;

    // Mix corridor shading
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

    // Two clipped passes for rigid GPU-translated static waveforms:
    // Pass 1: 20% history (dimmed)
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, trackTop, playheadX, trackHeight));
    _drawStaticWaveforms(canvas, playheadX, midY, pxPerMs, pxPerSec, maxHalfAmp, 0.42);
    canvas.restore();

    // Pass 2: 80% upcoming (crisp)
    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(playheadX, trackTop, size.width - playheadX, trackHeight),
    );
    _drawStaticWaveforms(canvas, playheadX, midY, pxPerMs, pxPerSec, maxHalfAmp, 0.92);
    canvas.restore();

    // Outgoing cos & adaptive incoming crossfade envelope curves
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

    // Beat-boundary markers when beat detection is enabled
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

    // Subtle zoom-adaptive time ruler ticks moving rigidly with the track
    _drawTimeRuler(canvas, size, playheadX, trackBottom, pxPerMs);

    _drawPlayhead(canvas, size, playheadX);
  }

  void _drawStaticWaveforms(
    Canvas canvas,
    double playheadX,
    double midY,
    double pxPerMs,
    double pxPerSec,
    double maxHalfAmp,
    double alphaMul,
  ) {
    if (currentGeom != null) {
      final originX = playheadX - smoothPosMs * pxPerMs;
      _paintGeometry(
        canvas,
        currentGeom!,
        originX,
        midY,
        pxPerSec,
        maxHalfAmp,
        currentGeom!.analysis != null ? alphaMul : alphaMul * 0.36,
      );
    }
    if (nextGeom != null && hasNextTrack) {
      final originX = playheadX + (triggerMs - smoothPosMs) * pxPerMs;
      _paintGeometry(
        canvas,
        nextGeom!,
        originX,
        midY,
        pxPerSec,
        maxHalfAmp,
        nextGeom!.analysis != null ? alphaMul : alphaMul * 0.36,
      );
    }
  }

  void _paintGeometry(
    Canvas canvas,
    _TrackWaveformGeometry geom,
    double originX,
    double midY,
    double pxPerSec,
    double maxHalfAmp,
    double alpha,
  ) {
    canvas.save();
    canvas.translate(originX, midY);
    canvas.scale(pxPerSec, maxHalfAmp);
    canvas.drawPath(
      geom.instPath,
      Paint()..color = instColor.withValues(alpha: alpha * 0.88),
    );
    canvas.drawPath(
      geom.vocalPath,
      Paint()..color = vocalColor.withValues(alpha: alpha * 0.92),
    );
    canvas.drawPath(
      geom.bassPath,
      Paint()..color = bassColor.withValues(alpha: alpha),
    );
    canvas.restore();
  }

  void _drawTimeRuler(
    Canvas canvas,
    Size size,
    double playheadX,
    double topY,
    double pxPerMs,
  ) {
    final stepSec = visibleWindowMs <= 45000
        ? 5
        : visibleWindowMs <= 150000
            ? 15
            : visibleWindowMs <= 420000
                ? 30
                : 60;
    final stepMs = stepSec * 1000;
    final leftMs = smoothPosMs - playheadX / pxPerMs;
    final rightMs = smoothPosMs + (size.width - playheadX) / pxPerMs;
    final firstTickMs = math.max(0, (leftMs / stepMs).ceil() * stepMs);

    final tickPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.9)
      ..strokeWidth = 1;

    for (var tMs = firstTickMs; tMs <= rightMs; tMs += stepMs) {
      final x = playheadX + (tMs - smoothPosMs) * pxPerMs;
      if (x < -12 || x > size.width + 12) continue;
      canvas.drawLine(Offset(x, topY), Offset(x, topY + 3.5), tickPaint);

      final sec = tMs ~/ 1000;
      final label =
          '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 8.5,
            fontFamily: 'monospace',
            color: palette.textMuted.withValues(alpha: 0.85),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, topY + 1));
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
    final steps = math.max(1, adaptiveInCurve.length - 1);
    var started = false;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = startX + t * span;
      if (x < -8 || x > clipWidth + 8) continue;
      final outY = bottom - BlendoverCurve.outgoingGain(t) * h;
      final inY = bottom - adaptiveInCurve[i] * h;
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
        ..color = palette.accent.withValues(alpha: 0.94)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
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
  bool shouldRepaint(covariant _SongMixTimelinePainter old) {
    return old.smoothPosMs != smoothPosMs ||
        old.visibleWindowMs != visibleWindowMs ||
        old.currentGeom != currentGeom ||
        old.nextGeom != nextGeom ||
        old.adaptiveInCurve != adaptiveInCurve ||
        old.triggerMs != triggerMs ||
        old.blendMs != blendMs ||
        old.isBlending != isBlending ||
        old.isBeatAware != isBeatAware ||
        old.hasCurrentTrack != hasCurrentTrack ||
        old.hasNextTrack != hasNextTrack ||
        old.palette != palette;
  }
}
