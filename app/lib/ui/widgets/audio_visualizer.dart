import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/soloud_audio_engine.dart';
import '../../audio/spectrum_mapper.dart';
import '../../core/models/playback_state.dart';
import '../core/jukebox_themes.dart';

/// 60fps tactile audio visualizer supporting 3 presets & click-to-cycle color schemes.
class AudioVisualizer extends StatefulWidget {
  const AudioVisualizer({
    super.key,
    required this.frameListenable,
    required this.preset,
    required this.colorScheme,
    required this.isPlaying,
    this.onTap,
    this.height = 170,
    this.expandHeight = false,
  });

  final ValueListenable<AudioFrame> frameListenable;
  final VisualizerPreset preset;
  final VisualizerColorScheme colorScheme;
  final bool isPlaying;
  final VoidCallback? onTap;
  final double height;
  final bool expandHeight;

  @override
  State<AudioVisualizer> createState() => _AudioVisualizerState();
}

class _AudioVisualizerState extends State<AudioVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotationCtrl;
  final List<double> _peaks = List<double>.filled(32, 0.0);
  final List<double> _smoothedBars32 = List<double>.filled(32, 0.0);
  final List<double> _smoothedWing24 = List<double>.filled(24, 0.0);
  final List<double> _smoothedSpokes48 = List<double>.filled(48, 0.0);
  double _agcPeak = 0.55;
  bool _showSchemePill = false;
  Timer? _pillTimer;

  @override
  void initState() {
    super.initState();
    _rotationCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    widget.frameListenable.addListener(_onAudioFrame);
    if (widget.isPlaying) {
      _rotationCtrl.repeat();
    }
  }

  void _onAudioFrame() {
    final frame = widget.frameListenable.value;
    if (!widget.isPlaying) {
      _decayBuffer(_smoothedBars32);
      _decayBuffer(_smoothedWing24);
      _decayBuffer(_smoothedSpokes48);
      return;
    }

    final raw32 = SpectrumMapper.mapLogSpectrum(frame.fft, 32);
    final raw24 = SpectrumMapper.mapLogSpectrum(frame.fft, 24);
    final raw48 = SpectrumMapper.mapLogSpectrum(frame.fft, 48);

    // Lightweight visual AGC keeps loud beats reaching near full height
    // regardless of track loudness or master volume.
    var framePeak = 0.0;
    for (final v in raw32) {
      if (v > framePeak) framePeak = v;
    }
    if (framePeak > _agcPeak) {
      _agcPeak = framePeak;
    } else {
      _agcPeak = math.max(0.42, _agcPeak * 0.992);
    }
    final invAgc = 1.0 / _agcPeak;

    _smoothInto(_smoothedBars32, raw32, invAgc);
    _smoothInto(_smoothedWing24, raw24, invAgc);
    _smoothInto(_smoothedSpokes48, raw48, invAgc);
  }

  static void _smoothInto(List<double> current, List<double> target, double gain) {
    for (var i = 0; i < current.length; i++) {
      final t = (target[i] * gain).clamp(0.0, 1.0);
      // Instant attack locks bars directly to the beat; crisp gravity fall avoids flicker.
      if (t >= current[i]) {
        current[i] = t;
      } else {
        current[i] = math.max(t, current[i] - 0.055);
      }
    }
  }

  static void _decayBuffer(List<double> current) {
    for (var i = 0; i < current.length; i++) {
      current[i] = math.max(0.0, current[i] - 0.06);
    }
  }

  void _handleTap() {
    if (widget.onTap == null) return;
    widget.onTap!.call();
    _pillTimer?.cancel();
    setState(() => _showSchemePill = true);
    _pillTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() => _showSchemePill = false);
      }
    });
  }

  @override
  void didUpdateWidget(covariant AudioVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.frameListenable != widget.frameListenable) {
      oldWidget.frameListenable.removeListener(_onAudioFrame);
      widget.frameListenable.addListener(_onAudioFrame);
    }
    if (widget.isPlaying && !_rotationCtrl.isAnimating) {
      _rotationCtrl.repeat();
    } else if (!widget.isPlaying && _rotationCtrl.isAnimating) {
      _rotationCtrl.stop();
    }
  }

  @override
  void dispose() {
    _pillTimer?.cancel();
    widget.frameListenable.removeListener(_onAudioFrame);
    _rotationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final box = Container(
      height: widget.expandHeight ? null : widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: Listenable.merge([widget.frameListenable, _rotationCtrl]),
            builder: (context, _) {
              final frame = widget.frameListenable.value;
              return CustomPaint(
                painter: _VisualizerPainter(
                  frame: frame,
                  preset: widget.preset,
                  colorScheme: widget.colorScheme,
                  palette: p,
                  spinAngle: _rotationCtrl.value * 2 * math.pi,
                  peaks: _peaks,
                  bars32: _smoothedBars32,
                  wing24: _smoothedWing24,
                  spokes48: _smoothedSpokes48,
                  isPlaying: widget.isPlaying,
                ),
              );
            },
          ),
          if (widget.onTap != null)
            Positioned(
              top: 8,
              right: 10,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _showSchemePill ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 220),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: p.surface.withValues(alpha: 0.90),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: p.border),
                    ),
                    child: Text(
                      widget.colorScheme.label,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (widget.onTap == null) return box;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _handleTap,
        child: box,
      ),
    );
  }
}

