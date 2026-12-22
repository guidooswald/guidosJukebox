import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/blendover_curve.dart';
import '../../audio/silence_detector.dart';
import '../../core/models/playback_state.dart';
import '../../core/models/track.dart';
import '../../core/models/track_analysis.dart';
import '../core/jukebox_themes.dart';

/// Pre-rendered static multi-band waveform bitmap (`ui.Image`) pooled at a
/// zoom-appropriate granularity tier to eliminate subpixel shimmer/flicker.
class _TrackWaveformGeometry {
  const _TrackWaveformGeometry({
    required this.trackId,
    required this.analysis,
    required this.durationMs,
    required this.triggerMs,
    required this.blendMs,
    required this.introBlendMs,
    required this.hasOverlap,
    required this.isOutgoing,
    required this.isDark,
    required this.colorScheme,
    required this.zoomTier,
    required this.textureWidth,
    required this.image,
  });

  static const int textureHeight = 128;

  final String trackId;
  final TrackAnalysis? analysis;
  final int durationMs;
  final int triggerMs;
  final int blendMs;
  final int introBlendMs;
  final bool hasOverlap;
  final bool isOutgoing;
  final bool isDark;
  final WaveformColorScheme colorScheme;
  final int zoomTier;
  final int textureWidth;
  final ui.Image image;

  void dispose() => image.dispose();

  static (int tier, int bucketMs) zoomTierFor(double visibleWindowMs) {
    if (visibleWindowMs <= 45000) return (0, 150);
    if (visibleWindowMs <= 120000) return (1, 400);
    if (visibleWindowMs <= 360000) return (2, 900); // default 5.0m lives here
    if (visibleWindowMs <= 720000) return (3, 1800);
    return (4, 3600);
  }

  static _TrackWaveformGeometry build({
    required String trackId,
    required TrackAnalysis? analysis,
    required int durationMs,
    required int triggerMs,
    required int blendMs,
    required int introBlendMs,
    required List<double> introAdaptiveCurve,
    required bool hasOverlap,
    required bool isOutgoing,
    required bool isDark,
    required WaveformColorScheme colorScheme,
    required int zoomTier,
    required int bucketMs,
    required Color bassColor,
    required Color vocalColor,
    required Color instColor,
    required List<double> adaptiveInCurve,
  }) {
    final safeDurMs = math.max(1000, durationMs);
    final hasRealData = analysis != null && analysis.binCount > 0;
    final srcCount = analysis?.binCount ?? 0;
    final hasMulti = analysis?.isMultiBand ?? false;

    final bucketCount = hasRealData
        ? (safeDurMs / bucketMs).ceil().clamp(24, 1600)
        : 48;
    final texW = (bucketCount * 2).clamp(160, 1800);
    final texH = textureHeight;

    final rawBass = List<double>.filled(bucketCount, 0.22);
    final rawVocal = List<double>.filled(bucketCount, 0.16);
    final rawInst = List<double>.filled(bucketCount, 0.10);

    if (hasRealData) {
      for (var i = 0; i < bucketCount; i++) {
        final startSrc =
            ((i / bucketCount) * srcCount).floor().clamp(0, srcCount - 1);
        final endSrc = (((i + 1) / bucketCount) * srcCount)
            .ceil()
            .clamp(startSrc + 1, srcCount);
        rawBass[i] = _poolPeakRms(analysis.bassBins, startSrc, endSrc);
        rawVocal[i] = hasMulti
            ? _poolPeakRms(analysis.vocalBins, startSrc, endSrc)
            : rawBass[i];
        rawInst[i] = hasMulti
            ? _poolPeakRms(analysis.instrumentBins, startSrc, endSrc)
            : rawBass[i];
      }
      _smooth3Tap(rawBass);
      _smooth3Tap(rawVocal);
      _smooth3Tap(rawInst);
    }

    final xs = List<double>.filled(bucketCount, 0.0);
    final centers = List<double>.filled(bucketCount, 0.0);
    final instH = List<double>.filled(bucketCount, 0.0);
    final vocalH = List<double>.filled(bucketCount, 0.0);
    final bassH = List<double>.filled(bucketCount, 0.0);

    final texWf = texW.toDouble();
    final texHf = texH.toDouble();
    final midY = texHf * 0.5;
    final maxHalf = texHf * 0.48;

    for (var i = 0; i < bucketCount; i++) {
      final frac = bucketCount > 1 ? i / (bucketCount - 1) : 0.0;
      final localMs = frac * safeDurMs;
      xs[i] = frac * texWf;

      double fadeMul = 1.0;
      double centerNorm = 0.0;
      double laneScale = 1.0;

      // Persistent intro crossfade shape (on newly active currentTrack after switch)
      if (isOutgoing && introBlendMs > 0 && localMs <= introBlendMs) {
        final p = (localMs / introBlendMs).clamp(0.0, 1.0);
        fadeMul *= _sampleCurve(introAdaptiveCurve, p);
        centerNorm += 0.25 * (1.0 - p);
        laneScale = 0.84;
      }

      // Upcoming outro crossfade shape
      if (hasOverlap && blendMs > 0) {
        if (isOutgoing && localMs >= triggerMs) {
          final p = ((localMs - triggerMs) / blendMs).clamp(0.0, 1.0);
          fadeMul *= BlendoverCurve.outgoingGain(p);
          centerNorm += -0.25 * p;
          laneScale = 0.84;
        } else if (!isOutgoing && localMs <= blendMs) {
          final p = (localMs / blendMs).clamp(0.0, 1.0);
          fadeMul *= _sampleCurve(adaptiveInCurve, p);
          centerNorm = 0.25 * (1.0 - p);
          laneScale = 0.84;
        }
      }

      final scale = laneScale * fadeMul;
      final b = rawBass[i].clamp(0.0, 1.0);
      final v = rawVocal[i].clamp(0.0, 1.0);
      final inst = rawInst[i].clamp(0.0, 1.0);

      centers[i] = midY + centerNorm * maxHalf;
      instH[i] =
          math.max(1.2, (b * 0.45 + inst * 0.55).clamp(0.0, 1.0) * scale * maxHalf);
      bassH[i] = math.max(0.8, (b * 0.48).clamp(0.0, 1.0) * scale * maxHalf);
      vocalH[i] = v > 0.06
          ? math.min(maxHalf, (b * 0.48 + v * 0.50).clamp(0.0, 1.0) * scale * maxHalf)
          : 0.0;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, texWf, texHf));

