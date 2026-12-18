import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Vector-painted precision turntable icon matching `assets/branding/app-icon-*.svg`.
class TurntableIcon extends StatelessWidget {
  const TurntableIcon({
    super.key,
    this.size = 32,
    required this.isDark,
    required this.accentColor,
  });

  final double size;
  final bool isDark;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _TurntableIconPainter(
        isDark: isDark,
        accentColor: accentColor,
      ),
    );
  }
}

class _TurntableIconPainter extends CustomPainter {
  _TurntableIconPainter({
    required this.isDark,
    required this.accentColor,
  });

  final bool isDark;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 512.0;
    canvas.save();
    canvas.scale(s, s);

    // Squircle chassis
    final chassisRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(24, 24, 464, 464),
      const Radius.circular(108),
    );
    canvas.drawRRect(
      chassisRect,
      Paint()..color = isDark ? const Color(0xFF181A1D) : const Color(0xFFF2EFE8),
    );
    canvas.drawRRect(
      chassisRect,
      Paint()
        ..color = isDark ? const Color(0xFF2E333B) : const Color(0xFFD5D0C5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );

    // Vinyl platter
    const center = Offset(232, 264);
    canvas.drawCircle(
      center,
      158,
      Paint()..color = isDark ? const Color(0xFF22262C) : const Color(0xFF1B1E23),
    );
    final groovePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawCircle(center, 128, groovePaint);
    canvas.drawCircle(center, 96, groovePaint);

    // Accent center label + spindle
    canvas.drawCircle(center, 58, Paint()..color = accentColor);
    canvas.drawCircle(
      center,
      18,
      Paint()..color = isDark ? const Color(0xFF181A1D) : const Color(0xFFF2EFE8),
    );

    // Indicator dot
    canvas.drawCircle(const Offset(80, 432), 11, Paint()..color = accentColor);

    // Tonearm
    final armColor = isDark ? const Color(0xFFE1E5EC) : const Color(0xFF2C313A);
    canvas.drawCircle(
      const Offset(398, 126),
      28,
      Paint()..color = armColor,
    );
    final armPath = Path()
      ..moveTo(398, 126)
      ..lineTo(352, 308)
      ..lineTo(324, 342);
    canvas.drawPath(
      armPath,
      Paint()
        ..color = armColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.save();
    canvas.translate(321, 345);
    canvas.rotate(36 * math.pi / 180);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: 26, height: 38),
        const Radius.circular(6),
      ),
      Paint()..color = isDark ? const Color(0xFF111214) : accentColor,
    );
    canvas.restore();

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TurntableIconPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.accentColor != accentColor;
}
