// Phase 4c (non-core): Dead Drop sequence generation.
// Pure UI-layer logic over core Stimulus values (read-only). A
// round flashes a short sequence of pads (2–4 steps, cycling by
// round) and the player repeats it from memory. Completing a
// session feeds dossier/lore progression via
// AppController.unlockNextLogFromDeadDrop.

import 'dart:math' as math;

import '../core/round_factory.dart';

/// The four sequence pads: direction-anchored stimuli, distinct in
/// colour, shape, and direction so each pad reads independently.
const List<Stimulus> deadDropPads = [
  Stimulus(
      color: StimulusColor.red,
      shape: StimulusShape.square,
      direction: StimulusDirection.up),
  Stimulus(
      color: StimulusColor.cyan,
      shape: StimulusShape.circle,
      direction: StimulusDirection.right),
  Stimulus(
      color: StimulusColor.volt,
      shape: StimulusShape.triangle,
      direction: StimulusDirection.down),
  Stimulus(
      color: StimulusColor.violet,
      shape: StimulusShape.hexagon,
      direction: StimulusDirection.left),
];

/// Sequence length for a 0-based session round: 2, 3, 4, 2, 3, 4…
int deadDropLengthForRound(int roundIndex) => 2 + (roundIndex % 3);

/// Generates a pad-index sequence of [length] with no immediate
/// repeats (back-to-back identical flashes would read as one).
List<int> generateDeadDropSequence(math.Random rng, int length) {
  final sequence = <int>[];
  while (sequence.length < length) {
    final value = rng.nextInt(deadDropPads.length);
    if (sequence.isNotEmpty && sequence.last == value) continue;
    sequence.add(value);
  }
  return sequence;
}

/// Compact recall reveal string, e.g. "↑ → ↓".
String deadDropSequenceLabel(List<int> sequence) =>
    sequence.map((i) => deadDropPads[i].direction.arrow).join(' ');