    // 1. Instruments (all non-bass, non-vocal music) as the outer envelope.
    canvas.drawPath(
      _buildSymmetricPath(xs, centers, instH),
      Paint()
        ..color = instColor.withValues(alpha: 0.86)
        ..isAntiAlias = true,
    );
    // 2. Vocals ONLY during detected singing segments (skips non-singing sections).
    _drawVocalSegments(
      canvas: canvas,
      xs: xs,
      centers: centers,
      innerHalf: bassH,
      outerHalf: vocalH,
      color: vocalColor.withValues(alpha: 0.94),
    );
    // 3. Bass as the crisp inner low-end core (< 180 Hz).
    canvas.drawPath(
      _buildSymmetricPath(xs, centers, bassH),
      Paint()
        ..color = bassColor
        ..isAntiAlias = true,
    );

    final picture = recorder.endRecording();
    final image = picture.toImageSync(texW, texH);
    picture.dispose();

    return _TrackWaveformGeometry(
      trackId: trackId,
      analysis: analysis,
      durationMs: safeDurMs,
      triggerMs: triggerMs,
      blendMs: blendMs,
      introBlendMs: introBlendMs,
      hasOverlap: hasOverlap,
      isOutgoing: isOutgoing,
      isDark: isDark,
      colorScheme: colorScheme,
      zoomTier: zoomTier,
      textureWidth: texW,
      image: image,
    );
  }

  static double _poolPeakRms(Uint8List bins, int start, int end) {
    var sum = 0.0;
    var peak = 0.0;
    final count = math.max(1, end - start);
    for (var i = start; i < end; i++) {
      final v = bins[i] / 255.0;
      sum += v;
      if (v > peak) peak = v;
    }
    return 0.65 * peak + 0.35 * (sum / count);
  }

  static void _smooth3Tap(List<double> values) {
    if (values.length < 3) return;
    final copy = List<double>.from(values);
    for (var i = 1; i < values.length - 1; i++) {
      values[i] = 0.25 * copy[i - 1] + 0.50 * copy[i] + 0.25 * copy[i + 1];
    }
  }

  static void _drawVocalSegments({
    required Canvas canvas,
    required List<double> xs,
    required List<double> centers,
    required List<double> innerHalf,
    required List<double> outerHalf,
    required Color color,
  }) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    final n = xs.length;
    var i = 0;
    while (i < n) {
      while (i < n && outerHalf[i] <= innerHalf[i] + 0.5) {
        i++;
      }
      if (i >= n) break;
      final start = i;
      while (i < n && outerHalf[i] > innerHalf[i] + 0.5) {
        i++;
      }
      final end = i - 1;
      if (end < start) continue;

      // Upper vocal ribbon
      final upper = Path()..moveTo(xs[start], centers[start] - outerHalf[start]);
      for (var k = start + 1; k <= end; k++) {
        upper.lineTo(xs[k], centers[k] - outerHalf[k]);
      }
      for (var k = end; k >= start; k--) {
        upper.lineTo(xs[k], centers[k] - innerHalf[k]);
      }
      upper.close();
      canvas.drawPath(upper, paint);

      // Lower vocal ribbon
      final lower = Path()..moveTo(xs[start], centers[start] + innerHalf[start]);
      for (var k = start + 1; k <= end; k++) {
        lower.lineTo(xs[k], centers[k] + innerHalf[k]);
      }
      for (var k = end; k >= start; k--) {
        lower.lineTo(xs[k], centers[k] + outerHalf[k]);
      }
      lower.close();
      canvas.drawPath(lower, paint);
    }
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

