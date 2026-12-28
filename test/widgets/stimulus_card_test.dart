import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/widgets/stimulus_card.dart';

void main() {
  testWidgets('StimulusCard exposes colour, shape and direction semantics',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StimulusCard(
            stimulus: Stimulus(
              color: StimulusColor.cyan,
              shape: StimulusShape.triangle,
              direction: StimulusDirection.left,
            ),
          ),
        ),
      ),
    );

    expect(
      find.bySemanticsLabel('CYAN TRIANGLE, arrow pointing LEFT'),
      findsOneWidget,
    );
  });

  testWidgets('choiceSemanticsLabel describes attribute and feedback state',
      (tester) async {
    expect(
      choiceSemanticsLabel(const Choice(Attribute.color, 'RED')),
      'Colour RED',
    );
    expect(
      choiceSemanticsLabel(const Choice(Attribute.shape, 'CIRCLE'),
          showWrong: true),
      'Shape CIRCLE, wrong answer',
    );
    expect(
      choiceSemanticsLabel(const Choice(Attribute.direction, '←'),
          showCorrect: true),
      'Direction pointing LEFT, correct answer',
    );
  });
}
