// Phase 2: fake-3D warp tunnel — CustomPainter only, shared Android/Web.
// States: idle drift, memorize, question lock, correct burst, wrong
// vignette + shake, breach freeze/dim, calm debrief. No strobing at
// any depth; reduced-motion disables shake / streak motion.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum TunnelState { idle, memorize, question, correct, wrong, breach, over }

class TunnelPainter extends CustomPainter {
  final double offset; // 0..1, advances with animation
  final double speedFactor; // 0.2..1.0 from depth
  final Color accent;
  final Color secondary;
  final TunnelState state;
  final double pulse; // 0..1, decays after correct/wrong
  final bool reducedMotion;

  const TunnelPainter({
    required this.offset,
    required this.speedFactor,
    required this.accent,
    required this.secondary,
    required this.state,
    this.pulse = 0.0,
    this.reducedMotion = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.46);
    final maxR = size.width * 0.72;

    // Canvas gradient: surface at centre, canvas at edges.
    final bg = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.9,
        colors: [AppColors.surface, AppColors.canvas],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    final frozen = state == TunnelState.breach || state == TunnelState.question;
    final effectiveOffset = frozen || reducedMotion ? 0.25 : offset;

    // Perspective grid: converging lines from the vanishing point.
    final gridPaint = Paint()
      ..color = accent.withValues(alpha: 0.16 + speedFactor * 0.10)
      ..strokeWidth = 1;
    for (var i = -6; i <= 6; i++) {
      final x = center.dx + i * size.width * 0.22;
      canvas.drawLine(center, Offset(x, size.height * 1.05), gridPaint);
    }
    // Horizontal grid lines moving toward the viewer.
    for (var i = 0; i < 6; i++) {
      final t = ((i / 6) + effectiveOffset) % 1.0;
      final y = center.dy + t * t * size.height * 0.62;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Concentric rings advancing through the tunnel.
    for (var i = 0; i < 7; i++) {
      final t = ((i / 7) + effectiveOffset) % 1.0;
      final radius = maxR * math.pow(t, 1.6).toDouble() * 0.25 + 14;
      final alpha = 0.12 + 0.55 * (1 - t);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = (i.isEven ? accent : secondary).withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    // Speed streaks radiating from the vanishing point.
    if (!reducedMotion && speedFactor > 0.3) {
      final streakPaint = Paint()
        ..color = accent.withValues(alpha: 0.35 * speedFactor)
        ..strokeWidth = 1;
      for (var i = 0; i < 12; i++) {
        final angle = (i / 12) * math.pi * 2 + effectiveOffset * 0.6;
        final r1 = maxR * 0.35;
        final r2 = maxR * (0.55 + speedFactor * 0.4);
        canvas.drawLine(
          center + Offset(math.cos(angle) * r1, math.sin(angle) * r1),
          center + Offset(math.cos(angle) * r2, math.sin(angle) * r2),
          streakPaint,
        );
      }
    }

    // Correct burst: one expanding ring, brightness pulse.
    if (state == TunnelState.correct && pulse > 0) {
      canvas.drawCircle(
        center,
        20 + (1 - pulse) * maxR,
        Paint()
          ..color = AppColors.green.withValues(alpha: pulse * 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }

    // Wrong vignette: red edges, no flashing.
    if (state == TunnelState.wrong && pulse > 0) {
      final vignette = Paint()
        ..shader = RadialGradient(
          center: Alignment.center,
          radius: 0.85,
          colors: [
            Colors.transparent,
            AppColors.crimson.withValues(alpha: pulse * 0.55),
          ],
          stops: const [0.55, 1.0],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, vignette);
    }

    // Breach: freeze + dim.
    if (state == TunnelState.breach) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = Colors.black.withValues(alpha: 0.55),
      );
    }
  }

  @override
  bool shouldRepaint(covariant TunnelPainter old) =>
      old.offset != offset ||
      old.speedFactor != speedFactor ||
      old.accent != accent ||
      old.secondary != secondary ||
      old.state != state ||
      old.pulse != pulse ||
      old.reducedMotion != reducedMotion;
}

/// Animated wrapper. Drives the offset with a repeating controller and
/// decays [pulse] after a result. Reduced motion (OS setting) freezes
/// the drift and removes shake/streak motion.
class TunnelBackground extends StatefulWidget {
  final TunnelState state;
  final double speedFactor;
  final OpticTheme theme;

  const TunnelBackground({
    super.key,
    required this.state,
    required this.speedFactor,
    required this.theme,
  });

  @override
  State<TunnelBackground> createState() => _TunnelBackgroundState();
}

class _TunnelBackgroundState extends State<TunnelBackground>
    with TickerProviderStateMixin {
  late final AnimationController _offsetController;
  late final AnimationController _pulseController;

  /// Merged repaint listenable, created once. Building
  /// `Listenable.merge([...])` inside `build` would allocate a new
  /// listenable (and re-subscribe the AnimatedBuilder) on every parent
  /// rebuild — the Hub rebuilds on every state notification.
  late final Listenable _repaint;

  @override
  void initState() {
    super.initState();
    _offsetController = AnimationController(
      duration: const Duration(seconds: 3),
      vsync: this,
    )..repeat();
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 550),
      vsync: this,
    );
    _repaint = Listenable.merge([_offsetController, _pulseController]);
  }

  @override
  void didUpdateWidget(TunnelBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state != oldWidget.state &&
        (widget.state == TunnelState.correct ||
            widget.state == TunnelState.wrong)) {
      _pulseController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _offsetController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _repaint,
      builder: (context, child) {
        final pulse = widget.state == TunnelState.correct ||
                widget.state == TunnelState.wrong
            ? 1 - _pulseController.value
            : 0.0;
        var offset = _offsetController.value;
        if (widget.state == TunnelState.wrong && !reduced && pulse > 0) {
          // Subtle shake, decaying with the pulse — no strobing.
          final shake = pulse * 6;
          offset += (math.sin(_offsetController.value * 40) * shake) / 200;
        }
        // Own layer: this painter re-records every frame, so without a
        // boundary the whole route (HUD, briefing, answer grid) would be
        // repainted at 60fps. With it, only this layer repaints and the
        // static siblings are reused. isComplex + willChange tells the
        // raster cache not to try caching an always-changing layer.
        return RepaintBoundary(
          child: CustomPaint(
            painter: TunnelPainter(
              offset: offset,
              speedFactor: widget.speedFactor,
              accent: widget.theme.color,
              secondary: widget.theme.secondary,
              state: widget.state,
              pulse: pulse,
              reducedMotion: reduced,
            ),
            size: Size.infinite,
            isComplex: true,
            willChange: true,
          ),
        );
      },
    );
  }
}
