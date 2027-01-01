// Phase 2: Flutter UI shell. No AdMob / Play Billing SDK calls.
// Bottom nav: HUB · DOSSIER · RIG. Active Run is a full-screen
// takeover pushed on top of the shell.

import 'package:flutter/material.dart';

import 'data/case_mode.dart';
import 'screens/boot_sequence_screen.dart';
import 'screens/dossier_screen.dart';
import 'screens/hub_screen.dart';
import 'screens/rig_screen.dart';
import 'screens/run_screen.dart';
import 'services/crashlytics_service.dart';
import 'state/app_controller.dart';
import 'theme/app_theme.dart';

import 'widgets/ui_helpers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashlyticsService.initialize();
  final controller = AppController();
  await controller.load();
  runApp(SecondWitnessApp(controller: controller));
}

class SecondWitnessApp extends StatelessWidget {
  final AppController controller;
  const SecondWitnessApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'The 2-Second Witness',
      theme: AppTheme.dark,
      home: BootSequenceScreen(controller: controller),
    );
  }
}

class MainShell extends StatefulWidget {
  final AppController controller;

  /// Configurable sprint round counts forwarded to [RunScreen] (default:
  /// 10-round Sprint; clamped to 1..[maxSprintRoundCount] in [RunScreen]).
  final int auditRoundCount;
  final int stroopRoundCount;
  final int deadDropRoundCount;

  const MainShell({
    super.key,
    required this.controller,
    this.auditRoundCount = defaultSprintRoundCount,
    this.stroopRoundCount = defaultSprintRoundCount,
    this.deadDropRoundCount = defaultSprintRoundCount,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  /// Phase 4: Hub-selected case mode (defaults to standard).
  CaseMode _caseMode = CaseMode.standard;

  /// In-flight guard (H-04): prevents rapid double-taps on ENTER or the
  /// Daily Case card from pushing duplicate RunScreen routes onto the stack.
  bool _runInFlight = false;

  Future<void> _startRun(
      {required CaseMode mode, required bool isCaseRun}) async {
    if (_runInFlight) return;
    if (mode == CaseMode.dailyCase && !widget.controller.dailyAvailable) {
      return;
    }
    _runInFlight = true;
    final bool? openRig;
    try {
      // Cohesive-instrument transition: Hub and Run share the same dark
      // canvas, so a short fade + 4% rise reads as one continuous
      // surface rather than a hard cut (and reverses smoothly on pop).
      // Results (debrief dialog / gift sheet) keep Material's built-in
      // fade/scale dialog transitions over this same canvas.
      openRig = await Navigator.of(context).push<bool>(
        PageRouteBuilder<bool>(
          transitionDuration: const Duration(milliseconds: 260),
          reverseTransitionDuration: const Duration(milliseconds: 200),
          pageBuilder: (_, __, ___) => RunScreen(
            controller: widget.controller,
            isCaseRun: isCaseRun,
            caseMode: mode,
            auditRoundCount: widget.auditRoundCount,
            stroopRoundCount: widget.stroopRoundCount,
            deadDropRoundCount: widget.deadDropRoundCount,
          ),
          transitionsBuilder: (_, animation, __, child) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.04),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
              child: child,
            ),
          ),
        ),
      );
    } finally {
      _runInFlight = false;
    }
    if (!mounted) return;
    setState(() {
      if (openRig == true) _index = 2;
    });
  }

  @override
  Widget build(BuildContext context) {
    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    return Scaffold(
      // IndexedStack keeps every tab mounted, so off-screen tabs would
      // otherwise keep their tickers running (the Hub's repeating tunnel
      // animation is the only one). TickerMode per child mutes the
      // tickers of tabs that are not on screen or while another route
      // covers this shell: no frames are scheduled while covered or on a
      // static tab, and the tunnel resumes mid-cycle (its offset is
      // wall-clock based) when the Hub returns.
      body: IndexedStack(
        index: _index,
        children: [
          TickerMode(
            enabled: routeIsCurrent && _index == 0,
            child: HubScreen(
              controller: widget.controller,
              onStartRun: _startRun,
              caseMode: _caseMode,
              onCaseModeChanged: (mode) => setState(() => _caseMode = mode),
              onOpenRig: () => setState(() => _index = 2),
            ),
          ),
          TickerMode(
            enabled: routeIsCurrent && _index == 1,
            child: DossierScreen(controller: widget.controller),
          ),
          TickerMode(
            enabled: routeIsCurrent && _index == 2,
            child: RigScreen(controller: widget.controller),
          ),
        ],
      ),
      // No extra SafeArea here: Scaffold/NavigationBar already apply
      // the bottom inset — wrapping doubled it.
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // M-06: React immediately to AppController entitlement changes
          // (remove_ads / directors_access) without requiring a tab switch,
          // and scope the banner strictly to the idle Hub tab (_index == 0).
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) => BannerPlaceholder(
              isAdFree: widget.controller.state.isAdFree,
              isIdleHubScreen: _index == 0,
            ),
          ),
          NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (index) => setState(() => _index = index),
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.hub), label: 'HUB'),
                NavigationDestination(
                    icon: Icon(Icons.folder_open), label: 'DOSSIER'),
                // Tune icon, not the settings gear: RIG is the loadout
                // shop, and the gear glyph already means Settings.
                NavigationDestination(
                    icon: Icon(Icons.tune), label: 'RIG'),
              ],
            ),
          ],
        ),
    );
  }
}
