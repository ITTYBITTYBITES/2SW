import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class StarBeanIcon extends StatelessWidget {
  final double size;
  const StarBeanIcon({super.key, this.size = 16.0});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _StarBeanPainter(),
      ),
    );
  }
}

class _StarBeanPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.gold
      ..style = PaintingStyle.fill;

    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    final rRect = RRect.fromRectAndRadius(rect, Radius.circular(size.width * 0.4));
    canvas.drawRRect(rRect, paint);

    // Center crease
    final creasePaint = Paint()
      ..color = AppColors.canvas
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final path = Path()
      ..moveTo(size.width * 0.5, size.height * 0.2)
      ..quadraticBezierTo(size.width * 0.38, size.height * 0.5, size.width * 0.5, size.height * 0.8);
    canvas.drawPath(path, creasePaint);

    // Crisp 5-point star in the center
    final starPaint = Paint()
      ..color = AppColors.canvas
      ..style = PaintingStyle.fill;

    final center = Offset(size.width * 0.65, size.height * 0.38);
    final radius = size.width * 0.16;
    final starPath = Path();
    const points = 5;
    final angle = math.pi / points;
    for (int i = 0; i < points * 2; i++) {
      final r = (i % 2 == 0) ? radius : radius * 0.45;
      final currAngle = i * angle - math.pi / 2;
      final x = center.dx + r * math.cos(currAngle);
      final y = center.dy + r * math.sin(currAngle);
      if (i == 0) {
        starPath.moveTo(x, y);
      } else {
        starPath.lineTo(x, y);
      }
    }
    starPath.close();
    canvas.drawPath(starPath, starPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
