import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';

void main() {
  testWidgets('active-run header renders CASE # once without duplicating CASE',
      (tester) async {
    final controller = AppController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 800,
            width: 400,
            child: RunScreen(
              controller: controller,
              isCaseRun: true,
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('CASE #'), findsOneWidget);
    expect(find.textContaining('CASE CASE #'), findsNothing);

    // Unmount and drain remaining timer
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
