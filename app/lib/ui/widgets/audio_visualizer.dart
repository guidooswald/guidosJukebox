import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/soloud_audio_engine.dart';
import '../../audio/spectrum_mapper.dart';
import '../../core/models/playback_state.dart';
import '../core/jukebox_themes.dart';

/// 60fps tactile audio visualizer supporting 3 industrial presets.
class AudioVisualizer extends StatefulWidget {
  const AudioVisualizer({
    super.key,
    required this.frameListenable,
    required this.preset,
    required this.isPlaying,
    this.height = 170,
  });

  final ValueListenable<AudioFrame> frameListenable;
  final VisualizerPreset preset;
  final bool isPlaying;
  final double height;

  @override
  State<AudioVisualizer> createState() => _AudioVisualizerState();
}

class _AudioVisualizerState extends State<AudioVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotationCtrl;
  final List<double> _peaks = List<double>.filled(32, 0.0);

  @override
  void initState() {
    super.initState();
    _rotationCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    if (widget.isPlaying) {
      _rotationCtrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AudioVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_rotationCtrl.isAnimating) {
      _rotationCtrl.repeat();
    } else if (!widget.isPlaying && _rotationCtrl.isAnimating) {
      _rotationCtrl.stop();
    }
  }

  @override
  void dispose() {
    _rotationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedBuilder(
        animation: Listenable.merge([widget.frameListenable, _rotationCtrl]),
        builder: (context, _) {
          final frame = widget.frameListenable.value;
          return CustomPaint(
            painter: _VisualizerPainter(
              frame: frame,
              preset: widget.preset,
              palette: p,
              spinAngle: _rotationCtrl.value * 2 * math.pi,
              peaks: _peaks,
              isPlaying: widget.isPlaying,
            ),
          );
        },
      ),
    );
  }
}

class _VisualizerPainter extends CustomPainter {
  _VisualizerPainter({
    required this.frame,
    required this.preset,
    required this.palette,
    required this.spinAngle,
    required this.peaks,
    required this.isPlaying,
  });

  final AudioFrame frame;
  final VisualizerPreset preset;
  final JukeboxPalette palette;
  final double spinAngle;
  final List<double> peaks;
  final bool isPlaying;

  @override
  void paint(Canvas canvas, Size size) {
    switch (preset) {
      case VisualizerPreset.studioSpectrum:
        _paintSpectrum(canvas, size);
      case VisualizerPreset.oscilloscopeWave:
        _paintOscilloscope(canvas, size);
      case VisualizerPreset.turntableHalo:
        _paintTurntableHalo(canvas, size);
    }
  }

  void _paintSpectrum(Canvas canvas, Size size) {
    const barCount = 32;
    const padX = 16.0;
    const padY = 14.0;
    final usableW = size.width - padX * 2;
    final usableH = size.height - padY * 2;
    final slotW = usableW / barCount;
    final barW = math.max(3.0, slotW - 4.0);

    // Subtle horizontal reference grid
    final gridPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = padY + usableH * (i / 4);
      canvas.drawLine(Offset(padX, y), Offset(size.width - padX, y), gridPaint);
    }

    final logBands = isPlaying
        ? SpectrumMapper.mapLogSpectrum(frame.fft, barCount)
        : List<double>.filled(barCount, 0.0);