/// Static pre-rendered multi-band waveform timeline (Bass / Vocals / Instruments)
/// with zoom-adaptive granularity tiers so scrolling never flickers or shimmers.
class SongMixTimeline extends StatefulWidget {
  const SongMixTimeline({
    super.key,
    required this.positionListenable,
    required this.blendProgressListenable,
    required this.currentTrack,
    this.previousTrack,
    required this.nextTrack,
    this.followingTrack,
    required this.currentAnalysis,
    this.previousAnalysis,
    required this.nextAnalysis,
    this.followingAnalysis,
    this.followingBlendoverPlan,
    this.currentSilenceSpans = const [],
    this.previousEndedAtPosMs = 0,
    this.previousEndOffsetInCurrentMs = 0,
    this.previousBlendDurationMs = 0,
    this.introAdaptiveCurve,
    this.colorScheme = WaveformColorScheme.studioBand,
    this.onTapColorScheme,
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
  final Track? previousTrack;
  final Track? nextTrack;
  final Track? followingTrack;
  final TrackAnalysis? currentAnalysis;
  final TrackAnalysis? previousAnalysis;
  final TrackAnalysis? nextAnalysis;
  final TrackAnalysis? followingAnalysis;
  final BlendoverPlan? followingBlendoverPlan;
  final List<SilenceSpan> currentSilenceSpans;
  final int previousEndedAtPosMs;
  final int previousEndOffsetInCurrentMs;
  final int previousBlendDurationMs;
  final List<double>? introAdaptiveCurve;
  final WaveformColorScheme colorScheme;
  final VoidCallback? onTapColorScheme;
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
  DateTime _lastFrameTime = DateTime.now();
  double _smoothPosMs = 0.0;

  double _visibleWindowMs = SongMixTimeline.defaultWindowMs;
  double _scaleBaseWindowMs = SongMixTimeline.defaultWindowMs;
  bool _isPinching = false;
  bool _isDragging = false;
  double? _dragPosMs;

  _TrackWaveformGeometry? _previousGeom;
  _TrackWaveformGeometry? _currentGeom;
  _TrackWaveformGeometry? _nextGeom;
  _TrackWaveformGeometry? _followingGeom;
  List<double> _adaptiveInCurve = const [0.0, 1.0];
  List<double> _followingAdaptiveInCurve = const [0.0, 1.0];
  int _cachedEffectiveDurMs = 0;
  int _cachedTriggerMs = 0;
  int _cachedBlendMs = 0;
  int _cachedFollowingTriggerInNextMs = 0;
  int _cachedFollowingBlendMs = 0;
  int _cachedZoomTier = -1;
  bool? _lastIsDark;
  WaveformColorScheme? _lastColorScheme;
  bool _showSchemePill = false;
  Timer? _schemePillTimer;

  @override
  void initState() {
    super.initState();
    _lastAnchorPosMs = widget.positionListenable.value;
    _smoothPosMs = _lastAnchorPosMs.toDouble();
    _lastFrameTime = DateTime.now();
    widget.positionListenable.addListener(_onPositionAnchor);
    _ticker = createTicker(_onTick);
    if (widget.isPlaying) {
      _ticker.start();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = context.palette.isDark;
    if (_lastIsDark != isDark) {
      _lastIsDark = isDark;
      _rebuildGeometriesIfNeeded(force: true, isDark: isDark);
    }
  }

  void _onPositionAnchor() {
    _lastAnchorPosMs = widget.positionListenable.value;
    if (!widget.isPlaying && !_isDragging) {
      _smoothPosMs = _lastAnchorPosMs.toDouble();
      if (mounted) setState(() {});
    }
  }

  void _onTick(Duration _) {
    if (!mounted) return;
    final now = DateTime.now();
    final dtMs = now.difference(_lastFrameTime).inMilliseconds.clamp(0, 80);
    _lastFrameTime = now;

    if (_isDragging && _dragPosMs != null) {
      _smoothPosMs = _dragPosMs!;
    } else if (widget.isPlaying) {
      var nextPos = _smoothPosMs + dtMs;
      final drift = _lastAnchorPosMs - nextPos;
      if (drift.abs() > 260) {
        nextPos = _lastAnchorPosMs.toDouble();
      } else if (drift > 0) {
        nextPos += drift * 0.14;
      } else if (drift < -40) {
        nextPos = math.max(_smoothPosMs, nextPos + drift * 0.08);
      }
      final maxDur =
          _cachedEffectiveDurMs > 0 ? _cachedEffectiveDurMs.toDouble() : nextPos;
      _smoothPosMs = nextPos.clamp(0.0, maxDur);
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
    final blendMs = plan?.blendDurationMs ?? 8000;
    final triggerMs = plan?.triggerPositionMs ??
        math.max(
          0,
          effectiveDur - math.min(blendMs, (effectiveDur * 0.45).round()),
        );
    return (effectiveDur, triggerMs, blendMs);
  }

  (Color, Color, Color) _bandColors(bool isDark, WaveformColorScheme scheme) {
    return switch (scheme) {
      WaveformColorScheme.studioBand => isDark
          ? (
              const Color(0xFFE85D2A),
              const Color(0xFF2D9CDB),
              const Color(0xFF34C78B),
            )
          : (
              const Color(0xFFD1481B),
              const Color(0xFF1A7BB5),
              const Color(0xFF1E9B67),
            ),
      WaveformColorScheme.warmAnalog => isDark
          ? (
              const Color(0xFFD96A32),
              const Color(0xFFE5A33A),
              const Color(0xFFF2D48A),
            )
          : (
              const Color(0xFFB8521E),
              const Color(0xFFC4821D),
              const Color(0xFF9F7E28),
            ),
      WaveformColorScheme.arcticPulse => isDark
          ? (
              const Color(0xFF2E6FD1),
              const Color(0xFF47B1E8),
              const Color(0xFF7CD3C5),
            )
          : (
              const Color(0xFF2158AD),
              const Color(0xFF2184BA),
              const Color(0xFF269285),
            ),
      WaveformColorScheme.vinylSunset => isDark
          ? (
              const Color(0xFFE04848),
              const Color(0xFFF07B3F),
              const Color(0xFFF5B756),
            )
          : (
              const Color(0xFFC43131),
              const Color(0xFFD45F24),
              const Color(0xFFC2891E),
            ),
      WaveformColorScheme.emeraldStudio => isDark
          ? (
              const Color(0xFF1F8F6B),
              const Color(0xFF34C18B),
              const Color(0xFF9CE8C4),
            )
          : (
              const Color(0xFF156E51),
              const Color(0xFF1E9B67),
              const Color(0xFF3DA67B),
            ),
      WaveformColorScheme.monochrome => isDark
          ? (
              const Color(0xFFD0D5DC),
              const Color(0xFF8C94A0),
              const Color(0xFF555D69),
            )
          : (
              const Color(0xFF2B2F36),
              const Color(0xFF666E7A),
              const Color(0xFF9EA6B2),
            ),
    };
  }

  void _handleColorSchemeCycle() {
    if (widget.onTapColorScheme == null) return;
    widget.onTapColorScheme!();
    _schemePillTimer?.cancel();
    setState(() => _showSchemePill = true);
    _schemePillTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() => _showSchemePill = false);
      }
    });
  }

