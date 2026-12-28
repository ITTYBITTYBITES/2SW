// Phase 3: Optical Calibration Sponsor Screen & Corridor Telemetry Loading Screen.
// Shared dark canvas #090B0E, zero flash, 2.8s sponsor phase + 1.35s telemetry load floor.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../main.dart';
import '../widgets/asset_resolver.dart';

const String kPrivacyPolicyUrl = 'https://nocharge.net/privacy/twosecondwitness/';
const String kTermsConditionsUrl = 'https://nocharge.net/terms/twosecondwitness/';

class BootSequenceScreen extends StatefulWidget {
  final AppController controller;
  const BootSequenceScreen({super.key, required this.controller});

  @override
  State<BootSequenceScreen> createState() => _BootSequenceScreenState();
}

class _BootSequenceScreenState extends State<BootSequenceScreen>
    with TickerProviderStateMixin {
  bool _isSponsorPhase = true;
  bool _canSkipSponsor = false;
  bool _isLoadingPhase = false;
  double _loadProgress = 0.0;
  String _subsystemLabel = 'AUDIO BUS';

  late final AnimationController _sponsorController;
  late final Animation<double> _sponsorOpacity;
  late final Animation<double> _sponsorScale;

  Timer? _skipTimer;
  Timer? _autoAdvanceTimer;
  Timer? _subsystemTimer;

  @override
  void initState() {
    super.initState();
    _sponsorController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _sponsorOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _sponsorController, curve: Curves.easeOutCubic),
    );
    _sponsorScale = Tween<double>(begin: 0.96, end: 1.0).animate(
      CurvedAnimation(parent: _sponsorController, curve: Curves.easeOutCubic),
    );

    _sponsorController.forward();

    // Allow skip after 0.8s, complete sponsor at 2.8s total
    _skipTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _canSkipSponsor = true);
    });

    _autoAdvanceTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted && _isSponsorPhase) {
        _transitionToLoadingOrMain();
      }
    });
  }

  Future<void> _openLegalUrl(BuildContext dialogContext, String rawUrl) async {
    final uri = Uri.parse(rawUrl);
    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && dialogContext.mounted) {
      ScaffoldMessenger.of(dialogContext).showSnackBar(
        SnackBar(content: Text('Could not open link: $rawUrl')),
      );
    }
  }

  bool _transitionInProgress = false;

  void _transitionToLoadingOrMain() async {
    if (_transitionInProgress) return;
    _transitionInProgress = true;
    _skipTimer?.cancel();
    _autoAdvanceTimer?.cancel();
    // Check consent gate (hasSeenTraining / terms accepted)
    if (!widget.controller.state.hasSeenTraining) {
      final accepted = await _showConsentDialog();
      if (!accepted) {
        // Declined (or dismissed): do NOT persist consent, do NOT
        // advance. Reset so a later tap can re-offer the dialog.
        _transitionInProgress = false;
        return;
      }
      // Persist only on explicit ACCEPT.
      await widget.controller.markTrainingSeen();
    }

    if (!mounted) return;
    setState(() {
      _isSponsorPhase = false;
      _isLoadingPhase = true;
    });

    // Subsystem label rotator
    const subs = ['AUDIO BUS', 'RIG CACHE', 'HUB STATE', 'QUANTUM SYNC'];
    var subIdx = 0;
    _subsystemTimer = Timer.periodic(const Duration(milliseconds: 350), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        subIdx = (subIdx + 1) % subs.length;
        _subsystemLabel = subs[subIdx];
      });
    });

    // 1.35s min floor + hub preload
    final stopwatch = Stopwatch()..start();
    while (_loadProgress < 1.0 && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!mounted) break;
      final elapsed = stopwatch.elapsedMilliseconds;
      setState(() {
        _loadProgress = (elapsed / 1350).clamp(0.0, 1.0);
      });
    }
    _subsystemTimer?.cancel();

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        pageBuilder: (_, __, ___) => MainShell(controller: widget.controller),
        transitionsBuilder: (_, animation, __, child) => FadeTransition(
          opacity: animation,
          child: child,
        ),
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  Future<bool> _showConsentDialog() async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        // Back button / predictive-back must not dismiss consent as
        // an implicit accept.
        canPop: false,
        child: AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('OPTICAL CONSENT & TELEMETRY'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'By entering the tactical network, you consent to encrypted telemetry, '
                  'crash reporting, and witness verification standards.',
            ),
            const SizedBox(height: AppSpacing.s12),
            Wrap(
              spacing: AppSpacing.s12,
              runSpacing: AppSpacing.s4,
              children: [
                TextButton.icon(
                  onPressed: () =>
                      _openLegalUrl(dialogContext, kPrivacyPolicyUrl),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Privacy Policy'),
                ),
                TextButton.icon(
                  onPressed: () =>
                      _openLegalUrl(dialogContext, kTermsConditionsUrl),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Terms & Conditions'),
                ),
              ],
            ),
          ],
        ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('DECLINE'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('ACCEPT & PROCEED'),
            ),
          ],
        ),
      ),
    );
    // Null (dismissed by any route) is NOT consent.
    return accepted ?? false;
  }

  @override
  void dispose() {
    _skipTimer?.cancel();
    _autoAdvanceTimer?.cancel();
    _subsystemTimer?.cancel();
    _sponsorController.dispose();
    super.dispose();
  }

  void _onTap() {
    if (_isSponsorPhase && _canSkipSponsor) {
      _transitionToLoadingOrMain();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        child: Stack(
          children: [
            // Vignette & Corner registration ticks
            Positioned.fill(
              child: CustomPaint(
                painter: _VignetteAndTicksPainter(),
              ),
            ),
            SafeArea(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: _isSponsorPhase
                    ? _buildSponsorScreen()
                    : _isLoadingPhase
                    ? _buildLoadingScreen()
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSponsorScreen() {
    return Padding(
      key: const ValueKey('sponsor'),
      padding: const EdgeInsets.all(AppSpacing.s24),
      child: FadeTransition(
        opacity: _sponsorOpacity,
        child: ScaleTransition(
          scale: _sponsorScale,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Top bar telemetry
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('SYS // 02S-WITNESS',
                      style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                          color: AppColors.textSecondary)),
                  Text('CH-01',
                      style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                          color: AppColors.textSecondary)),
                ],
              ),
              // Center lockup
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: Divider(color: AppColors.hairline, height: 1)),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.s16),
                        child: Image.asset(
                          'assets/branding/icon_play_512.png',
                          width: 96,
                          height: 96,
                          errorBuilder: (_, error, __) {
                            AssetResolver.logLoadError(
                              'assets/branding/icon_play_512.png',
                              error,
                            );
                            return Container(
                              width: 96,
                              height: 96,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: AppColors.volt, width: 2),
                              ),
                              alignment: Alignment.center,
                              child: Text('2S',
                                  style: TextStyle(
                                      fontSize: 32,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.volt)),
                            );
                          },
                        ),
                      ),
                      Expanded(
                          child: Divider(color: AppColors.hairline, height: 1)),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s16),
                  Text(
                    'AN ITTYBITTYBITES EXPERIENCE',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 3.0,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
              // Bottom footer progress
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'TACTICAL STIMULUS CALIBRATION // 2.0s',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.volt,
                          ),
                        ),
                      ),
                      if (_canSkipSponsor) ...[
                        const SizedBox(width: AppSpacing.s8),
                        Text(
                          'TAP TO SKIP ▶',
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 11, color: AppColors.textSecondary),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 2800),
                      builder: (context, value, _) => LinearProgressIndicator(
                        value: value,
                        minHeight: 2,
                        backgroundColor: AppColors.surface,
                        color: AppColors.volt,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingScreen() {
    return Padding(
      key: const ValueKey('loading'),
      padding: const EdgeInsets.all(AppSpacing.s24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Spacer(),
          // Centerpiece reticle
          SizedBox(
            width: 96,
            height: 96,
            child: Stack(
              alignment: Alignment.center,
              children: [
                RotationTransition(
                  turns: const AlwaysStoppedAnimation(0.25),
                  child: Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.cyan.withValues(alpha: 0.4),
                        width: 1.5,
                        strokeAlign: BorderSide.strokeAlignCenter,
                      ),
                    ),
                  ),
                ),
                Image.asset(
                  'assets/modals/crate_reward.png',
                  width: 56,
                  height: 56,
                  errorBuilder: (_, error, __) {
                    AssetResolver.logLoadError(
                      'assets/modals/crate_reward.png',
                      error,
                    );
                    return Icon(
                      Icons.lens_outlined,
                      color: AppColors.cyan,
                      size: 48,
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s32),
          Text(
            'SYNCHRONIZING CORRIDOR NODES...',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 2.0,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.s8),
          Text(
            '[_SUB: $_subsystemLabel]',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: AppColors.volt,
            ),
          ),
          const Spacer(),
          // Inset segmented progress gauge
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: _loadProgress,
                  minHeight: 2,
                  backgroundColor: AppColors.surface,
                  color: AppColors.cyan,
                ),
              ),
              const SizedBox(height: AppSpacing.s8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('INIT FLOOR',
                      style: Theme.of(context).textTheme.labelLarge),
                  Text('${(_loadProgress * 100).round()}%',
                      style: Theme.of(context).textTheme.labelLarge),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _VignetteAndTicksPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // 1px low-opacity corner registration ticks
    final tickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    const len = 12.0;
    const pad = 12.0;

    // Top-left
    canvas.drawLine(
        const Offset(pad, pad), const Offset(pad + len, pad), tickPaint);
    canvas.drawLine(
        const Offset(pad, pad), const Offset(pad, pad + len), tickPaint);

    // Top-right
    canvas.drawLine(Offset(size.width - pad, pad),
        Offset(size.width - pad - len, pad), tickPaint);
    canvas.drawLine(Offset(size.width - pad, pad),
        Offset(size.width - pad, pad + len), tickPaint);

    // Bottom-left
    canvas.drawLine(Offset(pad, size.height - pad),
        Offset(pad + len, size.height - pad), tickPaint);
    canvas.drawLine(Offset(pad, size.height - pad),
        Offset(pad, size.height - pad - len), tickPaint);

    // Bottom-right
    canvas.drawLine(Offset(size.width - pad, size.height - pad),
        Offset(size.width - pad - len, size.height - pad), tickPaint);
    canvas.drawLine(Offset(size.width - pad, size.height - pad),
        Offset(size.width - pad, size.height - pad - len), tickPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
