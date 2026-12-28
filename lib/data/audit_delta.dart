// Phase 4 (non-core): Audit/Delta round generation + scoring.
// Pure UI-layer logic over the core Stimulus value types (read-only
// use of lib/core/round_factory types; nothing here alters core
// round generation, scoring, or serialization). A round shows one
// stimulus, then a second stimulus differing in exactly one
// attribute; the player must call which attribute changed.

import 'dart:math' as math;

import '../core/round_factory.dart';

/// One Audit/Delta presentation + question unit.
class AuditDeltaRound {
  final Stimulus before;
  final Stimulus after;
  final Attribute changedAttribute;

  const AuditDeltaRound({
    required this.before,
    required this.after,
    required this.changedAttribute,
  });

  /// Scores a change call: correct only for the attribute that
  /// actually differs between [before] and [after].
  bool isCorrectPick(Attribute picked) => picked == changedAttribute;

  /// Display values of the changed attribute before/after (feedback).
  String get beforeValue => before.valueFor(changedAttribute);
  String get afterValue => after.valueFor(changedAttribute);
}

/// Player-facing label for an attribute in the audit question grid.
String auditAttributeLabel(Attribute attribute) => switch (attribute) {
      Attribute.color => 'COLOUR',
      Attribute.shape => 'SHAPE',
      Attribute.direction => 'DIRECTION',
    };

/// Screen-reader label for an audit choice, mirroring
/// `choiceSemanticsLabel` (run_screen.dart) feedback wording.
String auditChoiceSemanticsLabel(
  Attribute attribute, {
  bool showCorrect = false,
  bool showWrong = false,
}) {
  final base = switch (attribute) {
    Attribute.color => 'Colour changed',
    Attribute.shape => 'Shape changed',
    Attribute.direction => 'Direction changed',
  };
  return [
    base,
    if (showCorrect) 'correct answer',
    if (showWrong) 'wrong answer',
  ].join(', ');
}

/// Builds a round whose after-stimulus differs from before in
/// exactly [AuditDeltaRound.changedAttribute] (and no other).
AuditDeltaRound generateAuditDeltaRound(math.Random rng) {
  final before = Stimulus(
    color: StimulusColor.values[rng.nextInt(StimulusColor.values.length)],
    shape: StimulusShape.values[rng.nextInt(StimulusShape.values.length)],
    direction: StimulusDirection
        .values[rng.nextInt(StimulusDirection.values.length)],
  );
  final changed = Attribute.values[rng.nextInt(Attribute.values.length)];
  final after = switch (changed) {
    Attribute.color => Stimulus(
        color: _differentValue(StimulusColor.values, before.color, rng),
        shape: before.shape,
        direction: before.direction,
      ),
    Attribute.shape => Stimulus(
        color: before.color,
        shape: _differentValue(StimulusShape.values, before.shape, rng),
        direction: before.direction,
      ),
    Attribute.direction => Stimulus(
        color: before.color,
        shape: before.shape,
        direction:
            _differentValue(StimulusDirection.values, before.direction, rng),
      ),
  };
  return AuditDeltaRound(
      before: before, after: after, changedAttribute: changed);
}

T _differentValue<T>(List<T> values, T current, math.Random rng) {
  var value = values[rng.nextInt(values.length)];
  while (value == current) {
    value = values[rng.nextInt(values.length)];
  }
  return value;
}
