import 'dart:math' as math;

// Phase 2: visual-only stimulus renderer. Shape filled with colour,
// direction arrow centred INSIDE the shape with a dark keyline.
// NEVER renders colour/shape text labels — this widget is used only
// during the memorize phase.
//
// Phase 3 (non-core, feature-flagged): two presentation-only channels
// wrap the legacy renderer below — a border-state frame channel and a
// cutout polarity channel (see StimulusChannelConfig). Both default
// OFF / legacy, so existing runs render pixel-identically when the
// flags are absent, and no core type, timing, or answer logic changes.

import 'package:flutter/material.dart';

import '../core/round_factory.dart';
import '../theme/app_theme.dart';

/// Border-state channel drawn around the stimulus frame. [none] is the
/// legacy look (no border widget at all).
enum StimulusBorderState {
  none('none'),
  solid('solid'),
  dashed('dashed'),
  doubleRing('double-ring');

  const StimulusBorderState(this.label);

  /// Semantics wording, e.g. "dashed border".
  final String label;
}

/// Cutout polarity channel. [filled] is the legacy look (solid colour
/// shape, ice arrow); [hollow] is a dark cutout interior with a bright
/// stimulus-coloured outline and a stimulus-coloured arrow.
enum StimulusPolarity { filled, hollow }

/// Feature flags + depth gating for the two Phase 3 presentation
/// channels. Pure presentation: neither channel derives from, encodes,
/// or alters the answer — the border colour is fixed ice and never
/// follows the stimulus colour, and polarity keeps colour (outline),
/// shape (silhouette), and direction (arrow) independently readable.
///
/// Production enablement (both off by default):
///   --dart-define=STIMULUS_BORDER_CHANNEL=true
///   --dart-define=STIMULUS_POLARITY_CHANNEL=true
///
/// The polarity channel additionally requires depth >=
/// [polarityMinDepth] (default 10, aligned with the existing
/// depth-10 signal-shift/decoy-cue tier) so early runs stay clean.
/// No audio is played from here — [audioPanFor] is a data-only pairing
/// descriptor for hollow polarity — so BGM ducking, the SFX pool, and
/// every existing cue path are untouched.
class StimulusChannelConfig {
  /// First depth at which hollow polarity may appear.
  static const int defaultPolarityMinDepth = 10;

  final bool borderChannelEnabled;
  final bool polarityChannelEnabled;
  final int polarityMinDepth;

  const StimulusChannelConfig({
    this.borderChannelEnabled = false,
    this.polarityChannelEnabled = false,
    this.polarityMinDepth = defaultPolarityMinDepth,
  });

  /// Production flags from the compile-time environment; absent
  /// dart-defines resolve to false. A non-const factory on purpose:
  /// environment reads are not const-evaluable in constructor
  /// initializers on this SDK (analyzer: invalid_constant, for both
  /// bool.fromEnvironment and String.fromEnvironment comparisons).
  factory StimulusChannelConfig.production() => const StimulusChannelConfig(
        borderChannelEnabled:
            bool.fromEnvironment('STIMULUS_BORDER_CHANNEL'),
        polarityChannelEnabled:
            bool.fromEnvironment('STIMULUS_POLARITY_CHANNEL'),
      );

  static int _channelIndex(Stimulus stimulus) =>
      stimulus.color.index + stimulus.shape.index + stimulus.direction.index;

  /// Deterministic per stimulus (same card in memorize and feedback
  /// phases), cycling solid → dashed → double-ring when enabled.
  StimulusBorderState borderStateFor(Stimulus stimulus) {
    if (!borderChannelEnabled) return StimulusBorderState.none;
    // values[0] is none; offset past it to cycle the visible states.
    return StimulusBorderState
        .values[1 + _channelIndex(stimulus) % 3];
  }

  /// Hollow for roughly half the stimuli once the depth gate opens;
  /// always [StimulusPolarity.filled] while flagged off or below it.
  StimulusPolarity polarityFor(Stimulus stimulus, {required int depth}) {
    if (!polarityChannelEnabled || depth < polarityMinDepth) {
      return StimulusPolarity.filled;
    }
    return _channelIndex(stimulus).isEven
        ? StimulusPolarity.hollow
        : StimulusPolarity.filled;
  }

  /// Subtle stereo-pan pairing for hollow polarity (-1 left .. 1
  /// right), signed by arrow direction; 0 whenever polarity is filled.
  /// Descriptor only — nothing here touches an audio gateway.
  double audioPanFor(Stimulus stimulus, {required int depth}) {
    if (polarityFor(stimulus, depth: depth) != StimulusPolarity.hollow) {
      return 0.0;
    }
    return switch (stimulus.direction) {
      StimulusDirection.left => -0.45,
      StimulusDirection.right => 0.45,
      StimulusDirection.up => -0.15,
      StimulusDirection.down => 0.15,
    };
  }
}

class StimulusCard extends StatelessWidget {
  final Stimulus stimulus;
  final double size;

  /// Phase 3 border channel; [StimulusBorderState.none] (default)
  /// renders the legacy card with no border layer.
  final StimulusBorderState borderState;

  /// Phase 3 polarity channel; [StimulusPolarity.filled] (default)
  /// renders the legacy solid shape.
  final StimulusPolarity polarity;