    for (var i = 0; i < barCount; i++) {
      final amp = logBands[i].clamp(0.02, 1.0);
      if (amp > peaks[i]) {
        peaks[i] = amp;
      } else {
        peaks[i] = math.max(0.02, peaks[i] - 0.015);
      }

      final bh = amp * usableH;
      final x = padX + i * slotW + 2.0;
      final y = size.height - padY - bh;

      final barColor = i >= 22 ? palette.secondaryAccent : palette.accent;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barW, bh),
          const Radius.circular(2),
        ),
        Paint()..color = barColor.withValues(alpha: 0.88),
      );

      // Precision peak-hold tick
      final peakY = size.height - padY - peaks[i] * usableH;
      canvas.drawRect(
        Rect.fromLTWH(x, peakY - 2, barW, 2),
        Paint()..color = palette.textPrimary.withValues(alpha: 0.72),
      );
    }
  }

  void _paintOscilloscope(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final axisPaint = Paint()
      ..color = palette.border
      ..strokeWidth = 1;
    canvas.drawLine(Offset(14, midY), Offset(size.width - 14, midY), axisPaint);

    final wave = frame.wave;
    final count = wave.length;
    if (count < 2) return;

    final path = Path();
    final stepX = (size.width - 28) / (count - 1);
    for (var i = 0; i < count; i++) {
      final sample = isPlaying ? wave[i] : 0.0;
      final x = 14 + i * stepX;
      final y = midY + sample * (size.height * 0.40);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = palette.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintTurntableHalo(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = math.min(size.height * 0.34, size.width * 0.14);
    final pulse = isPlaying ? frame.beatPulse * 10.0 : 0.0;
    const padX = 18.0;

    // Subtle full-width baseline rails & orbital beat arcs
    final railPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.65)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(padX, center.dy),
      Offset(size.width - padX, center.dy),
      railPaint,
    );

    final haloOuterMax = baseRadius + 28 + pulse;
    final wingStartOffset = haloOuterMax + 14;
    final wingWidth = (size.width / 2) - wingStartOffset - padX;

    // Symmetrical full-width horizontal logarithmic spectrum wings
    if (wingWidth > 24) {
      const wingBars = 24;
      final wingBands = isPlaying
          ? SpectrumMapper.mapLogSpectrum(frame.fft, wingBars)
          : List<double>.filled(wingBars, 0.0);
      final slotW = wingWidth / wingBars;
      final barW = math.max(2.0, slotW - 3.0);
      final maxHalfH = (size.height / 2) - 14.0;

      for (var i = 0; i < wingBars; i++) {
        final amp = wingBands[i].clamp(0.03, 1.0);
        final halfH = math.max(3.0, amp * maxHalfH);
        final barColor = i >= 16 ? palette.secondaryAccent : palette.accent;
        final paint = Paint()
          ..color = barColor.withValues(alpha: 0.78 - (i / wingBars) * 0.25);

        // Right wing (low-to-high moving outward)
        final rx = center.dx + wingStartOffset + i * slotW;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(rx + barW / 2, center.dy),
              width: barW,
              height: halfH * 2,
            ),
            const Radius.circular(2),
          ),
          paint,
        );

        // Left wing (mirrored symmetrically)
        final lx = center.dx - wingStartOffset - (i + 1) * slotW + (slotW - barW);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(lx + barW / 2, center.dy),
              width: barW,
              height: halfH * 2,
            ),
            const Radius.circular(2),
          ),
          paint,
        );
      }
    }

    // Radial logarithmic FFT spokes around central platter
    const spokes = 48;
    final spokeBands = isPlaying
        ? SpectrumMapper.mapLogSpectrum(frame.fft, spokes)
        : List<double>.filled(spokes, 0.0);
    for (var i = 0; i < spokes; i++) {
      final angle = (i / spokes) * 2 * math.pi - math.pi / 2;
      final amp = spokeBands[i];
      final innerR = baseRadius + 6 + pulse * 0.35;
      final outerR = innerR + 5 + amp * (baseRadius * 0.52);
      final p0 = Offset(
        center.dx + math.cos(angle) * innerR,
        center.dy + math.sin(angle) * innerR,
      );
      final p1 = Offset(
        center.dx + math.cos(angle) * outerR,
        center.dy + math.sin(angle) * outerR,
      );
      canvas.drawLine(
        p0,
        p1,
        Paint()
          ..color = (i % 4 == 0 ? palette.secondaryAccent : palette.accent)
              .withValues(alpha: 0.85)
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
    }

    // Spinning vinyl platter
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(spinAngle);
    canvas.drawCircle(Offset.zero, baseRadius, Paint()..color = palette.raised);
    canvas.drawCircle(
      Offset.zero,
      baseRadius,
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(
      Offset.zero,
      baseRadius * 0.36,
      Paint()..color = palette.accent,
    );
    // Label index marker to show smooth rotation
    canvas.drawCircle(
      Offset(baseRadius * 0.22, 0),
      2.5,
      Paint()..color = palette.accentText,
    );
    canvas.drawCircle(Offset.zero, 4, Paint()..color = palette.canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VisualizerPainter oldDelegate) => true;
}
