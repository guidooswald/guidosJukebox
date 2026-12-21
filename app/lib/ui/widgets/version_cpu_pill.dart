import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/app_info.dart';
import '../core/jukebox_themes.dart';
import '../core/window_controls.dart';

/// Compact top-bar pill showing the app version/build and a 1-minute PC CPU history sparkline.
class VersionCpuPill extends StatefulWidget {
  const VersionCpuPill({
    super.key,
    required this.onTap,
    this.sampleProvider,
    this.sampleInterval = const Duration(seconds: 1),
    this.maxSamples = 60,
  });

  final VoidCallback onTap;
  final Future<double?> Function()? sampleProvider;
  final Duration sampleInterval;
  final int maxSamples;

  @override
  State<VersionCpuPill> createState() => _VersionCpuPillState();
}

class _VersionCpuPillState extends State<VersionCpuPill> {
  final List<double> _samples = <double>[];
  Timer? _timer;
  bool _sampling = false;

  bool get _cpuSupported =>
      widget.sampleProvider != null || Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (_cpuSupported) {
      unawaited(_pollSample());
      _timer = Timer.periodic(widget.sampleInterval, (_) {
        unawaited(_pollSample());
      });
    }
  }

  Future<void> _pollSample() async {
    if (_sampling || !mounted) return;
    _sampling = true;
    try {
      final provider = widget.sampleProvider ?? WindowControls.getSystemCpuUsage;
      final value = await provider();
      if (!mounted || value == null || value.isNaN) return;
      final clamped = value.clamp(0.0, 1.0);
      setState(() {
        _samples.add(clamped);
        if (_samples.length > widget.maxSamples) {
          _samples.removeRange(0, _samples.length - widget.maxSamples);
        }
      });
    } catch (_) {
      // Ignore transient sampling errors.
    } finally {
      _sampling = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Color _usageColor(JukeboxPalette pal, double usage) {
    if (usage > 0.85) return pal.danger;
    if (usage >= 0.70) return const Color(0xFFF59E0B);
    return pal.accent;
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final hasSamples = _samples.isNotEmpty;
    final latest = hasSamples ? _samples.last : 0.0;
    final avg = hasSamples
        ? _samples.reduce((a, b) => a + b) / _samples.length
        : 0.0;
    final latestPct = (latest * 100).round().clamp(0, 100);
    final avgPct = (avg * 100).round().clamp(0, 100);
    final graphColor = _usageColor(pal, latest);
    final pctColor = latest >= 0.70 ? graphColor : pal.textSecondary;

    final tooltipMsg = _cpuSupported
        ? "Guido's Jukebox ${AppInfo.displayVersion} • PC CPU: $latestPct% (1m avg: $avgPct%) • Click to open GitHub"
        : "Guido's Jukebox ${AppInfo.displayVersion} • Click to open GitHub";

    return Tooltip(
      message: tooltipMsg,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: pal.raised,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: pal.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppInfo.displayVersion,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    color: pal.textMuted,
                  ),
                ),
                if (_cpuSupported) ...[
                  const SizedBox(width: 6),
                  Container(width: 1, height: 12, color: pal.border),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 58,
                    height: 14,
                    child: CustomPaint(
                      painter: _CpuSparklinePainter(
                        samples: _samples,
                        maxSamples: widget.maxSamples,
                        lineColor: graphColor,
                        gridColor: pal.border.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '$latestPct%',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 10,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                        color: pctColor,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CpuSparklinePainter extends CustomPainter {
  const _CpuSparklinePainter({
    required this.samples,
    required this.maxSamples,
    required this.lineColor,
    required this.gridColor,
  });

  final List<double> samples;
  final int maxSamples;
  final Color lineColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // Subtle baseline & mid grid lines.
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.75;
    canvas.drawLine(Offset(0, h - 0.5), Offset(w, h - 0.5), gridPaint);
    canvas.drawLine(Offset(0, h * 0.5), Offset(w, h * 0.5),
        gridPaint..color = gridColor.withValues(alpha: 0.35));

    if (samples.isEmpty) return;

    final slots = maxSamples > 1 ? maxSamples - 1 : 1;
    final stepX = w / slots;
    final startSlot = maxSamples - samples.length;

    final linePath = Path();
    final fillPath = Path();
    final topPad = 1.5;
    final usableH = (h - topPad - 1.0).clamp(1.0, h);

    double yFor(double v) => topPad + (1.0 - v.clamp(0.0, 1.0)) * usableH;

    final firstX = (startSlot * stepX).clamp(0.0, w);
    final firstY = yFor(samples.first);
    linePath.moveTo(firstX, firstY);
    fillPath.moveTo(firstX, h - 0.5);
    fillPath.lineTo(firstX, firstY);

    double lastX = firstX;
    for (var i = 1; i < samples.length; i++) {
      final x = ((startSlot + i) * stepX).clamp(0.0, w);
      final y = yFor(samples[i]);
      linePath.lineTo(x, y);
      fillPath.lineTo(x, y);
      lastX = x;
    }

    if (samples.length == 1) {
      // Draw a short tick for the very first sample so it is visible immediately.
      final x2 = (firstX - 1.5).clamp(0.0, w);
      linePath.lineTo(x2, firstY);
      fillPath.lineTo(x2, firstY);
      fillPath.lineTo(x2, h - 0.5);
    } else {
      fillPath.lineTo(lastX, h - 0.5);
    }
    fillPath.close();

    final fillPaint = Paint()
      ..color = lineColor.withValues(alpha: 0.22)
      ..style = PaintingStyle.fill;
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _CpuSparklinePainter oldDelegate) {
    return oldDelegate.lineColor != lineColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.maxSamples != maxSamples ||
        oldDelegate.samples.length != samples.length ||
        (samples.isNotEmpty &&
            oldDelegate.samples.isNotEmpty &&
            oldDelegate.samples.last != samples.last);
  }
}
