// Phase 3: flagged StimulusCard channels — border-state frame and
// hollow/filled cutout polarity (non-core, lib/widgets/stimulus_card.dart).
//
// Covers: safe legacy defaults (both channels off => no border layer,
// filled polarity, unchanged semantics label), each border state
// rendering under its flag, hollow polarity rendering, the polarity
// depth gate (filled below depth 10 even when enabled), deterministic
// resolution, zero-overflow at small sizes / large text scales, and
// RunScreen integration with explicit channel configs.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/stimulus_card.dart';

const _cyanTriangleLeft = Stimulus(
  color: StimulusColor.cyan,
  shape: StimulusShape.triangle,
  direction: StimulusDirection.left,
);

Finder _borderKey(StimulusBorderState state) =>
    find.byKey(ValueKey('stimulus-border-${state.name}'));

Finder _polarityKey(StimulusPolarity polarity) =>
    find.byKey(ValueKey('stimulus-polarity-${polarity.name}'));

Finder _anyBorderKey() => find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('stimulus-border-');
    });

Future<void> _pumpCard(
  WidgetTester tester,
  StimulusCard card, {
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: Center(child: card)),
    ),
  );
}

void main() {
  group('StimulusChannelConfig resolution', () {
    test('defaults are off: no border, filled polarity at any depth', () {
      const config = StimulusChannelConfig();
      expect(config.borderChannelEnabled, isFalse);
      expect(config.polarityChannelEnabled, isFalse);
      expect(config.polarityMinDepth, 10);

      const stimulus = Stimulus(
        color: StimulusColor.red,
        shape: StimulusShape.square,
        direction: StimulusDirection.left,
      );
      expect(config.borderStateFor(stimulus), StimulusBorderState.none);
      expect(config.polarityFor(stimulus, depth: 1),
          StimulusPolarity.filled);
      expect(config.polarityFor(stimulus, depth: 30),
          StimulusPolarity.filled);
      expect(config.audioPanFor(stimulus, depth: 30), 0.0);
    });

    test('border channel cycles solid, dashed and double-ring', () {
      const config = StimulusChannelConfig(borderChannelEnabled: true);
      Stimulus at(int colorIndex) => Stimulus(
            color: StimulusColor.values[colorIndex],
            shape: StimulusShape.square,
            direction: StimulusDirection.up,
          );
      final states = {
        config.borderStateFor(at(0)), // red
        config.borderStateFor(at(1)), // volt
        config.borderStateFor(at(2)), // cyan
      };
      expect(states, {
        StimulusBorderState.solid,
        StimulusBorderState.dashed,
        StimulusBorderState.doubleRing,
      });
      // Deterministic: same stimulus resolves identically.
      expect(config.borderStateFor(at(1)), StimulusBorderState.solid);
    });

    test('polarity is depth-gated, then mixes hollow and filled', () {
      const config = StimulusChannelConfig(polarityChannelEnabled: true);
      const hollow = Stimulus(
        color: StimulusColor.red, // index sum 0 (even)
        shape: StimulusShape.square,
        direction: StimulusDirection.left,
      );
      const filled = Stimulus(
        color: StimulusColor.volt, // index sum 1 (odd)
        shape: StimulusShape.square,
        direction: StimulusDirection.left,
      );
      // Below the gate the channel never fires, even when enabled.
      expect(config.polarityFor(hollow, depth: 9),
          StimulusPolarity.filled);
      expect(config.polarityFor(hollow, depth: 10),
          StimulusPolarity.hollow);
      expect(config.polarityFor(filled, depth: 10),
          StimulusPolarity.filled);
      expect(config.polarityFor(hollow, depth: 25),
          StimulusPolarity.hollow);
    });

    test('audio pan pairs with hollow polarity by direction only', () {
      const config = StimulusChannelConfig(polarityChannelEnabled: true);
      // Even index sums => hollow at depth >= 10.
      const left = Stimulus(
        color: StimulusColor.red,
        shape: StimulusShape.square,
        direction: StimulusDirection.left,
      );
      const right = Stimulus(
        color: StimulusColor.gold,
        shape: StimulusShape.square,
        direction: StimulusDirection.right,
      );
      const up = Stimulus(
        color: StimulusColor.cyan,
        shape: StimulusShape.square,
        direction: StimulusDirection.up,
      );
      const down = Stimulus(
        color: StimulusColor.volt,
        shape: StimulusShape.triangle,
        direction: StimulusDirection.down,
      );
      expect(config.audioPanFor(left, depth: 10), -0.45);
      expect(config.audioPanFor(right, depth: 10), 0.45);
      expect(config.audioPanFor(up, depth: 10), -0.15);
      expect(config.audioPanFor(down, depth: 10), 0.15);
      // Below the depth gate (or when filled) the pairing is silent.
      expect(config.audioPanFor(left, depth: 9), 0.0);
      const filled = Stimulus(
        color: StimulusColor.volt,
        shape: StimulusShape.square,
        direction: StimulusDirection.left,
      );
      expect(config.audioPanFor(filled, depth: 10), 0.0);
    });
  });

  group('StimulusCard rendering', () {
    testWidgets('defaults render the legacy card with no border layer',
        (tester) async {
      await _pumpCard(tester, const StimulusCard(stimulus: _cyanTriangleLeft));

      for (final state in StimulusBorderState.values) {
        expect(_borderKey(state), findsNothing, reason: state.name);
      }
      expect(_polarityKey(StimulusPolarity.filled), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.hollow), findsNothing);
      expect(
        find.bySemanticsLabel('CYAN TRIANGLE, arrow pointing LEFT'),
        findsOneWidget,
      );
      expect(find.text('←'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final state in [
      StimulusBorderState.solid,
      StimulusBorderState.dashed,
      StimulusBorderState.doubleRing,
    ]) {
      testWidgets('${state.label} border renders under its flag',
          (tester) async {
        await _pumpCard(
          tester,
          StimulusCard(
            stimulus: _cyanTriangleLeft,
            borderState: state,
          ),
        );

        expect(_borderKey(state), findsOneWidget);
        expect(_anyBorderKey(), findsOneWidget);
        expect(_polarityKey(StimulusPolarity.filled), findsOneWidget);
        expect(
          find.bySemanticsLabel(
              'CYAN TRIANGLE, arrow pointing LEFT, ${state.label} border'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('hollow polarity renders cutout with coloured arrow',
        (tester) async {
      await _pumpCard(
        tester,
        const StimulusCard(
          stimulus: _cyanTriangleLeft,
          polarity: StimulusPolarity.hollow,
        ),
      );

      expect(_polarityKey(StimulusPolarity.hollow), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.filled), findsNothing);
      expect(_anyBorderKey(), findsNothing);
      expect(
        find.bySemanticsLabel(
            'CYAN TRIANGLE, arrow pointing LEFT, hollow outline'),
        findsOneWidget,
      );
      expect(find.text('←'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('border and polarity channels compose cleanly',
        (tester) async {
      await _pumpCard(
        tester,
        const StimulusCard(
          stimulus: _cyanTriangleLeft,
          borderState: StimulusBorderState.dashed,
          polarity: StimulusPolarity.hollow,
        ),
      );

      expect(_borderKey(StimulusBorderState.dashed), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.hollow), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            'CYAN TRIANGLE, arrow pointing LEFT, dashed border, hollow outline'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('config-resolved states drive the card (depth gate)',
        (tester) async {
      const config = StimulusChannelConfig(
        borderChannelEnabled: true,
        polarityChannelEnabled: true,
      );
      const stimulus = Stimulus(
        color: StimulusColor.red,
        shape: StimulusShape.square,
        direction: StimulusDirection.left,
      );

      // Depth 9: border on, polarity still filled (gate not open).
      await _pumpCard(
        tester,
        StimulusCard(
          stimulus: stimulus,
          borderState: config.borderStateFor(stimulus),
          polarity: config.polarityFor(stimulus, depth: 9),
        ),
      );
      expect(_anyBorderKey(), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.filled), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.hollow), findsNothing);
      expect(tester.takeException(), isNull);

      // Depth 10: same stimulus now resolves hollow.
      await _pumpCard(
        tester,
        StimulusCard(
          stimulus: stimulus,
          borderState: config.borderStateFor(stimulus),
          polarity: config.polarityFor(stimulus, depth: 10),
        ),
      );
      expect(_polarityKey(StimulusPolarity.hollow), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no overflow at small size and large text scale',
        (tester) async {
      await _pumpCard(
        tester,
        const StimulusCard(
          stimulus: _cyanTriangleLeft,
          size: 110,
          borderState: StimulusBorderState.doubleRing,
          polarity: StimulusPolarity.hollow,
        ),
        textScale: 3.0,
      );

      expect(_borderKey(StimulusBorderState.doubleRing), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.hollow), findsOneWidget);
      // The frame keeps its exact legacy footprint at every size.
      final box = tester.getSize(find.byType(StimulusCard));
      expect(box.width, 110);
      expect(box.height, 110 * 0.72);
      expect(tester.takeException(), isNull);
    });
  });

  group('RunScreen integration', () {
    Future<void> pumpRun(
      WidgetTester tester,
      StimulusChannelConfig channels,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 800,
              width: 400,
              child: RunScreen(
                controller: AppController(),
                isCaseRun: false,
                stimulusChannels: channels,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(StimulusCard), findsOneWidget);
    }

    Future<void> drainRun(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('explicit disabled config keeps the legacy card',
        (tester) async {
      await pumpRun(tester, const StimulusChannelConfig());

      // Depth 1 memorize phase: no border layer, filled polarity.
      expect(_anyBorderKey(), findsNothing);
      expect(_polarityKey(StimulusPolarity.filled), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.hollow), findsNothing);
      expect(tester.takeException(), isNull);

      await drainRun(tester);
    });

    testWidgets('enabled config: border shows, polarity gated at depth 1',
        (tester) async {
      await pumpRun(
        tester,
        const StimulusChannelConfig(
          borderChannelEnabled: true,
          polarityChannelEnabled: true,
        ),
      );

      // Border channel is flag-only: exactly one ring renders.
      expect(_anyBorderKey(), findsOneWidget);
      // Polarity channel is depth-gated: depth 1 is always filled.
      expect(_polarityKey(StimulusPolarity.filled), findsOneWidget);
      expect(_polarityKey(StimulusPolarity.hollow), findsNothing);
      expect(tester.takeException(), isNull);

      await drainRun(tester);
    });
  });
}