class _VisColors {
  const _VisColors({
    required this.low,
    required this.mid,
    required this.high,
    required this.peak,
  });

  final Color low;
  final Color mid;
  final Color high;
  final Color peak;

  static _VisColors resolve(VisualizerColorScheme scheme, JukeboxPalette pal) {
    return switch (scheme) {
      VisualizerColorScheme.themeMatch => _VisColors(
          low: pal.accent,
          mid: pal.accent,
          high: pal.secondaryAccent,
          peak: pal.textPrimary,
        ),
      VisualizerColorScheme.studioVu => _VisColors(
          low: const Color(0xFF2EB872),
          mid: const Color(0xFFE6A73A),
          high: const Color(0xFFE04848),
          peak: pal.textPrimary,
        ),
      VisualizerColorScheme.warmTube => _VisColors(
          low: const Color(0xFFD96A32),
          mid: const Color(0xFFE59B38),
          high: const Color(0xFFF2CF7E),
          peak: const Color(0xFFFBF2DC),
        ),
      VisualizerColorScheme.nordicIce => _VisColors(
          low: const Color(0xFF2E6FD1),
          mid: const Color(0xFF47A3DC),
          high: const Color(0xFF7CD3C5),
          peak: const Color(0xFFEBF6FC),
        ),
      VisualizerColorScheme.emeraldTape => _VisColors(
          low: const Color(0xFF1F8F6B),
          mid: const Color(0xFF34C18B),
          high: const Color(0xFF8BE2B7),
          peak: const Color(0xFFE6FBF0),
        ),
      VisualizerColorScheme.monochrome => _VisColors(
          low: pal.textMuted,
          mid: pal.textSecondary,
          high: pal.textPrimary,
          peak: pal.textPrimary,
        ),
    };
  }
}

class _VisualizerPainter extends CustomPainter {
  _VisualizerPainter({
    required this.frame,
    required this.preset,
    required this.colorScheme,
    required this.palette,
    required this.spinAngle,
    required this.peaks,
    required this.bars32,
    required this.wing24,
    required this.spokes48,
    required this.isPlaying,
  });

