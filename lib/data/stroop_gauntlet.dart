// Phase 4c (non-core): Stroop Gauntlet round generation + scoring.
// Pure UI-layer logic over core StimulusColor values (read-only).
// Each round shows a colour WORD rendered in a conflicting INK
// colour; the player must override the word meaning and call the
// ink. Correct calls feed the shared _finishRun debrief tail with
// a Star Bean burst bonus (see AppController.finishRun bonusCoins).

import 'dart:math' as math;

import '../core/round_factory.dart';

/// One Stroop presentation + question unit.
class StroopRound {
  /// The word shown (meaning to override).
  final StimulusColor word;

  /// The ink colour rendered — the correct call.
  final StimulusColor ink;

  /// Four answer options (ink + word + two foils), shuffled.
  final List<StimulusColor> options;

  const StroopRound({
    required this.word,
    required this.ink,
    required this.options,
  });

  bool isCorrectPick(StimulusColor picked) => picked == ink;
}

/// Screen-reader label for a stroop choice, mirroring
/// `choiceSemanticsLabel` (run_screen.dart) feedback wording.
String stroopChoiceSemanticsLabel(
  StimulusColor color, {
  bool showCorrect = false,
  bool showWrong = false,
}) {
  return [
    '${color.label} ink',
    if (showCorrect) 'correct answer',
    if (showWrong) 'wrong answer',
  ].join(', ');
}

/// Builds a conflict round: word != ink always, options contain
/// both plus two distinct foils (shuffled with [rng]).
StroopRound generateStroopRound(math.Random rng) {
  final ink = StimulusColor.values[rng.nextInt(StimulusColor.values.length)];
  var word = StimulusColor.values[rng.nextInt(StimulusColor.values.length)];
  while (word == ink) {
    word = StimulusColor.values[rng.nextInt(StimulusColor.values.length)];
  }
  final foils = StimulusColor.values
      .where((c) => c != ink && c != word)
      .toList()
    ..shuffle(rng);
  final options = [ink, word, foils[0], foils[1]]..shuffle(rng);
  return StroopRound(word: word, ink: ink, options: options);
}
