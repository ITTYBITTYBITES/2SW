// Phase 2/3: Tunnel Hub (docs/01 §2). One tap to play.
// Keeps 3-tab bottom bar intact; top-bar portrait button opens Identity sheet.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/audio_service.dart';
import '../data/case_mode.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/asset_resolver.dart';
import '../widgets/gift_sheet.dart';
import '../widgets/identity_sheet.dart';
import '../widgets/star_bean_icon.dart';
import '../widgets/tunnel_painter.dart';
import '../widgets/ui_helpers.dart';
import 'dossier_screen.dart';

/// One-line flavor callout per selectable operative avatar
/// (op_01..op_05, matching AssetResolver.selectableAvatars).
const Map<String, String> operativeFlavorLines = {
  'op_01': 'Two seconds is all a witness ever gets.',
  'op_02': 'Chroma first. Questions later.',
  'op_03': 'Every shape tells the truth eventually.',
  'op_04': 'Direction is destiny — call it early.',
  'op_05': 'What the feed missed, I remember.',
};

String flavorLineForAvatar(String avatarId) =>
    operativeFlavorLines[avatarId] ?? 'Stay sharp, witness.';

/// Claims the daily crate and reports the exact Star Bean delta it
/// landed (punchcard +200 when the stamp completes the card), so
/// the gift sheet can surface it instead of granting silently (F9).
Future<(bool, int)> claimDailyCrate(AppController controller) async {
  final coinsBeforeCrate = controller.state.coins;
  final earned = await controller.claimCrate();
  return (earned, earned ? controller.state.coins - coinsBeforeCrate : 0);
}

class HubScreen extends StatelessWidget {
  final AppController controller;
  final void Function({required CaseMode mode, required bool isCaseRun})
      onStartRun;
  final VoidCallback? onSettingsTap;
  final VoidCallback? onOpenRig;

  /// Phase 4: active case mode for the selector row (owned by the
  /// shell; defaults to standard so existing constructions behave
  /// exactly as before).
  final CaseMode caseMode;
  final ValueChanged<CaseMode>? onCaseModeChanged;