  void _rebuildGeometriesIfNeeded({bool force = false, bool? isDark}) {
    final dark = isDark ?? _lastIsDark ?? true;
    final scheme = widget.colorScheme;
    final schemeChanged = scheme != _lastColorScheme;
    _lastColorScheme = scheme;
    final (bassColor, vocalColor, instColor) = _bandColors(dark, scheme);
    final (effectiveDur, triggerMs, blendMs) = _computeTiming();
    final (zoomTier, bucketMs) =
        _TrackWaveformGeometry.zoomTierFor(_visibleWindowMs);
    final tierChanged = zoomTier != _cachedZoomTier || schemeChanged;
    final hasNext = widget.nextTrack != null;
    final hasOverlap = hasNext && blendMs > 0;
    final timingChanged = effectiveDur != _cachedEffectiveDurMs ||
        triggerMs != _cachedTriggerMs ||
        blendMs != _cachedBlendMs;

    _cachedEffectiveDurMs = effectiveDur;
    _cachedTriggerMs = triggerMs;
    _cachedBlendMs = blendMs;
    _cachedZoomTier = zoomTier;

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

    final introBlendMs =
        widget.previousTrack != null ? widget.previousBlendDurationMs : 0;
    final introCurve = widget.introAdaptiveCurve ?? const [0.0, 1.0];

    // Previous (outgoing) track geometry
    final prevTrack = widget.previousTrack;
    final prevAnalysis = widget.previousAnalysis;
    final prevDur = widget.previousEndedAtPosMs > 0
        ? widget.previousEndedAtPosMs
        : (prevAnalysis?.durationMs ?? prevTrack?.durationMs ?? 0);
    if (prevTrack == null || prevDur <= 0) {
      _previousGeom?.dispose();
      _previousGeom = null;
    } else {
      final prevBlend = math.min(widget.previousBlendDurationMs, prevDur);
      final prevTrigger = math.max(0, prevDur - prevBlend);
      if (force ||
          tierChanged ||
          _previousGeom == null ||
          _previousGeom!.trackId != prevTrack.id ||
          !identical(_previousGeom!.analysis, prevAnalysis) ||
          _previousGeom!.durationMs != prevDur ||
          _previousGeom!.blendMs != prevBlend ||
          _previousGeom!.isDark != dark ||
          _previousGeom!.zoomTier != zoomTier) {
        _previousGeom?.dispose();
        _previousGeom = _TrackWaveformGeometry.build(
          trackId: prevTrack.id,
          analysis: prevAnalysis,
          durationMs: prevDur,
          triggerMs: prevTrigger,
          blendMs: prevBlend,
          introBlendMs: 0,
          introAdaptiveCurve: const [0.0, 1.0],
          hasOverlap: prevBlend > 0,
          isOutgoing: true,
          isDark: dark,
          colorScheme: scheme,
          zoomTier: zoomTier,
          bucketMs: bucketMs,
          bassColor: bassColor,
          vocalColor: vocalColor,
          instColor: instColor,
          adaptiveInCurve: const [0.0, 1.0],
        );
      }
    }

    // Current track geometry (retains intro crossfade shape cleanly after switch)
    if (currentTrack == null || effectiveDur <= 0) {
      _currentGeom?.dispose();
      _currentGeom = null;
    } else if (force ||
        tierChanged ||
        _currentGeom == null ||
        _currentGeom!.trackId != currentTrack.id ||
        !identical(_currentGeom!.analysis, curAnalysis) ||
        _currentGeom!.durationMs != effectiveDur ||
        _currentGeom!.triggerMs != triggerMs ||
        _currentGeom!.blendMs != blendMs ||
        _currentGeom!.introBlendMs != introBlendMs ||
        _currentGeom!.hasOverlap != hasOverlap ||
        _currentGeom!.isDark != dark ||
        _currentGeom!.colorScheme != scheme ||
        _currentGeom!.zoomTier != zoomTier) {
      _currentGeom?.dispose();
      _currentGeom = _TrackWaveformGeometry.build(
        trackId: currentTrack.id,
        analysis: curAnalysis,
        durationMs: effectiveDur,
        triggerMs: triggerMs,
        blendMs: blendMs,
        introBlendMs: introBlendMs,
        introAdaptiveCurve: introCurve,
        hasOverlap: hasOverlap,
        isOutgoing: true,
        isDark: dark,
        colorScheme: scheme,
        zoomTier: zoomTier,
        bucketMs: bucketMs,
        bassColor: bassColor,
        vocalColor: vocalColor,
        instColor: instColor,
        adaptiveInCurve: _adaptiveInCurve,
      );
    }

    // Next & optional Following (short-song <30s lookahead) track geometries
    final nextTrack = widget.nextTrack;
    final nextAnalysis = widget.nextAnalysis;
    final followingTrack = widget.followingTrack;
    final followingAnalysis = widget.followingAnalysis;
    if (nextTrack == null) {
      _nextGeom?.dispose();
      _nextGeom = null;
      _followingGeom?.dispose();
      _followingGeom = null;
      _cachedFollowingTriggerInNextMs = 0;
      _cachedFollowingBlendMs = 0;
    } else {
      final nextDur = (nextAnalysis?.durationMs ?? 0) > 0
          ? nextAnalysis!.durationMs
          : (nextTrack.durationMs > 0
              ? nextTrack.durationMs
              : math.max(30000, (effectiveDur * 0.75).round()));
      final hasFollowing = followingTrack != null;
      final fPlan = widget.followingBlendoverPlan;
      final fBlendMs = hasFollowing
          ? (fPlan?.blendDurationMs ?? math.min(blendMs, (nextDur * 0.45).round()))
          : 0;
      final fTriggerInNextMs = hasFollowing
          ? (fPlan?.triggerPositionMs ?? math.max(0, nextDur - fBlendMs))
          : 0;
      final fTimingChanged = fTriggerInNextMs != _cachedFollowingTriggerInNextMs ||
          fBlendMs != _cachedFollowingBlendMs;
      _cachedFollowingTriggerInNextMs = fTriggerInNextMs;
      _cachedFollowingBlendMs = fBlendMs;

      if (hasFollowing &&
          (force ||
              fTimingChanged ||
              !identical(_nextGeom?.analysis, nextAnalysis))) {
        _followingAdaptiveInCurve = BlendoverCurve.buildAdaptiveIncomingCurve(
          steps: 32,
          triggerMs: fTriggerInNextMs,
          blendDurationMs: math.max(1, fBlendMs),
          outgoingAnalysis: nextAnalysis,
        );
      }

      if (force ||
          tierChanged ||
          needAdaptiveCurve ||
          fTimingChanged ||
          _nextGeom == null ||
          _nextGeom!.trackId != nextTrack.id ||
          !identical(_nextGeom!.analysis, nextAnalysis) ||
          _nextGeom!.durationMs != nextDur ||
          _nextGeom!.triggerMs != (hasFollowing ? fTriggerInNextMs : triggerMs) ||
          _nextGeom!.blendMs != (hasFollowing ? fBlendMs : blendMs) ||
          _nextGeom!.introBlendMs != (hasFollowing ? blendMs : 0) ||
          _nextGeom!.hasOverlap != (hasFollowing ? (fBlendMs > 0) : (blendMs > 0)) ||
          _nextGeom!.isOutgoing != hasFollowing ||
          _nextGeom!.isDark != dark ||
          _nextGeom!.colorScheme != scheme ||
          _nextGeom!.zoomTier != zoomTier) {
        _nextGeom?.dispose();
        _nextGeom = _TrackWaveformGeometry.build(
          trackId: nextTrack.id,
          analysis: nextAnalysis,
          durationMs: nextDur,
          triggerMs: hasFollowing ? fTriggerInNextMs : triggerMs,
          blendMs: hasFollowing ? fBlendMs : blendMs,
          introBlendMs: hasFollowing ? blendMs : 0,
          introAdaptiveCurve:
              hasFollowing ? _adaptiveInCurve : const [0.0, 1.0],
          hasOverlap: hasFollowing ? (fBlendMs > 0) : (blendMs > 0),
          isOutgoing: hasFollowing,
          isDark: dark,
          colorScheme: scheme,
          zoomTier: zoomTier,
          bucketMs: bucketMs,
          bassColor: bassColor,
          vocalColor: vocalColor,
          instColor: instColor,
          adaptiveInCurve: _adaptiveInCurve,
        );
      }

      if (!hasFollowing) {
        _followingGeom?.dispose();
        _followingGeom = null;
      } else {
        final folDur = (followingAnalysis?.durationMs ?? 0) > 0
            ? followingAnalysis!.durationMs
            : (followingTrack.durationMs > 0
                ? followingTrack.durationMs
                : 120000);
        if (force ||
            tierChanged ||
            fTimingChanged ||
            _followingGeom == null ||
            _followingGeom!.trackId != followingTrack.id ||
            !identical(_followingGeom!.analysis, followingAnalysis) ||
            _followingGeom!.durationMs != folDur ||
            _followingGeom!.blendMs != fBlendMs ||
            _followingGeom!.isDark != dark ||
            _followingGeom!.colorScheme != scheme ||
            _followingGeom!.zoomTier != zoomTier) {
          _followingGeom?.dispose();
          _followingGeom = _TrackWaveformGeometry.build(
            trackId: followingTrack.id,
            analysis: followingAnalysis,
            durationMs: folDur,
            triggerMs: fTriggerInNextMs,
            blendMs: fBlendMs,
            introBlendMs: 0,
            introAdaptiveCurve: const [0.0, 1.0],
            hasOverlap: fBlendMs > 0,
            isOutgoing: false,
            isDark: dark,
            colorScheme: scheme,
            zoomTier: zoomTier,
            bucketMs: bucketMs,
            bassColor: bassColor,
            vocalColor: vocalColor,
            instColor: instColor,
            adaptiveInCurve: _followingAdaptiveInCurve,
          );
        }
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
      _lastFrameTime = DateTime.now();
    }
    if (oldWidget.currentTrack?.id != widget.currentTrack?.id) {
      _lastAnchorPosMs = widget.positionListenable.value;
      _smoothPosMs = _lastAnchorPosMs.toDouble();
      _lastFrameTime = DateTime.now();
    }
    _rebuildGeometriesIfNeeded();
    if (widget.isPlaying && !_ticker.isActive) {
      _lastFrameTime = DateTime.now();
      _ticker.start();
    } else if (!widget.isPlaying && _ticker.isActive) {
      _ticker.stop();
      _smoothPosMs = widget.positionListenable.value.toDouble();
    }
  }

  @override
  void dispose() {
    _schemePillTimer?.cancel();
    widget.positionListenable.removeListener(_onPositionAnchor);
    _ticker.dispose();
    _previousGeom?.dispose();
    _currentGeom?.dispose();
    _nextGeom?.dispose();
    _followingGeom?.dispose();
    super.dispose();
  }

  void _updateZoom(double nextWindowMs) {
    final clamped = nextWindowMs.clamp(
      SongMixTimeline.minWindowMs,
      SongMixTimeline.maxWindowMs,
    );
    if ((clamped - _visibleWindowMs).abs() < 1.0) return;
    setState(() {
      _visibleWindowMs = clamped;
      _rebuildGeometriesIfNeeded();
    });
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
        final scroll = ev as PointerScrollEvent;
        final factor = math.pow(1.0015, scroll.scrollDelta.dy).toDouble();
        _updateZoom(_visibleWindowMs * factor);
      });
    } else if (event is PointerScaleEvent) {
      if (event.scale <= 0) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
        final scaleEv = ev as PointerScaleEvent;
        _updateZoom(_visibleWindowMs / scaleEv.scale);
      });
    }
  }

  void _resetZoom() => _updateZoom(SongMixTimeline.defaultWindowMs);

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
    _lastFrameTime = DateTime.now();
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
    final (bassColor, vocalColor, instColor) =
        _bandColors(pal.isDark, widget.colorScheme);
    final canSeek = widget.onSeek != null &&
        widget.currentTrack != null &&
        _cachedEffectiveDurMs > 0;
    final canCycleColor = widget.onTapColorScheme != null;

    final plan = widget.blendoverPlan;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final canvasLayer = RepaintBoundary(
          child: CustomPaint(
            painter: _SongMixTimelinePainter(
              palette: pal,
              bassColor: bassColor,
              instColor: instColor,
              smoothPosMs: _smoothPosMs,
              visibleWindowMs: _visibleWindowMs,
              durationMs: _cachedEffectiveDurMs,
              triggerMs: _cachedTriggerMs,
              blendMs: _cachedBlendMs,
              previousEndOffsetMs: widget.previousEndOffsetInCurrentMs,
              previousBlendMs: widget.previousBlendDurationMs,
              introAdaptiveCurve: widget.introAdaptiveCurve ?? const [0.0, 1.0],
              isBeatAware: plan?.isBeatAware ?? false,
              outgoingBeatEndMs: plan?.outgoingBeatEndMs,
              incomingBeatStartMs: plan?.incomingBeatStartMs,
              previousGeom: _previousGeom,
              currentGeom: _currentGeom,
              nextGeom: _nextGeom,
              followingGeom: _followingGeom,
              followingTriggerInNextMs: _cachedFollowingTriggerInNextMs,
              followingBlendMs: _cachedFollowingBlendMs,
              followingAdaptiveInCurve: _followingAdaptiveInCurve,
              currentSilenceSpans: widget.currentSilenceSpans,
              adaptiveInCurve: _adaptiveInCurve,
              hasCurrentTrack: widget.currentTrack != null,
              hasNextTrack: widget.nextTrack != null,
              hasFollowingTrack: widget.followingTrack != null,
              isBlending: widget.isBlending,
            ),
          ),
        );

        final interactiveLayer = MouseRegion(
          cursor: (canSeek || canCycleColor)
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: canSeek
                ? (d) => _seekFromLocalX(d.localPosition.dx, width)
                : null,
            onSecondaryTap: canCycleColor ? _handleColorSchemeCycle : null,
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
                _updateZoom(_scaleBaseWindowMs / details.scale);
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
                                widget.followingTrack != null
                                    ? 'NEXT → ${widget.nextTrack!.title}  ▸  ${widget.followingTrack!.title}'
                                    : 'NEXT → ${widget.nextTrack!.title}',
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
                if (widget.onTapColorScheme != null)
                  Positioned(
                    bottom: 16,
                    right: 8,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _showSchemePill ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: pal.surface.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: pal.border),
                          ),
                          child: Text(
                            widget.colorScheme.label,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              color: pal.textPrimary,
                            ),
                          ),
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
    required this.instColor,
    required this.smoothPosMs,
    required this.visibleWindowMs,
    required this.durationMs,
    required this.triggerMs,
    required this.blendMs,
    required this.previousEndOffsetMs,
    required this.previousBlendMs,
    required this.introAdaptiveCurve,
    required this.isBeatAware,
    required this.outgoingBeatEndMs,
    required this.incomingBeatStartMs,
    required this.previousGeom,
    required this.currentGeom,
    required this.nextGeom,
    this.followingGeom,
    this.followingTriggerInNextMs = 0,
    this.followingBlendMs = 0,
    this.followingAdaptiveInCurve = const [0.0, 1.0],
    this.currentSilenceSpans = const [],
    required this.adaptiveInCurve,
    required this.hasCurrentTrack,
    required this.hasNextTrack,
    this.hasFollowingTrack = false,
    required this.isBlending,
  });

  final JukeboxPalette palette;
  final Color bassColor;
  final Color instColor;
  final double smoothPosMs;
  final double visibleWindowMs;
  final int durationMs;
  final int triggerMs;
  final int blendMs;
  final int previousEndOffsetMs;
  final int previousBlendMs;
  final List<double> introAdaptiveCurve;
  final bool isBeatAware;
  final int? outgoingBeatEndMs;
  final int? incomingBeatStartMs;
  final _TrackWaveformGeometry? previousGeom;
  final _TrackWaveformGeometry? currentGeom;
  final _TrackWaveformGeometry? nextGeom;
  final _TrackWaveformGeometry? followingGeom;
  final int followingTriggerInNextMs;
  final int followingBlendMs;
  final List<double> followingAdaptiveInCurve;
  final List<SilenceSpan> currentSilenceSpans;
  final List<double> adaptiveInCurve;
  final bool hasCurrentTrack;
  final bool hasNextTrack;
  final bool hasFollowingTrack;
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

    // Subtle 20% history tint
    canvas.drawRect(
      Rect.fromLTWH(0, 0, playheadX, size.height),
      Paint()..color = palette.surface.withValues(alpha: 0.36),
    );

    // Horizontal center baseline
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

    // 1. Intro / previous crossfade corridor (stays visible until scrolled off left edge)
    if (previousGeom != null && previousBlendMs > 0) {
      final introStartX = playheadX - smoothPosMs * pxPerMs;
      final introEndX =
          playheadX + (previousEndOffsetMs - smoothPosMs) * pxPerMs;
      _drawMixCorridor(
        canvas,
        size,
        introStartX,
        introEndX,
        trackTop,
        trackBottom,
        trackHeight,
        highlighted: isBlending,
      );
    }

    // 2. Upcoming / outgoing crossfade corridor (matches actual blendMs even when tail silence is trimmed)
    final mixStartX = playheadX + (triggerMs - smoothPosMs) * pxPerMs;
    final mixEndX = playheadX + (triggerMs + blendMs - smoothPosMs) * pxPerMs;
    if (hasNextTrack && blendMs > 0) {
      _drawMixCorridor(
        canvas,
        size,
        mixStartX,
        mixEndX,
        trackTop,
        trackBottom,
        trackHeight,
        highlighted: false,
      );
    }

    // 2b. Following track mix corridor (for short-song <30s lookahead)
    final followingStartMs = triggerMs + followingTriggerInNextMs;
    final fMixStartX = playheadX + (followingStartMs - smoothPosMs) * pxPerMs;
    final fMixEndX =
        playheadX + (followingStartMs + followingBlendMs - smoothPosMs) * pxPerMs;
    if (followingGeom != null && hasFollowingTrack && followingBlendMs > 0) {
      _drawMixCorridor(
        canvas,
        size,
        fMixStartX,
        fMixEndX,
        trackTop,
        trackBottom,
        trackHeight,
        highlighted: false,
      );
    }

    // Subtle cut-silence span overlays on current track
    if (currentSilenceSpans.isNotEmpty) {
      for (final span in currentSilenceSpans) {
        final sx = (playheadX + (span.startMs - smoothPosMs) * pxPerMs)
            .clamp(0.0, size.width);
        final ex = (playheadX + (span.endMs - smoothPosMs) * pxPerMs)
            .clamp(0.0, size.width);
        if (ex <= sx) continue;
        canvas.drawRect(
          Rect.fromLTWH(sx, trackTop, ex - sx, trackHeight),
          Paint()..color = palette.danger.withValues(alpha: 0.14),
        );
        if (ex - sx >= 22) {
          final tp = TextPainter(
            text: TextSpan(
              text: 'CUT',
              style: TextStyle(
                fontSize: 8,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                color: palette.danger.withValues(alpha: 0.85),
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(sx + (ex - sx - tp.width) * 0.5, trackTop + 3));
        }
      }
    }

    // Two clipped passes blitting pre-rasterized zoom-tiered ui.Image waveforms:
    // Pass 1: 20% history (dimmed)
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, trackTop, playheadX, trackHeight));
    _blitWaveforms(canvas, size, playheadX, trackTop, trackHeight, pxPerMs, 0.44);
    canvas.restore();

    // Pass 2: 80% upcoming (crisp)
    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(playheadX, trackTop, size.width - playheadX, trackHeight),
    );
    _blitWaveforms(canvas, size, playheadX, trackTop, trackHeight, pxPerMs, 0.94);
    canvas.restore();

    // Overlay crossfade curves for both intro (if still on screen) and upcoming mix
    if (previousGeom != null && previousBlendMs > 0) {
      final introStartX = playheadX - smoothPosMs * pxPerMs;
      final introEndX =
          playheadX + (previousEndOffsetMs - smoothPosMs) * pxPerMs;
      if (introEndX > 0 && introStartX < size.width) {
        _drawCrossfadeCurves(
          canvas: canvas,
          startX: introStartX,
          endX: introEndX,
          top: trackTop + 2,
          bottom: trackBottom - 2,
          clipWidth: size.width,
          inCurve: introAdaptiveCurve,
        );
      }
    }
    if (hasNextTrack && blendMs > 0 && mixEndX > mixStartX) {
      _drawCrossfadeCurves(
        canvas: canvas,
        startX: mixStartX,
        endX: mixEndX,
        top: trackTop + 2,
        bottom: trackBottom - 2,
        clipWidth: size.width,
        inCurve: adaptiveInCurve,
      );
    }
    if (followingGeom != null &&
        hasFollowingTrack &&
        followingBlendMs > 0 &&
        fMixEndX > fMixStartX) {
      _drawCrossfadeCurves(
        canvas: canvas,
        startX: fMixStartX,
        endX: fMixEndX,
        top: trackTop + 2,
        bottom: trackBottom - 2,
        clipWidth: size.width,
        inCurve: followingAdaptiveInCurve,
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

    _drawTimeRuler(canvas, size, playheadX, trackBottom, pxPerMs);
    _drawPlayhead(canvas, size, playheadX);
  }

  void _drawMixCorridor(
    Canvas canvas,
    Size size,
    double startX,
    double endX,
    double trackTop,
    double trackBottom,
    double trackHeight, {
    required bool highlighted,
  }) {
    if (endX <= 0 || startX >= size.width) return;
    final left = startX.clamp(0.0, size.width);
    final right = endX.clamp(0.0, size.width);
    if (right <= left) return;
    canvas.drawRect(
      Rect.fromLTWH(left, trackTop, right - left, trackHeight),
      Paint()
        ..color = palette.accent.withValues(alpha: highlighted ? 0.16 : 0.10),
    );
    final borderPaint = Paint()
      ..color = palette.accent.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(left, trackTop), Offset(right, trackTop), borderPaint);
    canvas.drawLine(
      Offset(left, trackBottom),
      Offset(right, trackBottom),
      borderPaint,
    );
  }

  void _blitWaveforms(
    Canvas canvas,
    Size size,
    double playheadX,
    double trackTop,
    double trackHeight,
    double pxPerMs,
    double alphaMul,
  ) {
    if (previousGeom != null) {
      final prevEndMs = previousEndOffsetMs.toDouble();
      final prevStartMs = prevEndMs - previousGeom!.durationMs;
      final dstLeft = playheadX + (prevStartMs - smoothPosMs) * pxPerMs;
      final dstRight = playheadX + (prevEndMs - smoothPosMs) * pxPerMs;
      if (dstRight > 0 && dstLeft < size.width) {
        _blitImage(
          canvas,
          previousGeom!,
          dstLeft,
          dstRight,
          trackTop,
          trackHeight,
          previousGeom!.analysis != null ? alphaMul : alphaMul * 0.36,
        );
      }
    }

    if (currentGeom != null) {
      final dstLeft = playheadX - smoothPosMs * pxPerMs;
      final dstRight =
          playheadX + (currentGeom!.durationMs - smoothPosMs) * pxPerMs;
      if (dstRight > 0 && dstLeft < size.width) {
        _blitImage(
          canvas,
          currentGeom!,
          dstLeft,
          dstRight,
          trackTop,
          trackHeight,
          currentGeom!.analysis != null ? alphaMul : alphaMul * 0.36,
        );
      }
    }

    if (nextGeom != null && hasNextTrack) {
      final dstLeft = playheadX + (triggerMs - smoothPosMs) * pxPerMs;
      final dstRight = dstLeft + nextGeom!.durationMs * pxPerMs;
      if (dstRight > 0 && dstLeft < size.width) {
        _blitImage(
          canvas,
          nextGeom!,
          dstLeft,
          dstRight,
          trackTop,
          trackHeight,
          nextGeom!.analysis != null ? alphaMul : alphaMul * 0.36,
        );
      }
    }

    if (followingGeom != null && hasFollowingTrack) {
      final followingStartMs = triggerMs + followingTriggerInNextMs;
      final dstLeft = playheadX + (followingStartMs - smoothPosMs) * pxPerMs;
      final dstRight = dstLeft + followingGeom!.durationMs * pxPerMs;
      if (dstRight > 0 && dstLeft < size.width) {
        _blitImage(
          canvas,
          followingGeom!,
          dstLeft,
          dstRight,
          trackTop,
          trackHeight,
          followingGeom!.analysis != null ? alphaMul : alphaMul * 0.36,
        );
      }
    }
  }

  void _blitImage(
    Canvas canvas,
    _TrackWaveformGeometry geom,
    double dstLeft,
    double dstRight,
    double trackTop,
    double trackHeight,
    double alpha,
  ) {
    final src = Rect.fromLTWH(
      0,
      0,
      geom.textureWidth.toDouble(),
      _TrackWaveformGeometry.textureHeight.toDouble(),
    );
    final dst = Rect.fromLTWH(
      dstLeft,
      trackTop,
      math.max(1.0, dstRight - dstLeft),
      trackHeight,
    );
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0));
    canvas.drawImageRect(geom.image, src, dst, paint);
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
      final label = '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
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
    required List<double> inCurve,
  }) {
    final span = math.max(1.0, endX - startX);
    final h = bottom - top;
    final outPath = Path();
    final inPath = Path();
    final steps = math.max(1, inCurve.length - 1);
    var started = false;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = startX + t * span;
      if (x < -8 || x > clipWidth + 8) continue;
      final outY = bottom - BlendoverCurve.outgoingGain(t) * h;
      final inY = bottom - inCurve[i] * h;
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
        old.previousGeom != previousGeom ||
        old.currentGeom != currentGeom ||
        old.nextGeom != nextGeom ||
        old.followingGeom != followingGeom ||
        old.followingTriggerInNextMs != followingTriggerInNextMs ||
        old.followingBlendMs != followingBlendMs ||
        old.followingAdaptiveInCurve != followingAdaptiveInCurve ||
        old.currentSilenceSpans != currentSilenceSpans ||
        old.previousEndOffsetMs != previousEndOffsetMs ||
        old.previousBlendMs != previousBlendMs ||
        old.adaptiveInCurve != adaptiveInCurve ||
        old.introAdaptiveCurve != introAdaptiveCurve ||
        old.triggerMs != triggerMs ||
        old.blendMs != blendMs ||
        old.isBlending != isBlending ||
        old.isBeatAware != isBeatAware ||
        old.hasCurrentTrack != hasCurrentTrack ||
        old.hasNextTrack != hasNextTrack ||
        old.hasFollowingTrack != hasFollowingTrack ||
        old.palette != palette;
  }
}