  const StimulusCard({
    super.key,
    required this.stimulus,
    this.size = 220,
    this.borderState = StimulusBorderState.none,
    this.polarity = StimulusPolarity.filled,
  });

  /// Screen-reader description of this stimulus, e.g.
  /// "CYAN TRIANGLE, arrow pointing LEFT". Channel extras are appended
  /// only when a non-default state is active, so the legacy label is
  /// unchanged when both channels are off.
  String get semanticsLabel {
    final base = '${stimulus.color.label} ${stimulus.shape.label}, '
        'arrow pointing ${stimulus.direction.label}';
    final extras = <String>[
      if (borderState != StimulusBorderState.none)
        '${borderState.label} border',
      if (polarity == StimulusPolarity.hollow) 'hollow outline',
    ];
    return extras.isEmpty ? base : '$base, ${extras.join(', ')}';
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: semanticsLabel,
      child: ExcludeSemantics(child: _buildCard(context)),
    );
  }

  Widget _buildCard(BuildContext context) {
    final stimulusColor = hexColor(stimulus.color.hex);
    final isHollow = polarity == StimulusPolarity.hollow;
    // Border and shape painters live INSIDE the legacy SizedBox frame:
    // enabling a channel never changes this card's layout footprint.
    return SizedBox(
      width: size,
      height: size * 0.72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (borderState != StimulusBorderState.none)
            CustomPaint(
              key: ValueKey('stimulus-border-${borderState.name}'),
              size: Size(size, size * 0.72),
              painter: _StimulusBorderPainter(
                state: borderState,
                color: AppColors.ice,
              ),
            ),
          CustomPaint(
            key: ValueKey('stimulus-polarity-${polarity.name}'),
            size: Size(size * 0.72, size * 0.72),
            painter: _StimulusShapePainter(
              shape: stimulus.shape,
              color: stimulusColor,
              polarity: polarity,
            ),
          ),
          // Direction arrow centred inside the shape — no labels, ever.
          // Hollow polarity reads the arrow in the stimulus colour on
          // the dark cutout; filled keeps the legacy ice arrow. The
          // text scaler is clamped like the run HUD so large system
          // font scales cannot blow the arrow out of the frame.
          Text(
            stimulus.direction.arrow,
            textScaler: MediaQuery.textScalerOf(context).clamp(
                minScaleFactor: 0.85, maxScaleFactor: 1.15),
            style: TextStyle(
              fontSize: size * 0.22,
              fontWeight: FontWeight.w800,
              color: isHollow ? stimulusColor : AppColors.ice,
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

/// Frame border for the flagged border-state channel. Strokes are
/// inset by half their width (+1.5px) so the ring always paints fully
/// inside the card bounds at any card size.
class _StimulusBorderPainter extends CustomPainter {
  final StimulusBorderState state;
  final Color color;

  const _StimulusBorderPainter({required this.state, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = (size.width / 220).clamp(0.6, 1.4);
    final strokeWidth = 2.0 * scale;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    RRect ring(double inset) => RRect.fromRectAndRadius(
          Rect.fromLTWH(
              inset, inset, size.width - inset * 2, size.height - inset * 2),
          Radius.circular(math.max(6.0, 14 * scale - inset)),
        );

    final outerInset = strokeWidth / 2 + 1.5;
    switch (state) {
      case StimulusBorderState.none:
        return;
      case StimulusBorderState.solid:
        canvas.drawRRect(ring(outerInset), paint);
      case StimulusBorderState.dashed:
        final path = Path()..addRRect(ring(outerInset));
        final dash = math.max(6.0, 10 * scale);
        final gap = math.max(4.0, 7 * scale);
        for (final metric in path.computeMetrics()) {
          var distance = 0.0;
          while (distance < metric.length) {
            canvas.drawPath(
              metric.extractPath(
                  distance, math.min(distance + dash, metric.length)),
              paint,
            );
            distance += dash + gap;
          }
        }
      case StimulusBorderState.doubleRing:
        canvas.drawRRect(ring(outerInset), paint);
        final innerPaint = Paint()
          ..color = color.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.25, strokeWidth * 0.65);
        canvas.drawRRect(ring(outerInset + 7 * scale), innerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _StimulusBorderPainter old) =>
      old.state != state || old.color != color;
}

class _StimulusShapePainter extends CustomPainter {
  final StimulusShape shape;
  final Color color;
  final StimulusPolarity polarity;

  const _StimulusShapePainter({
    required this.shape,
    required this.color,
    this.polarity = StimulusPolarity.filled,
  });

  @override
  void paint(Canvas canvas, Size size) {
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
    if (polarity == StimulusPolarity.hollow) {
      // Hollow cutout: dark interior, then the stimulus-coloured
      // outline over a wider dark keyline so the stroke stays legible
      // against both the cutout and the animated tunnel behind it.
      canvas.drawPath(path, Paint()..color = const Color(0xFF05070A));
      final strokeWidth = math.max(3.0, size.shortestSide * 0.06);
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF05070A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 3.5
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeJoin = StrokeJoin.round,
      );
      return;
    }
    final paint = Paint()..color = color;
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
      old.shape != shape ||
      old.color != color ||
      old.polarity != polarity;
}
