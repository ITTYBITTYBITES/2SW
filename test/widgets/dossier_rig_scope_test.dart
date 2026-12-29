// Phase 3 regression: Dossier hierarchy (career stats + ACTIVE identity
// lead; the archetype lore card is explicitly cosmetic) and Rig scope
// labels (slot role, currency, ownership state, cosmetic tags).
//
// Surfaces are pinned: the Ahem test font renders ~1em-square glyphs,
// far wider than Roboto, so phone-width rows need headroom in tests
// (see docs/DRIFT_AUDIT.md "Test inventory & surface policy").

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/billing_service.dart';
import 'package:second_witness/core/roster_catalog.dart';
import 'package:second_witness/data/operatives.dart';
import 'package:second_witness/screens/dossier_screen.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/screens/rig_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/asset_resolver.dart';

class _TestController extends AppController {
  _TestController() {
    billingGateway = NoOpBillingGateway();
    adGateway = NoOpAdGateway();
  }
}

Future<void> _setSurface(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Widget _wrap(Widget child) => MaterialApp(home: child);

double _top(WidgetTester tester, Finder finder) =>
    tester.getTopLeft(finder).dy;

String _textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data ?? '';

void main() {
  group('Dossier hierarchy (Phase 3)', () {
    testWidgets('career stats and active identity lead the dossier',
        (tester) async {
      await _setSurface(tester, const Size(600, 1800));
      final controller = _TestController();
      await tester.pumpWidget(_wrap(DossierScreen(controller: controller)));
      await tester.pump();

      final stats = find.byKey(const ValueKey('dossier-career-stats'));
      final identity = find.byKey(const ValueKey('dossier-identity'));
      expect(stats, findsOneWidget);
      expect(identity, findsOneWidget);

      // The four headline career numbers.
      for (final label in ['BEST DEPTH', 'BEST STREAK', 'RUNS', 'ACCURACY']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }

      // Identity card: callsign, affinity, single EDIT trigger.
      expect(find.text('WITNESS_07'), findsOneWidget);
      expect(find.textContaining('AFFINITY:'), findsOneWidget);
      expect(find.text('EDIT'), findsOneWidget);
      expect(find.text('IDENTITY · ACTIVE PROFILE'), findsOneWidget);

      // Order: record -> identity -> seals -> mastery -> lore.
      expect(_top(tester, stats), lessThan(_top(tester, identity)));
      expect(
        _top(tester, identity),
        lessThan(_top(tester, find.text('COMMENDATION SEALS'))),
      );
      expect(
        _top(tester, identity),
        lessThan(_top(tester, find.text('OPERATIVE DOSSIER & LORE'))),
      );
      expect(
        _top(tester, find.text('COGNITIVE MASTERY')),
        lessThan(_top(tester, find.text('OPERATIVE DOSSIER & LORE'))),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('archetype lore card is flagged cosmetic and kept separate',
        (tester) async {
      await _setSurface(tester, const Size(600, 1800));
      final controller = _TestController();
      await tester.pumpWidget(_wrap(DossierScreen(controller: controller)));
      await tester.pump();

      // Lore badge + explicit "not an active modifier" note.
      expect(find.text('LORE'), findsOneWidget);
      expect(
        _textOf(tester, 'dossier-operative-scope'),
        contains('not an active stat modifier'),
      );
      expect(find.text('LORE PERK: BASELINE STABILITY +10%'), findsOneWidget);

      // Canonical roster name for the default avatar (op_01 = WITNESS).
      final op = OperativesCatalog.seeded.operatives.first;
      expect(find.text('${op.name} // ${op.callsign}'), findsOneWidget);

      // 3-slot loadout: role labels, cosmetic tag, ownership tags.
      expect(find.text('ACTIVE 3-SLOT LOADOUT'), findsOneWidget);
      expect(find.text('COSMETIC'), findsOneWidget);
      for (final role in ['OPTICS', 'RIG', 'FIELD TAG']) {
        expect(find.text(role), findsOneWidget, reason: role);
      }
      expect(find.text('EQUIPPED'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('classified logs spell out both unlock gates', (tester) async {
      await _setSurface(tester, const Size(600, 2000));
      final controller = _TestController();
      await tester.pumpWidget(_wrap(DossierScreen(controller: controller)));
      await tester.pump();

      final log = OperativesCatalog.seeded.operatives.first.logEntries.first;
      expect(find.text('DEPTH ${log.milestoneDepth}'), findsOneWidget);
      expect(find.text('${log.unlockCostBeans} BEANS'), findsOneWidget);
      expect(find.text('LOCKED'), findsWidgets);
      expect(find.text('Classified — declassify to read.'), findsWidgets);
      expect(
        _textOf(tester, 'dossier-log-gate-hint'),
        contains('DEPTH milestone'),
      );
      // Core stats are never mixed into the log gate row.
      expect(find.text('BEAN DELTA'), findsNothing);

      // Declassify stays wired: pay beans, the tile flips to DECLASSIFIED.
      controller.testState = controller.state.copyWith(coins: 1000);
      await tester.pump();
      await tester.ensureVisible(find.text('DECLASSIFY').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('DECLASSIFY').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(controller.isLogUnlocked(log.id), isTrue);
      expect(controller.state.coins, 1000 - log.unlockCostBeans);
      expect(find.text('DECLASSIFIED'), findsOneWidget);
      expect(find.text('Log declassified successfully!'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EDIT still opens the identity sheet', (tester) async {
      await _setSurface(tester, const Size(600, 1800));
      final controller = _TestController();
      await tester.pumpWidget(_wrap(DossierScreen(controller: controller)));
      await tester.pump();

      await tester.ensureVisible(find.text('EDIT'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EDIT'));
      await tester.pumpAndSettle();

      expect(find.text('OPERATIVE IDENTITY'), findsOneWidget);
      expect(find.text('CALLSIGN'), findsOneWidget);
      expect(find.text('AFFINITY (PACK WEIGHT ×2)'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('OPERATIVE IDENTITY'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  // Naming-drift guard (Phase 3): the canonical archetype names must
  // agree across protected core, the data catalogue, the asset picker
  // and the Hub flavour lines. The intentional core/data count gap is
  // pinned so it can only change deliberately (docs/DRIFT_AUDIT.md
  // "Roster parity drift").
  test('archetype naming agrees across core, data, assets and hub', () {
    final loreNames =
        OperativesCatalog.seeded.operatives.map((op) => op.name).toList();

    // Every operative set the protected core ships must exist in the
    // lore catalogue under the same name.
    for (final operative in RosterCatalog.starter.operatives) {
      expect(loreNames, contains(operative.name), reason: operative.id);
    }

    // Asset labels + Hub flavour lines share the lore catalogue names.
    for (final avatar in AssetResolver.selectableAvatars) {
      final profile = OperativesCatalog.profileFor(avatar.id);
      expect(profile, isNotNull, reason: avatar.id);
      expect(avatar.label, profile!.name, reason: avatar.id);
      expect(operativeFlavorLines.containsKey(avatar.id), isTrue,
          reason: avatar.id);
    }

    // Documented drift: core roster stops at four archetypes (no KINETIC
    // set), the lore catalogue and identity picker ship five.
    expect(RosterCatalog.starter.operatives.length, 4);
    expect(OperativesCatalog.seeded.operatives.length, 5);
    // VECTOR is canonical (core-defined), not leftover legacy drift.
    expect(loreNames, contains('VECTOR'));
  });

  group('Rig scope labels (Phase 3)', () {
    testWidgets('loadout rows show role, scope and Star Bean prices',
        (tester) async {
      await _setSurface(tester, const Size(600, 2400));
      final controller = _TestController();
      await tester.pumpWidget(_wrap(RigScreen(controller: controller)));
      await tester.pump();

      // Currency legend and cosmetic-scope note.
      expect(_textOf(tester, 'rig-currency-legend'), contains('DUST: forge'));
      expect(_textOf(tester, 'rig-gear-scope'), contains('Cosmetic loadout'));

      // One labelled row per slot; FIELD TAG never collapses to FIELDTAG.
      for (final label in ['SLOT: OPTICS', 'SLOT: RIG', 'SLOT: FIELD TAG']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('SLOT: FIELDTAG'), findsNothing);

      // Ownership state on the card itself.
      expect(find.text('EQUIPPED'), findsNWidgets(3));
      expect(find.text('LOCKED'), findsNWidgets(3));
      // Locked rows offer an explicit BUY (scoped by key: the Play
      // entitlement rows above also render a BUY button).
      for (final id in [
        'gear_optic_oracle_visor',
        'gear_rig_warden_rig',
        'gear_tag_geometry_violet',
      ]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('gear-action-$id')),
            matching: find.text('BUY'),
          ),
          findsOneWidget,
          reason: id,
        );
      }
      // Locked rows advertise the exact Star Bean price.
      expect(find.text('500'), findsOneWidget); // Oracle Visor
      expect(find.text('600'), findsOneWidget); // Warden Rig
      expect(find.text('750'), findsOneWidget); // Geometry Violet Shell

      // Every gear card is tagged cosmetic (set name included).
      expect(find.textContaining('COSMETIC · '), findsNWidgets(6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('buying locked gear stays wired', (tester) async {
      await _setSurface(tester, const Size(600, 2400));
      final controller = _TestController();
      controller.testState = controller.state.copyWith(coins: 2000);
      await tester.pumpWidget(_wrap(RigScreen(controller: controller)));
      await tester.pump();

      final buy = find.byKey(const ValueKey('gear-action-gear_optic_oracle_visor'));
      expect(controller.isGearUnlocked('gear_optic_oracle_visor'), isFalse);
      await tester.ensureVisible(buy);
      await tester.pumpAndSettle();
      await tester.tap(buy);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(controller.isGearUnlocked('gear_optic_oracle_visor'), isTrue);
      expect(controller.state.coins, 1500);
      expect(find.textContaining('Unlocked and equipped Oracle Visor'),
          findsOneWidget);
      // Buying equips: the previous active optic falls back to an
      // owned-but-unequipped row that offers EQUIP, not BUY.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('gear-action-gear_optic_tac_glasses')),
          matching: find.text('EQUIP'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('roster rows separate Star Beans, Dust and pack drops',
        (tester) async {
      await _setSurface(tester, const Size(600, 2400));
      final controller = _TestController();
      await tester.pumpWidget(_wrap(RigScreen(controller: controller)));
      await tester.pump();

      expect(_textOf(tester, 'rig-roster-scope'), contains('PACK DROP'));
      // Coin-shop outfit chips carry the bean price explicitly.
      // (The only coin-shop outfit reachable from a rendered operative
      // is Vector Chronos; `coin_frame_operative_02` is listed in the
      // core catalogue but owned by no operative's outfitIds — flagged
      // in docs/DRIFT_AUDIT.md as a core-side follow-up.)
      expect(find.textContaining('300 STAR BEANS'), findsOneWidget);
      // Pack-only pieces say so instead of a bare "PACK".
      expect(find.textContaining('PACK DROP ONLY'), findsWidgets);
      // Dust is the forge currency, never a gear price.
      expect(find.textContaining('DUST'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
