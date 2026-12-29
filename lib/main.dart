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
  const MainShell({super.key, required this.controller});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  /// Phase 4: Hub-selected case mode (defaults to standard).
  CaseMode _caseMode = CaseMode.standard;

  Future<void> _startRun(
      {required CaseMode mode, required bool isCaseRun}) async {
    // Cohesive-instrument transition: Hub and Run share the same dark
    // canvas, so a short fade + 4% rise reads as one continuous
    // surface rather than a hard cut (and reverses smoothly on pop).
    // Results (debrief dialog / gift sheet) keep Material's built-in
    // fade/scale dialog transitions over this same canvas.
    final openRig = await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => RunScreen(
          controller: widget.controller,
          isCaseRun: isCaseRun,
          caseMode: mode,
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
    if (!mounted) return;
    setState(() {
      if (openRig == true) _index = 2;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack keeps every tab mounted, so off-screen tabs would
      // otherwise keep their tickers running (the Hub's repeating tunnel
      // animation is the only one). TickerMode per child mutes the
      // tickers of tabs that are not on screen: no frames are scheduled
      // while a static tab is shown, and the tunnel resumes mid-cycle
      // (its offset is wall-clock based) when the Hub returns.
      body: IndexedStack(
        index: _index,
        children: [
          TickerMode(
            enabled: _index == 0,
            child: HubScreen(
              controller: widget.controller,
              onStartRun: _startRun,
              caseMode: _caseMode,
              onCaseModeChanged: (mode) => setState(() => _caseMode = mode),
              onOpenRig: () => setState(() => _index = 2),
            ),
          ),
          TickerMode(
            enabled: _index == 1,
            child: DossierScreen(controller: widget.controller),
          ),
          TickerMode(
            enabled: _index == 2,
            child: RigScreen(controller: widget.controller),
          ),
        ],
      ),
      // No extra SafeArea here: Scaffold/NavigationBar already apply
      // the bottom inset — wrapping doubled it.
      bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BannerPlaceholder(isAdFree: widget.controller.state.isAdFree),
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
