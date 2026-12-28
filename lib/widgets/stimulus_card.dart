import 'dart:math' as math;

// Phase 2: visual-only stimulus renderer. Shape filled with colour,
// direction arrow centred INSIDE the shape with a dark keyline.
// NEVER renders colour/shape text labels — this widget is used only
// during the memorize phase.

import 'package:flutter/material.dart';

import '../core/round_factory.dart';
import '../theme/app_theme.dart';

class StimulusCard extends StatelessWidget {
  final Stimulus stimulus;
  final double size;

  const StimulusCard({super.key, required this.stimulus, this.size = 220});

  /// Screen-reader description of this stimulus, e.g.
  /// "CYAN TRIANGLE, arrow pointing LEFT".
  String get semanticsLabel =>
      '${stimulus.color.label} ${stimulus.shape.label}, '
      'arrow pointing ${stimulus.direction.label}';

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: semanticsLabel,
      child: ExcludeSemantics(child: _buildCard()),
    );
  }

  Widget _buildCard() {
    return SizedBox(
      width: size,
      height: size * 0.72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size * 0.72, size * 0.72),
            painter: _StimulusShapePainter(
              shape: stimulus.shape,
              color: hexColor(stimulus.color.hex),
            ),
          ),
          // Direction arrow centred inside the shape — no labels, ever.
          Text(
            stimulus.direction.arrow,
            style: TextStyle(
              fontSize: size * 0.22,
              fontWeight: FontWeight.w800,
              color: AppColors.ice,
              shadows: const [
                Shadow(
                    color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StimulusShapePainter extends CustomPainter {
  final StimulusShape shape;
  final Color color;

  const _StimulusShapePainter({required this.shape, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final path = Path();
    switch (shape) {
      case StimulusShape.square:
        path.addRect(Rect.fromCircle(center: center, radius: r * 0.92));
      case StimulusShape.circle:
        path.addOval(Rect.fromCircle(center: center, radius: r));
      case StimulusShape.triangle:
        path.moveTo(center.dx, center.dy - r);
        path.lineTo(center.dx + r * 0.9, center.dy + r * 0.75);
        path.lineTo(center.dx - r * 0.9, center.dy + r * 0.75);
        path.close();
      case StimulusShape.diamond:
        path.moveTo(center.dx, center.dy - r);
        path.lineTo(center.dx + r, center.dy);
        path.lineTo(center.dx, center.dy + r);
        path.lineTo(center.dx - r, center.dy);
        path.close();
      case StimulusShape.hexagon:
        for (var i = 0; i < 6; i++) {
          final angle = math.pi / 6 + i * math.pi / 3;
          final point = Offset(
            center.dx + r * math.cos(angle),
            center.dy + r * math.sin(angle),
          );
          if (i == 0) {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        path.close();
      case StimulusShape.bar:
        path.addRect(Rect.fromCenter(
          center: center,
          width: r * 2,
          height: r * 0.72,
        ));
    }
    canvas.drawPath(path, paint);
    // Dark keyline (#05070A) so pale colours (ICE) still read on canvas.
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF05070A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _StimulusShapePainter old) =>
      old.shape != shape || old.color != color;
}