  const HubScreen({
    super.key,
    required this.controller,
    required this.onStartRun,
    this.onSettingsTap,
    this.onOpenRig,
    this.caseMode = CaseMode.standard,
    this.onCaseModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final theme = opticById(controller.effectiveThemeId);
        final clearance = state.clearanceInfo;
        final dailyAvailable = controller.dailyAvailable;
        final dailyClaimedBlocked =
            caseMode == CaseMode.dailyCase && !dailyAvailable;
        final crateClaimed = state.lastCrateClaim ==
            DateTime.now().toUtc().toIso8601String().substring(0, 10);
        final envelopeAsset =
            AssetResolver.resolveModal('envelope_classified') ??
                'assets/modals/envelope_classified.png';
        final crateAsset = AssetResolver.resolveModal('crate_reward') ??
            'assets/modals/crate_reward.png';

        return Stack(
          children: [
            TunnelBackground(
              state: TunnelState.idle,
              speedFactor: 0.2,
              theme: theme,
            ),
            Scaffold(
              backgroundColor: Colors.transparent,
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.s24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          OperativeAvatarButton(
                            avatarId: controller.avatarId,
                            callsign: state.callsign,
                            size: 44,
                            onTap: () => showIdentitySheet(
                              context,
                              controller: controller,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.s12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${state.callsign} // ${clearance.clearance.name} · ${clearance.division}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                Text(
                                  'XP: ${state.xp} · RUNS: ${state.runsCompleted}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ],
                                      ),
                                ),
                                Text(
                                  flavorLineForAvatar(controller.avatarId),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        color: AppColors.textSecondary,
                                        fontSize: 11,
                                        fontStyle: FontStyle.italic,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.settings_outlined),
                            tooltip: 'Settings',
                            onPressed: onSettingsTap ??
                                () => showSettingsSheet(context, controller),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.s48),
                      Center(
                        child: Column(
                          children: [
                            Text('THE',
                                style: Theme.of(context).textTheme.titleLarge),
                            Text('2-SECOND',
                                style:
                                    Theme.of(context).textTheme.displayLarge),
                            Text('WITNESS',
                                style:
                                    Theme.of(context).textTheme.displayLarge),
                            const SizedBox(height: AppSpacing.s8),
                            Text('2.0s SPLIT-DECISION MEMORY ENGINE',
                                style: Theme.of(context).textTheme.labelLarge),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s48),
                      // Daily Case: tapping starts a tagged run immediately
                      // while today's case is still available; once claimed,
                      // re-entry is disabled so rewards cannot be farmed.
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: dailyAvailable
                            ? () {
                                controller.audioGateway.playSfx(AudioCue.click);
                                controller.triggerHapticLight();
                                onCaseModeChanged?.call(CaseMode.dailyCase);
                                onStartRun(
                                    mode: CaseMode.dailyCase, isCaseRun: true);
                              }
                            : null,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(AppSpacing.s16),
                          decoration: BoxDecoration(
                            color: AppColors.surface.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: controller.dailyAvailable
                                  ? AppColors.gold
                                  : AppColors.hairline,
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Image.asset(
                                envelopeAsset,
                                width: 44,
                                height: 44,
                                errorBuilder: (_, error, __) {
                                  AssetResolver.logLoadError(
                                      envelopeAsset, error);
                                  return Icon(
                                    Icons.mail_outline,
                                    color: AppColors.gold,
                                    size: 32,
                                  );
                                },
                              ),
                              const SizedBox(width: AppSpacing.s12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'DAILY ${controller.todaysCase.id}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        fontFeatures: [
                                          FontFeature.tabularFigures()
                                        ],
                                      ),
                                    ),
                                    Text(
                                      controller.todaysCase.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                controller.dailyAvailable
                                    ? '2× XP PENDING'
                                    : 'CLAIMED',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: controller.dailyAvailable
                                      ? AppColors.gold
                                      : AppColors.textSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s24),
                      // Phase 4: compact single-row case-mode selector;
                      // ENTER below launches the selected mode.
                      CaseModeSelector(
                        value: caseMode,
                        onChanged: (mode) {
                          controller.audioGateway.playSfx(AudioCue.click);
                          controller.triggerHapticLight();
                          onCaseModeChanged?.call(mode);
                        },
                      ),
                      const SizedBox(height: AppSpacing.s12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: dailyClaimedBlocked
                              ? null
                              : () {
                                  controller.audioGateway
                                      .playSfx(AudioCue.click);
                                  controller.triggerHapticLight();
                                  onStartRun(
                                      mode: caseMode,
                                      isCaseRun:
                                          caseMode == CaseMode.dailyCase &&
                                              dailyAvailable);
                                },
                          child: Text(
                            dailyClaimedBlocked
                                ? 'DAILY CASE CLAIMED'
                                : 'ENTER THE TUNNEL  ▶',
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s12),
                      Text(
                        'BEST DEPTH: ${state.bestDepth}${state.bestDepth >= 15 ? ' (GHOST PACE)' : ''}',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                      ),
                      const SizedBox(height: AppSpacing.s4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'STAR BEANS: ${state.coins} ',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  color: AppColors.gold,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                          ),
                          const StarBeanIcon(size: 14),
                          Text(
                            ' · DUST: ${state.dust}',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  color: AppColors.gold,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.s12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: controller.dailyPackAvailableToday
                                  ? AppColors.cyan
                                  : AppColors.hairline,
                              width: 1,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.s16,
                              vertical: AppSpacing.s12,
                            ),
                          ),
                          onPressed: controller.dailyPackAvailableToday
                              ? () async {
                                  final gift =
                                      await controller.openDailyPack();
                                  if (!context.mounted) return;
                                  if (gift != null) {
                                    controller.audioGateway
                                        .playSfx(AudioCue.gift);
                                    controller.triggerHapticMedium();
                                    await showGiftSheet(
                                      context,
                                      gift,
                                      onEquip: controller.equipOutfit,
                                      onOpenRig: onOpenRig,
                                    );
                                  } else {
                                    ScaffoldMessenger.of(context)
                                        .showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Daily pack already opened today.'),
                                      ),
                                    );
                                  }
                                }
                              : null,
                          child: Text(
                            controller.dailyPackAvailableToday
                                ? 'DAILY PACK · READY'
                                : 'DAILY PACK · OPENED TODAY',
                            style: TextStyle(
                              color: controller.dailyPackAvailableToday
                                  ? AppColors.cyan
                                  : AppColors.textSecondary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s24),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: crateClaimed
                                  ? AppColors.hairline
                                  : AppColors.gold,
                              width: 1,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.s16,
                              vertical: AppSpacing.s12,
                            ),
                          ),
                          // No rewarded ads on web: disable rather than
                          // offer a control that always fails.
                          onPressed: kIsWeb
                              ? null
                              : () async {
                            final alreadyClaimedNow =
                                controller.state.lastCrateClaim ==
                                    DateTime.now()
                                        .toUtc()
                                        .toIso8601String()
                                        .substring(0, 10);
                            // Directors claim free (no ad, no loading
                            // indicator); everyone else gets the modal
                            // loading indicator with Cancel while the
                            // rewarded ad loads/shows. Null = cancelled.
                            final (bool, int)? claimed;
                            if (controller.state.directorsAccess) {
                              claimed = await claimDailyCrate(controller);
                            } else {
                              if (!context.mounted) return;
                              claimed =
                                  await withAdLoadingIndicator<(bool, int)>(
                                context,
                                () => claimDailyCrate(controller),
                              );
                            }
                            if (claimed == null || !context.mounted) return;
                            final (earned, crateCoinsEarned) = claimed;
                            if (earned) {
                              controller.audioGateway.playSfx(AudioCue.gift);
                              controller.triggerHapticMedium();
                              await showGiftSheet(
                                context,
                                GiftSheetData(
                                  title: 'REWARD CRATE CLAIMED',
                                  subtitle: crateCoinsEarned > 0
                                      ? 'Punchcard complete: starter outfit + $crateCoinsEarned star beans.'
                                      : 'Daily supply briefcase opened.',
                                  headerLabel: 'REWARD BRIEFCASE',
                                  artworkKey: 'crate_reward',
                                  categoryLabel: 'DAILY CRATE',
                                  xpReward: 250,
                                  coinsEarned: crateCoinsEarned,
                                  beanBalanceAfter: controller.state.coins,
                                ),
                                onEquip: controller.equipOutfit,
                                onOpenRig: onOpenRig,
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    alreadyClaimedNow
                                        ? 'Crate already claimed today.'
                                        : 'Crate ad unavailable right now.',
                                  ),
                                ),
                              );
                            }
                          },
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Image.asset(
                                crateAsset,
                                width: 22,
                                height: 22,
                                errorBuilder: (_, error, __) {
                                  AssetResolver.logLoadError(crateAsset, error);
                                  return Icon(
                                    Icons.inventory_2_outlined,
                                    size: 18,
                                    color: crateClaimed
                                        ? AppColors.textSecondary
                                        : AppColors.gold,
                                  );
                                },
                              ),
                              const SizedBox(width: AppSpacing.s8),
                              Text(
                                kIsWeb
                                    ? 'REWARD CRATE · ANDROID APP ONLY'
                                    : (crateClaimed
                                        ? 'REWARD CRATE · CLAIMED TODAY'
                                        : 'REWARD CRATE · READY'),
                                style: TextStyle(
                                  color: crateClaimed
                                      ? AppColors.textSecondary
                                      : AppColors.gold,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s32),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Accent that frames a mode's family: volt for the primary
/// observation path, cyan for the specialist drills, gold for the
/// daily schedule wrapper. Presentation only.
Color caseModeAccent(CaseMode mode) => switch (mode.family) {
      CaseModeFamily.observation => AppColors.volt,
      CaseModeFamily.specialist => AppColors.cyan,
      CaseModeFamily.schedule => AppColors.gold,
    };

/// Phase 4: compact single-row case-mode selector for the Hub.
/// One row of selectable modes (available catalogue entries only),
/// no cards or extra navigation, plus ONE plain-language readout
/// line explaining the selected mode. Selection is controlled by the
/// caller (MainShell owns the active mode; default standard).
class CaseModeSelector extends StatelessWidget {
  final CaseMode value;
  final ValueChanged<CaseMode>? onChanged;

  const CaseModeSelector({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final modes = CaseMode.selectable;
    final handler = onChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            for (var i = 0; i < modes.length; i++) ...[
              if (i > 0) const SizedBox(width: AppSpacing.s8),
              Expanded(
                child: _CaseModeChip(
                  mode: modes[i],
                  selected: modes[i] == value,
                  onTap: handler == null ? null : () => handler(modes[i]),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.s8),
        // ONE readout line: what the selected mode actually asks the
        // player to do, in plain words (never internal jargon).
        Semantics(
          liveRegion: true,
          label: '${value.label} mode: ${value.readout}',
          child: ExcludeSemantics(
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: caseModeAccent(value),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppSpacing.s8),
                Expanded(
                  child: Text(
                    value.readout,
                    key: const ValueKey('case-mode-readout'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontSize: 12,
                          height: 1.2,
                          color: AppColors.textSecondary,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CaseModeChip extends StatelessWidget {
  final CaseMode mode;
  final bool selected;
  final VoidCallback? onTap;

  const _CaseModeChip({
    required this.mode,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = caseModeAccent(mode);
    // Primary observation path reads brightest when unselected; the
    // specialist drills and the daily wrapper sit back one step
    // without losing any function.
    final observation = mode.isObservationPath;
    final Color labelColor = selected
        ? accent
        : (observation ? AppColors.textPrimary : AppColors.textSecondary);
    final Color borderColor = selected
        ? accent
        : (observation
            ? AppColors.hairline
            : AppColors.hairline.withValues(alpha: 0.55));
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '${mode.label} mode',
      onTap: onTap,
      // ExcludeSemantics keeps the chip label exact (the Text below
      // would otherwise merge into it); gestures still hit the InkWell.
      child: ExcludeSemantics(
        child: InkWell(
        key: ValueKey('case-mode-${mode.id}'),
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.s8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.14)
                : AppColors.surface.withValues(alpha: observation ? 0.6 : 0.35),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: borderColor,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Text(
            mode.shortLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // Clamped like the run HUD so large system font scales
            // cannot overflow the row.
            textScaler: MediaQuery.textScalerOf(context)
                .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
            style: TextStyle(
              fontSize: 11,
              fontWeight: observation ? FontWeight.w800 : FontWeight.w700,
              letterSpacing: 0.8,
              color: labelColor,
            ),
          ),
        ),
        ),
      ),
    );
  }
}
