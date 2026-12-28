import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/screens/dossier_screen.dart';
import 'package:second_witness/state/app_controller.dart';

class _FakeController extends AppController {
  int restoreCalls = 0;

  @override
  Future<void> restorePurchases() async {
    restoreCalls++;
  }
}

void main() {
  testWidgets('settings sheet toggles settings and restores purchases',
      (tester) async {
    final controller = _FakeController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showSettingsSheet(context, controller),
              child: const Text('OPEN SETTINGS'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN SETTINGS'));
    await tester.pumpAndSettle();

    expect(find.text('SETTINGS'), findsOneWidget);
    expect(find.text('SOUND FX'), findsOneWidget);
    expect(find.text('GAME MUSIC'), findsOneWidget);
    expect(controller.state.settings.vibration, isTrue);

    await tester.tap(find.widgetWithText(SwitchListTile, 'VIBRATION'));
    await tester.pumpAndSettle();
    expect(controller.state.settings.vibration, isFalse);

    await tester.ensureVisible(find.text('RESTORE PURCHASES'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RESTORE PURCHASES'));
    await tester.pumpAndSettle();
    expect(controller.restoreCalls, 1);
  });
}