  final AudioFrame frame;
  final VisualizerPreset preset;
  final VisualizerColorScheme colorScheme;
  final JukeboxPalette palette;
  final double spinAngle;
  final List<double> peaks;
  final List<double> bars32;
  final List<double> wing24;
  final List<double> spokes48;
  final bool isPlaying;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = _VisColors.resolve(colorScheme, palette);
    switch (preset) {
      case VisualizerPreset.studioSpectrum:
        _paintSpectrum(canvas, size, colors);
      case VisualizerPreset.oscilloscopeWave:
        _paintOscilloscope(canvas, size, colors);
      case VisualizerPreset.turntableHalo:
        _paintTurntableHalo(canvas, size, colors);
    }
  }

  void _paintSpectrum(Canvas canvas, Size size, _VisColors colors) {
    const barCount = 32;
    const padX = 16.0;
    final padY = size.height < 100 ? 8.0 : 14.0;
    final usableW = size.width - padX * 2;
    final usableH = math.max(12.0, size.height - padY * 2);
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

    final verticalGradient = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [colors.low, colors.mid, colors.high],
      stops: const [0.0, 0.62, 1.0],
    ).createShader(Rect.fromLTWH(padX, padY, usableW, usableH));

    for (var i = 0; i < barCount; i++) {
      final amp = (isPlaying ? bars32[i] : 0.0).clamp(0.02, 1.0);
      if (amp > peaks[i]) {
        peaks[i] = amp;
      } else {
        peaks[i] = math.max(0.02, peaks[i] - 0.012);
      }

      final bh = amp * usableH;
      final x = padX + i * slotW + 2.0;
      final y = size.height - padY - bh;

      final barPaint = Paint();
      if (colorScheme == VisualizerColorScheme.themeMatch) {
        final c = i >= 22 ? colors.high : colors.low;
        barPaint.color = c.withValues(alpha: 0.88);
      } else {
        barPaint.shader = verticalGradient;
      }

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barW, bh),
          const Radius.circular(2),
        ),
        barPaint,
      );

      // Precision peak-hold tick
      final peakY = size.height - padY - peaks[i] * usableH;
      canvas.drawRect(
        Rect.fromLTWH(x, peakY - 2, barW, 2),
        Paint()..color = colors.peak.withValues(alpha: 0.78),
      );
    }
  }

  void _paintOscilloscope(Canvas canvas, Size size, _VisColors colors) {
    final midY = size.height / 2;
    canvas.drawLine(
      Offset(14, midY),
      Offset(size.width - 14, midY),
      Paint()
        ..color = palette.border
        ..strokeWidth = 1,
    );

    final wave = frame.wave;
    final count = wave.length;
    if (count < 2) return;

    final path = Path();
    final stepX = (size.width - 28) / (count - 1);
    for (var i = 0; i < count; i++) {
      final sample = isPlaying ? wave[i] : 0.0;
      final x = 14 + i * stepX;
      final y = midY + sample * (size.height * 0.42);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final shader = LinearGradient(
      colors: [colors.low, colors.mid, colors.high],
    ).createShader(Rect.fromLTWH(14, 0, size.width - 28, size.height));

    // Subtle secondary echo line
    canvas.drawPath(
      path,
      Paint()
        ..color = colors.high.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintTurntableHalo(Canvas canvas, Size size, _VisColors colors) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = math.min(size.height * 0.34, size.width * 0.14);
    final pulse = isPlaying ? frame.beatPulse * 8.0 : 0.0;
    const padX = 18.0;

    // Subtle full-width baseline rail
    canvas.drawLine(
      Offset(padX, center.dy),
      Offset(size.width - padX, center.dy),
      Paint()
        ..color = palette.border.withValues(alpha: 0.65)
        ..strokeWidth = 1,
    );

    final haloOuterMax = baseRadius + 24 + pulse;
    final wingStartOffset = haloOuterMax + 14;
    final wingWidth = (size.width / 2) - wingStartOffset - padX;

    // Symmetrical full-width horizontal logarithmic spectrum wings
    if (wingWidth > 24) {
      const wingBars = 24;
      final slotW = wingWidth / wingBars;
      final barW = math.max(2.0, slotW - 3.0);
      final maxHalfH = math.max(6.0, (size.height / 2) - 10.0);

      for (var i = 0; i < wingBars; i++) {
        final amp = (isPlaying ? wing24[i] : 0.0).clamp(0.03, 1.0);
        final halfH = math.max(2.5, amp * maxHalfH);
        final t = i / (wingBars - 1);
        final barColor = t < 0.5
            ? Color.lerp(colors.low, colors.mid, t * 2)!
            : Color.lerp(colors.mid, colors.high, (t - 0.5) * 2)!;
        final paint = Paint()..color = barColor.withValues(alpha: 0.85 - t * 0.22);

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
    for (var i = 0; i < spokes; i++) {
      final angle = (i / spokes) * 2 * math.pi - math.pi / 2;
      final amp = isPlaying ? spokes48[i] : 0.0;
      final innerR = baseRadius + 5 + pulse * 0.35;
      final outerR = innerR + 4 + amp * (baseRadius * 0.55);
      final p0 = Offset(
        center.dx + math.cos(angle) * innerR,
        center.dy + math.sin(angle) * innerR,
      );
      final p1 = Offset(
        center.dx + math.cos(angle) * outerR,
        center.dy + math.sin(angle) * outerR,
      );
      final spokeColor = i % 4 == 0 ? colors.high : colors.low;
      canvas.drawLine(
        p0,
        p1,
        Paint()
          ..color = spokeColor.withValues(alpha: 0.85)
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
      Paint()..color = colors.low,
    );
    canvas.drawCircle(
      Offset(baseRadius * 0.22, 0),
      2.5,
      Paint()..color = palette.canvas,
    );
    canvas.drawCircle(Offset.zero, 4, Paint()..color = palette.canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VisualizerPainter oldDelegate) => true;
}
