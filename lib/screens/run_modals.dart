// Phase 2: Breach Repair + Replay/Debrief modals (docs/01 §4, §6).
// No AdMob / Billing SDK calls — rewarded surfaces go through the
// AdGateway (NoOp in Phase 2) and the pure rewardedOffer gate.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/ad_service.dart';
import '../core/run_engine.dart';
import '../services/analytics_service.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';

/// Breach Repair (1-time per run at 0 shields).
/// Returns true only when the run should continue (Director free tap,
/// or a rewarded ad earned through the gateway).
Future<bool> showBreachRepair(
  BuildContext context, {
  required AppController controller,
}) async {
  final directors = controller.state.directorsAccess;
  var inFlight = false;
  var resolved = false;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final busy = inFlight || resolved;
        return AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('SIGNAL LOST'),
          content: const Text('Your witness feed is down. Repair one shield '
              'to continue at this depth?'),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      if (inFlight || resolved) return;
                      resolved = true;
                      setDialogState(() {});
                      Navigator.of(dialogContext).pop(false);
                    },
              child: const Text('END RUN'),
            ),
            FilledButton(
              // Web has no rewarded ads: disable instead of offering a
              // repair that can never succeed (END RUN remains available).
              onPressed: (!directors && kIsWeb) || busy
                  ? null
                  : directors
                      ? () {
                          if (inFlight || resolved) return;
                          resolved = true;
                          setDialogState(() {});
                          Navigator.of(dialogContext).pop(true);
                        }
                      : () async {
                          if (inFlight || resolved) return;
                          inFlight = true;
                          setDialogState(() {});
                          var earned = false;
                          try {
                            // Phase 2: NoOp gateway returns false, so the
                            // modal stays open and the player chooses END RUN.
                            // C-03: Resolves only after the ad dismisses.
                            earned = await controller.withBgmDuckedForAd(
                              () => controller.adGateway
                                  .showRewarded(RewardedSurface.breach),
                            );
                          } catch (e) {
                            debugPrint(
                                '[showBreachRepair] rewarded ad error: $e');
                            earned = false;
                          } finally {
                            inFlight = false;
                            if (!earned && dialogContext.mounted) {
                              setDialogState(() {});
                            }
                          }
                          if (!dialogContext.mounted) return;
                          if (earned) {
                            resolved = true;
                            setDialogState(() {});
                            AnalyticsService.logRewardedEarned('breach');
                            Navigator.of(dialogContext).pop(true);
                          } else {
                            ScaffoldMessenger.of(dialogContext).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Ad unavailable. End run or try again.'),
                              ),
                            );
                          }
                        },
              child: Text(
                directors
                    ? 'CONTINUE — FREE'
                    : (kIsWeb
                        ? 'REPAIR ON ANDROID APP'
                        : 'WATCH TO REPAIR'),
              ),
            ),
          ],
        );
      },
    ),
  );
  return result ?? false;
}

/// Replay / Debrief. Returns the action taken after dismissal —
/// the caller then runs the post-dismiss interstitial gate hook
/// (docs/01 §7) and, if earned, the gift sheet.
enum DebriefAction { runAgain, backToTunnel }

