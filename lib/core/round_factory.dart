// Phase 1 core: builds every round from depth. Pure Dart.
// Docs: 01_SCREENS_AND_MODALS.md §1 (144 stimuli, depth bands, foil rule).

import 'dart:math' as math;

enum StimulusColor {
  red('RED', '#FF3B5C'),
  volt('VOLT', '#CCFF00'),
  cyan('CYAN', '#00E5FF'),
  gold('GOLD', '#FFB703'),
  violet('VIOLET', '#9D4EDD'),
  ice('ICE', '#E8F6FF');

  const StimulusColor(this.label, this.hex);
  final String label;
  final String hex;
}

enum StimulusShape {
  square('SQUARE'),
  circle('CIRCLE'),
  triangle('TRIANGLE'),
  diamond('DIAMOND'),
  hexagon('HEXAGON'),
  bar('BAR');

  const StimulusShape(this.label);
  final String label;
}

enum StimulusDirection {
  left('←', 'LEFT'),
  right('→', 'RIGHT'),
  up('↑', 'UP'),
  down('↓', 'DOWN');

  const StimulusDirection(this.arrow, this.label);
  final String arrow;
  final String label;
}

enum Attribute { color, shape, direction }

class Stimulus {
  final StimulusColor color;
  final StimulusShape shape;
  final StimulusDirection direction;

  const Stimulus({
    required this.color,
    required this.shape,
    required this.direction,
  });

  /// The display value of [attribute] on this stimulus (label / arrow).
  String valueFor(Attribute attribute) => switch (attribute) {
        Attribute.color => color.label,
        Attribute.shape => shape.label,
        Attribute.direction => direction.arrow,
      };

  /// All possible values for [attribute] (the foil pool).
  static List<String> valuesFor(Attribute attribute) => switch (attribute) {
        Attribute.color => StimulusColor.values.map((c) => c.label).toList(),
        Attribute.shape => StimulusShape.values.map((s) => s.label).toList(),
        Attribute.direction =>
          StimulusDirection.values.map((d) => d.arrow).toList(),
      };

  @override
  bool operator ==(Object other) =>
      other is Stimulus &&
      other.color == color &&
      other.shape == shape &&
      other.direction == direction;

  @override
  int get hashCode => Object.hash(color, shape, direction);

  @override
  String toString() => '${color.label} ${shape.label} ${direction.arrow}';
}

class Choice {
  final Attribute attribute;
  final String value; // label / arrow for the attribute
  const Choice(this.attribute, this.value);

  @override
  bool operator ==(Object other) =>
      other is Choice && other.attribute == attribute && other.value == value;

  @override
  int get hashCode => Object.hash(attribute, value);

  @override
  String toString() => value;
}

class Round {
  final int depth;
  final List<Stimulus> stimuli; // shown serially, in order
  final double memorizeSeconds; // PER stimulus
  final Attribute questionAttribute;
  final int targetIndex; // 0-based index into stimuli
  final List<Choice> choices; // shuffled
  final int correctIndex;

  const Round({
    required this.depth,
    required this.stimuli,
    required this.memorizeSeconds,
    required this.questionAttribute,
    required this.targetIndex,
    required this.choices,
    required this.correctIndex,
  });

  String get correctValue => stimuli[targetIndex].valueFor(questionAttribute);
  double get answerWindowSeconds => math.max(2.0, memorizeSeconds + 1.5);
}

class RoundFactory {
  const RoundFactory();

  static double baseExposureFor(int depth) {
    if (depth <= 5) return 2.00;
    if (depth <= 10) return 1.75;
    if (depth <= 25) return 1.50;
    return 1.25;
  }

  /// How many stimuli a depth shows: 1 / 1 / 2 / 3+ by band.
  static int cardCountFor(int depth) {
    if (depth <= 10) return 1;
    if (depth <= 25) return 2;
    return 3;
  }

  Round generate({
    required int depth,
    required double rankSpeedOffset,
    required math.Random rng,
  }) {
    assert(depth >= 1);
    final count = cardCountFor(depth);
    final stimuli = _distinctStimuli(count, rng);

    final Attribute attribute;
    if (depth >= 6 && depth <= 10) {
      attribute = Attribute.direction;
    } else if (depth >= 26) {
      // Only colour (6 values) and shape (6 values) can fill a 6-choice
      // grid. Direction has only 4 values, so it is never asked at
      // depth 26+ — otherwise 6 distinct choices would be impossible.
      attribute = rng.nextBool() ? Attribute.color : Attribute.shape;
    } else {
      attribute = Attribute.values[rng.nextInt(Attribute.values.length)];
    }
    final targetIndex = rng.nextInt(count);
    final correctValue = stimuli[targetIndex].valueFor(attribute);

    // Build choices foil-rule first (unshuffled), then shuffle.
    final unshuffled = <Choice>[Choice(attribute, correctValue)];
    if (count == 3) {
      // All 3 shown values, then 3 random foils (6 total).
      for (var i = 0; i < stimuli.length; i++) {
        if (i != targetIndex) {
          unshuffled.add(Choice(attribute, stimuli[i].valueFor(attribute)));
        }
      }
      final pool = Stimulus.valuesFor(attribute)
          .where((v) => !stimuli.any((s) => s.valueFor(attribute) == v))
          .toList();
      _shuffle(pool, rng);
      unshuffled.addAll(pool.take(3).map((v) => Choice(attribute, v)));
    } else if (count == 2) {
      // First foil: the OTHER shown card's value. Then random foils.
      final other = stimuli[1 - targetIndex].valueFor(attribute);
      unshuffled.add(Choice(attribute, other));
      final pool = Stimulus.valuesFor(attribute)
          .where((v) => v != correctValue && v != other)
          .toList();
      _shuffle(pool, rng);
      unshuffled.addAll(pool.take(2).map((v) => Choice(attribute, v)));
    } else {
      final pool = Stimulus.valuesFor(attribute)
          .where((v) => v != correctValue)
          .toList();
      _shuffle(pool, rng);
      unshuffled.addAll(pool.take(3).map((v) => Choice(attribute, v)));
    }

    final choices = List<Choice>.from(unshuffled);
    _shuffle(choices, rng);
    final correctIndex = choices.indexOf(Choice(attribute, correctValue));

    final memorize = math.max(
      0.90,
      baseExposureFor(depth) + rankSpeedOffset,
    );
    return Round(
      depth: depth,
      stimuli: stimuli,
      memorizeSeconds: memorize,
      questionAttribute: attribute,
      targetIndex: targetIndex,
      choices: choices,
      correctIndex: correctIndex,
    );
  }

  /// Stimuli with distinct colour, distinct shape AND distinct direction
  /// across the set (makes foil/sequence questions unambiguous).
  List<Stimulus> _distinctStimuli(int count, math.Random rng) {
    final colors = StimulusColor.values.toList()..shuffle(rng);
    final shapes = StimulusShape.values.toList()..shuffle(rng);
    final directions = StimulusDirection.values.toList()..shuffle(rng);
    return [
      for (var i = 0; i < count; i++)
        Stimulus(
          color: colors[i],
          shape: shapes[i],
          direction: directions[i],
        ),
    ];
  }

  static void _shuffle<T>(List<T> list, math.Random rng) {
    for (var i = list.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = list[i];
      list[i] = list[j];
      list[j] = tmp;
    }
  }
}
