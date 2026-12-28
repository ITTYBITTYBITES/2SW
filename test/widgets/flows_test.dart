import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/screens/rig_screen.dart';
import 'package:second_witness/screens/run_modals.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/gift_sheet.dart';

/// Crate claim that lands a punchcard completion (+200 coins).
class _FakeCrateController extends AppController {
  GameState _fakeState = const GameState();

  @override
  GameState get state => _fakeState;

  @override
  Future<bool> claimCrate() async {
    _fakeState = _fakeState.copyWith(coins: _fakeState.coins + 200);
    return true;
  }
}

/// Trial that lands a punchcard completion (+200 coins).
class _FakeTrialController extends AppController {
  @override
  Future<(bool, int)> grantTrial(String themeId) async => (true, 200);
}

Future<void> _pumpExitHarness(
  WidgetTester tester,
  void Function(bool) onResult,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              final confirmed = await showExitConfirmDialog(
                context,
                depth: 12,
                shieldsLost: 2,
              );
              onResult(confirmed);
            },
            child: const Text('EXIT'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('exit confirm dialog: STAY declines', (tester) async {
    bool? result;
    await _pumpExitHarness(tester, (v) => result = v);

    await tester.tap(find.text('EXIT'));
    await tester.pumpAndSettle();
    expect(find.text('ABANDON RUN?'), findsOneWidget);
    expect(find.textContaining('depth 12'), findsOneWidget);

    await tester.tap(find.text('STAY'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  testWidgets('exit confirm dialog: ABANDON RUN confirms', (tester) async {
    bool? result;
    await _pumpExitHarness(tester, (v) => result = v);

    await tester.tap(find.text('EXIT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ABANDON RUN'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('claimDailyCrate returns coin delta shown on the gift sheet',
      (tester) async {
    final controller = _FakeCrateController();
    final (earned, coins) = await claimDailyCrate(controller);
    expect(earned, isTrue);
    expect(coins, 200);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                await showGiftSheet(
                  context,
                  GiftSheetData(
                    title: 'REWARD CRATE CLAIMED',
                    coinsEarned: coins,
                  ),
                );
              },
              child: const Text('CLAIM'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('CLAIM'));
    await tester.pumpAndSettle();
    expect(find.text('+200 STAR BEANS'), findsOneWidget);
  });

  testWidgets('grantTrialMessage surfaces punchcard coins', (tester) async {
    final message = await grantTrialMessage(
      _FakeTrialController(),
      'solaris',
      'Solaris',
    );
    expect(message, contains('24h trial unlocked for Solaris!'));
    expect(message, contains('Punchcard complete — +200 star beans!'));
  });
}