Future<DebriefAction> showDebrief(
  BuildContext context, {
  required AppController controller,
  required RunResult result,
  required int runMultiplier,
  required bool isCaseRun,

  /// ONE actionable callout from the just-finished run (fastest split /
  /// most-missed attribute), tracked locally by RunScreen.
  String? callout,

  /// Mode framing for the finished run (e.g. "AUDIT Δ"), shown with a
  /// single crisp line before the next-action buttons so the debrief
  /// reads as mode-aware without replacing the shared shell.
  String? modeLabel,
  String? modeFraming,

  /// Invoked when the player completes a rewarded Double-XP ad in this
  /// modal so the caller never chains a post-run interstitial after it.
  VoidCallback? onRewardedAdShown,

  /// Invoked when the player takes ANY Double-XP flow (rewarded ad or
  /// Director's Access free tap) so `_postRunAdGate` never chains a
  /// post-run interstitial after it (C-04).
  VoidCallback? onDoubleXpFlow,

  /// Optional mode-specific label & value for the top debrief row (M-04).
  /// Defaults to `('DEPTH', '${result.maxDepth}')` for Standard/Daily runs;
  /// UI-layer sprint modes pass `('ROUNDS', ...)` or `('SEQUENCES', ...)`
  /// so sprint sessions never display misleading tunnel depth.
  String? primaryMetricLabel,
  String? primaryMetricValue,
}) async {
  final offer = rewardedOffer(
    surface: RewardedSurface.doubleXp,
    directorsAccess: controller.state.directorsAccess,
    runMultiplier: runMultiplier,
    isWeb: kIsWeb,
  );
  // F8: final alias so the null check below promotes cleanly
  // (removes the unnecessary non-null assertion diagnostic).
  final calloutText = callout;
  final modeLabelText = modeLabel;
  final modeFramingText = modeFraming;
  var inFlight = false;
  var resolved = false;
  var doubleXpApplied = false;
  final action = await showDialog<DebriefAction>(
    context: context,
    barrierDismissible: false,
    builder: (_) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final busy = inFlight || resolved;
        return AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('DEBRIEF — RUN COMPLETE'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _DebriefRow(
                primaryMetricLabel ?? 'DEPTH',
                primaryMetricValue ?? '${result.maxDepth}',
              ),
              _DebriefRow('DISTANCE', '${result.distance} m'),
              _DebriefRow(
                'ACCURACY',
                '${result.shown == 0 ? 0 : (result.correct * 100 ~/ result.shown)}%  (${result.correct} / ${result.shown})',
              ),
              _DebriefRow('BEST STREAK', '${result.bestStreak}'),
              _DebriefRow('XP EARNED', '+${result.xpEarned} XP'),
              if (isCaseRun)
                _DebriefRow('CASE',
                    result.caseCleared ? '✓ CLEARED' : '✗ NOT CLEARED'),
              if (calloutText != null) ...[
                const SizedBox(height: AppSpacing.s8),
                Text(
                  calloutText,
                  style: TextStyle(
                    color: AppColors.gold,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (modeFramingText != null) ...[
                const SizedBox(height: AppSpacing.s12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s8,
                    vertical: AppSpacing.s8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.canvas,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (modeLabelText != null)
                        Text(
                          modeLabelText,
                          key: const ValueKey('debrief-mode-label'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(dialogContext)
                              .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                          style: Theme.of(dialogContext)
                              .textTheme
                              .labelLarge
                              ?.copyWith(color: AppColors.volt),
                        ),
                      if (modeLabelText != null)
                        const SizedBox(height: AppSpacing.s4),
                      Text(
                        modeFramingText,
                        key: const ValueKey('debrief-mode-framing'),
                        textScaler: MediaQuery.textScalerOf(dialogContext)
                            .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            if (offer.show && offer.freeTap)
              TextButton(
                onPressed: busy || doubleXpApplied
                    ? null
                    : () async {
                        if (inFlight || resolved || doubleXpApplied) return;
                        inFlight = true;
                        setDialogState(() {});
                        var punchCoins = 0;
                        var applied = false;
                        try {
                          punchCoins =
                              await controller.applyDoubleXp(result.xpEarned);
                          applied = true;
                          doubleXpApplied = true;
                          onDoubleXpFlow?.call();
                        } finally {
                          inFlight = false;
                          if (!applied && dialogContext.mounted) {
                            setDialogState(() {});
                          }
                        }
                        if (!dialogContext.mounted) return;
                        resolved = true;
                        setDialogState(() {});
                        if (punchCoins > 0) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Punchcard complete — +$punchCoins star beans!'),
                            ),
                          );
                        }
                        Navigator.of(dialogContext)
                            .pop(DebriefAction.runAgain);
                      },
                child: const Text('DOUBLE XP — FREE'),
              ),
            if (offer.show && !offer.freeTap)
              TextButton(
                onPressed: busy || doubleXpApplied
                    ? null
                    : () async {
                        if (inFlight || resolved || doubleXpApplied) return;
                        inFlight = true;
                        setDialogState(() {});
                        var earned = false;
                        var punchCoins = 0;
                        var applied = false;
                        try {
                          // C-03: Resolves only after the ad dismisses so BGM
                          // stays ducked and replay/gift sheets never open
                          // underneath an active end-card.
                          earned = await controller.withBgmDuckedForAd(
                            () => controller.adGateway
                                .showRewarded(RewardedSurface.doubleXp),
                          );
                          if (!dialogContext.mounted) return;
                          if (earned) {
                            onRewardedAdShown?.call();
                            onDoubleXpFlow?.call();
                            AnalyticsService.logRewardedEarned('double_xp');
                            punchCoins = await controller
                                .applyDoubleXp(result.xpEarned);
                            applied = true;
                            doubleXpApplied = true;
                          }
                        } catch (e) {
                          debugPrint('[showDebrief] rewarded ad error: $e');
                          earned = false;
                        } finally {
                          inFlight = false;
                          if (!applied && dialogContext.mounted) {
                            setDialogState(() {});
                          }
                        }
                        if (!dialogContext.mounted) return;
                        if (earned) {
                          resolved = true;
                          setDialogState(() {});
                          if (punchCoins > 0) {
                            ScaffoldMessenger.of(dialogContext).showSnackBar(
                              SnackBar(
                                content: Text(
                                    'Punchcard complete — +$punchCoins star beans!'),
                              ),
                            );
                          }
                          Navigator.of(dialogContext)
                              .pop(DebriefAction.runAgain);
                        } else {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            const SnackBar(
                                content: Text('Double-XP ad unavailable.')),
                          );
                        }
                      },
                child: const Text('WATCH TO DOUBLE XP'),
              ),
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      if (inFlight || resolved) return;
                      resolved = true;
                      setDialogState(() {});
                      Navigator.of(dialogContext)
                          .pop(DebriefAction.backToTunnel);
                    },
              child: const Text('BACK TO TUNNEL'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () {
                      if (inFlight || resolved) return;
                      resolved = true;
                      setDialogState(() {});
                      Navigator.of(dialogContext).pop(DebriefAction.runAgain);
                    },
              child: const Text('RUN AGAIN'),
            ),
          ],
        );
      },
    ),
  );
  return action ?? DebriefAction.backToTunnel;
}

/// Exit-confirm dialog (docs/01 §3): shown before abandoning a
/// progressed run that has already lost shields. Returns true only
/// when the player confirms abandoning the run.
Future<bool> showExitConfirmDialog(
  BuildContext context, {
  required int depth,
  required int shieldsLost,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('ABANDON RUN?'),
      content: Text(
        'You are at depth $depth and have lost '
        '$shieldsLost shield${shieldsLost == 1 ? '' : 's'}. '
        'Exiting ends the run now (stats are banked).',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('STAY'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('ABANDON RUN'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

class _DebriefRow extends StatelessWidget {
  final String label;
  final String value;
  const _DebriefRow(this.label, this.value);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.s4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            Text(value,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ],
        ),
      );
}
