// Perf regression: TunnelBackground is the only continuously animating
// surface in the app, so two guarantees are pinned here.
//
//  1. It paints behind its own RepaintBoundary. Without the boundary the
//     whole route (HUD, briefing, answer grid) is re-recorded every frame
//     while the background animates at 60fps.
//  2. Its tickers obey TickerMode, which MainShell now sets per tab. The
//     Hub keeps its tunnel controller repeating; IndexedStack keeps every
//     tab mounted, so an un-muted tunnel would keep scheduling frames while
//     the static Dossier/Rig tab is on screen.
//
// The muted-tab assertion reads the painter's offset instead of
// `hasScheduledFrame` so it depends only on observable animation state.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/theme/app_theme.dart';
import 'package:second_witness/widgets/tunnel_painter.dart';

Widget _host({required bool tickerEnabled}) => MaterialApp(
      home: Scaffold(
        body: TickerMode(
          enabled: tickerEnabled,
          child: TunnelBackground(
            state: TunnelState.idle,
            speedFactor: 0.2,
            theme: opticThemes.first,
          ),
        ),
      ),
    );

double _offset(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(TunnelBackground),
      matching: find.byType(CustomPaint),
    ),
  );
  return (paint.painter! as TunnelPainter).offset;
}

void main() {
  testWidgets('TunnelBackground paints behind its own RepaintBoundary',
      (tester) async {
    await tester.pumpWidget(_host(tickerEnabled: true));

    final boundary = find.descendant(
      of: find.byType(TunnelBackground),
      matching: find.byType(RepaintBoundary),
    );
    expect(boundary, findsOneWidget);

    final paint = tester.widget<CustomPaint>(
      find.descendant(of: boundary, matching: find.byType(CustomPaint)),
    );
    // Expensive and always changing: the raster cache should never try to
    // cache this layer.
    expect(paint.isComplex, isTrue);
    expect(paint.willChange, isTrue);
  });

  testWidgets('TunnelBackground advances only while its TickerMode is enabled',
      (tester) async {
    await tester.pumpWidget(_host(tickerEnabled: true));
    await tester.pump(const Duration(milliseconds: 16));

    final before = _offset(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_offset(tester), isNot(equals(before)),
        reason: 'on-screen tunnel must keep animating');

    // Same tree, ticker muted (what MainShell does for the Hub while the
    // Dossier or Rig tab is selected).
    await tester.pumpWidget(_host(tickerEnabled: false));
    await tester.pump(const Duration(milliseconds: 16));

    final frozen = _offset(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(_offset(tester), equals(frozen),
        reason: 'an off-screen tab must not keep animating');
  });
}
