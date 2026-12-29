// Phase 2/3: Briefcase / Crate / Case Unseal reveal sheet (docs/01 §5).
// Binds resolved briefcase/envelope artwork, displays explicit reward metadata
// (item name, rarity, set/category, XP/Star Bean/dust/pity deltas), and offers a
// conditional Equip / Open in Rig action only when a matching loadout ID exists.

import 'package:flutter/material.dart';

import '../core/pack_engine.dart';
import '../core/roster_catalog.dart';
import '../theme/app_theme.dart';
import 'asset_resolver.dart';
import 'star_bean_icon.dart';

enum GiftSheetAction { collect, equipAndOpenRig, openRig }

class GiftSheetData {
  final String title; // e.g. "CASE #2025122 CLEARED"
  final String? subtitle;
  final String? headerLabel; // e.g. "REWARD BRIEFCASE" / "CLASSIFIED ENVELOPE"
  final String? artworkKey; // e.g. "crate_reward" / "envelope_classified"
  final String? categoryLabel; // e.g. "DAILY CRATE" / "OPERATIVE PACK"
  final int xpReward;
  final bool nextRunDoubleArmed;
  final String? stampName;
  final String? frameName;
  final String? paletteName;
  final PackResult? pack; // primary earned pack drop, if any
  final int coinsEarned; // exact Coins balance delta for this grant
  // (run/cadence/pack/punchcard coins combined, per AppController;
  // the Hub daily crate passes its measured delta the same way);
  // 0 only when the grant moved no coins.
  /// Total Star Bean balance AFTER this grant, when known. Rendered
  /// as the player-facing "new balance" under the earned amount so a
  /// reward always reads as "+X Star Beans · balance Y" instead of an
  /// internal bookkeeping delta.
  final int? beanBalanceAfter;
  final String? setName; // operative set display name
  final double? setCompletionAfter; // 0.0..1.0 after applying pack
  final String? nextUnlockHint;

  const GiftSheetData({
    required this.title,
    this.subtitle,
    this.headerLabel,
    this.artworkKey,
    this.categoryLabel,
    this.xpReward = 0,
    this.nextRunDoubleArmed = false,
    this.stampName,
    this.frameName,
    this.paletteName,
    this.pack,
    this.coinsEarned = 0,
    this.beanBalanceAfter,
    this.setName,
    this.setCompletionAfter,
    this.nextUnlockHint,
  });

  bool get hasPack => pack != null;

  int get effectiveCoins => coinsEarned > 0 ? coinsEarned : (pack?.coinsGained ?? 0);

  int get effectiveDust => pack?.dustGained ?? 0;

  bool get hasMatchingLoadout {
    if (pack == null) return false;
    final op = RosterCatalog.starter.operativeById(pack!.outfit.operativeId);
    final outfit = RosterCatalog.starter.outfitById(pack!.outfit.id);
    return op != null && outfit != null;
  }

  String get resolvedArtworkKey {
    final key = artworkKey ?? (hasPack ? 'crate_reward' : 'envelope_classified');
    // Fall back to the requested artwork family, never cross to the
    // other family's art (envelope requests must not show the crate).
    return AssetResolver.resolveModal(key) ??
        (key.contains('envelope')
            ? 'assets/modals/envelope_classified.png'
            : 'assets/modals/crate_reward.png');
  }
}

Future<GiftSheetAction> showGiftSheet(
  BuildContext context,
  GiftSheetData gift, {
  Future<void> Function(String operativeId, String outfitId)? onEquip,
  VoidCallback? onOpenRig,

  /// Mode-specific debrief framing shown just before the next-action
  /// CTA (e.g. "STROOP GAUNTLET — ink calls only; the words were
  /// decoys."). Presentation only; the shared Reward Briefcase shell
  /// is unchanged.
  String? modeLabel,
  String? modeFraming,
}) async {
  final action = await showModalBottomSheet<GiftSheetAction>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
          side: BorderSide(color: AppColors.hairline, width: 1),
        ),
        builder: (_) => _GiftSheet(
          gift: gift,
          canEquipCallback: onEquip != null,
          canOpenRigCallback: onOpenRig != null,
          modeLabel: modeLabel,
          modeFraming: modeFraming,
        ),
      ) ??
      GiftSheetAction.collect;

  if (action == GiftSheetAction.equipAndOpenRig && gift.hasMatchingLoadout) {
    final outfit = gift.pack!.outfit;
    await onEquip?.call(outfit.operativeId, outfit.id);
    onOpenRig?.call();
  } else if (action == GiftSheetAction.openRig) {
    onOpenRig?.call();
  }
  return action;
}

class _GiftSheet extends StatelessWidget {
  final GiftSheetData gift;
  final bool canEquipCallback;
  final bool canOpenRigCallback;
  final String? modeLabel;
  final String? modeFraming;

  const _GiftSheet({
    required this.gift,
    required this.canEquipCallback,
    required this.canOpenRigCallback,
    this.modeLabel,
    this.modeFraming,
  });

  @override
  Widget build(BuildContext context) {
    final artworkPath = gift.resolvedArtworkKey;
    final headerText = gift.headerLabel ??
        (gift.hasPack ? 'REWARD BRIEFCASE' : 'CLASSIFIED ENVELOPE');
    final categoryText = gift.categoryLabel ??
        (gift.hasPack
            ? gift.pack!.source.name.toUpperCase()
            : (gift.stampName != null ? 'CASE REWARD' : 'SUPPLY DROP'));

    // Local copies so the null checks promote inside the builder.
    final String? framing = modeFraming;
    final String? label = modeLabel;

    final showEquip = gift.hasMatchingLoadout &&
        !gift.pack!.wasDuplicate &&
        canEquipCallback;
    final showOpenRig =
        gift.hasMatchingLoadout && canOpenRigCallback && !showEquip;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.s24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    padding: const EdgeInsets.all(AppSpacing.s8),
                    decoration: BoxDecoration(
                      color: AppColors.canvas,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.gold, width: 1),
                    ),
                    child: Image.asset(
                      artworkPath,
                      fit: BoxFit.contain,
                      errorBuilder: (_, error, __) {
                        AssetResolver.logLoadError(artworkPath, error);
                        return Icon(
                          gift.hasPack
                              ? Icons.work_outline
                              : Icons.mail_outline,
                          color: AppColors.gold,
                          size: 32,
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(headerText,
                            style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: AppSpacing.s4),
                        Text(gift.title,
                            style: Theme.of(context).textTheme.headlineLarge),
                        if (gift.subtitle != null) ...[
                          const SizedBox(height: AppSpacing.s4),
                          Text(gift.subtitle!,
                              style: Theme.of(context).textTheme.bodyMedium),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.s16),
              Divider(height: 1, color: AppColors.hairline),
              const SizedBox(height: AppSpacing.s12),
              _GiftRow(label: 'CATEGORY', value: categoryText),
              if (gift.xpReward > 0)
                _GiftRow(
                  label: 'XP DELTA',
                  value: '+${gift.xpReward} XP',
                  accent: AppColors.volt,
                ),
              // Player-facing Star Bean grant: "+X Star Beans" plus
              // the updated total balance (no internal delta jargon).
              if (gift.effectiveCoins > 0)
                _GiftRow(
                  label: 'STAR BEANS',
                  value: '+${gift.effectiveCoins} Star Beans',
                  accent: AppColors.gold,
                ),
              if (gift.effectiveCoins > 0 && gift.beanBalanceAfter != null)
                _GiftRow(
                  label: 'NEW BALANCE',
                  value: '${gift.beanBalanceAfter} Star Beans',
                  accent: AppColors.gold,
                ),
              if (gift.nextUnlockHint != null) ...[
                const SizedBox(height: AppSpacing.s12),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.s8),
                  decoration: BoxDecoration(
                    color: AppColors.canvas,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.gold, width: 1),
                  ),
                  child: Row(
                    children: [
                      const StarBeanIcon(size: 14),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          gift.nextUnlockHint!,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.gold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (gift.effectiveDust > 0)
                _GiftRow(
                  label: 'DUPLICATE → DUST',
                  value: '+${gift.effectiveDust} DUST',
                  accent: AppColors.cyan,
                ),
              if (gift.nextRunDoubleArmed)
                _GiftRow(
                  label: 'NEXT RUN',
                  value: '2× XP ARMED',
                  accent: AppColors.volt,
                ),
              if (gift.stampName != null)
                _GiftRow(label: 'STAMP', value: gift.stampName!),
              if (gift.frameName != null)
                _GiftRow(label: 'FRAME', value: gift.frameName!),
              if (gift.paletteName != null)
                _GiftRow(label: 'PALETTE', value: gift.paletteName!),
              if (gift.hasPack) ...[
                const SizedBox(height: AppSpacing.s12),
                Divider(height: 1, color: AppColors.hairline),
                const SizedBox(height: AppSpacing.s12),
                _PackRow(
                  pack: gift.pack!,
                  setName: gift.setName,
                  setCompletionAfter: gift.setCompletionAfter,
                ),
                const SizedBox(height: AppSpacing.s8),
                _GiftRow(
                  label: 'PITY COUNTERS',
                  value:
                      'RARE ${gift.pack!.pityNoRareAfter}/$pityRareThreshold · EPIC ${gift.pack!.pityNoEpicAfter}/$pityEpicThreshold',
                ),
              ],
              // Mode-specific debrief framing: one crisp line about
              // what this run actually exercised, right above the
              // next-action CTA.
              if (framing != null) ...[
                const SizedBox(height: AppSpacing.s16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s12,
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
                      if (label != null)
                        Text(
                          label,
                          key: const ValueKey('gift-mode-label'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                          style: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(color: AppColors.volt),
                        ),
                      if (label != null)
                        const SizedBox(height: AppSpacing.s4),
                      Text(
                        framing,
                        key: const ValueKey('gift-mode-framing'),
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontSize: 12,
                              height: 1.25,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.s24),
              Row(
                children: [
                  if (showEquip) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () =>
                            Navigator.of(context).pop(GiftSheetAction.collect),
                        child: const Text('COLLECT'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(context)
                            .pop(GiftSheetAction.equipAndOpenRig),
                        child: const Text('EQUIP IN RIG'),
                      ),
                    ),
                  ] else if (showOpenRig) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () =>
                            Navigator.of(context).pop(GiftSheetAction.openRig),
                        child: const Text('OPEN IN RIG'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(context).pop(GiftSheetAction.collect),
                        child: const Text('COLLECT'),
                      ),
                    ),
                  ] else
                    Expanded(
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(context).pop(GiftSheetAction.collect),
                        child: const Text('COLLECT'),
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
}

class _GiftRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? accent;

  const _GiftRow({required this.label, required this.value, this.accent});

  @override
  Widget build(BuildContext context) {
    final isBeanDelta = label == 'STAR BEANS';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.s4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (isBeanDelta) ...[
                  const StarBeanIcon(size: 14),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: accent ?? AppColors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PackRow extends StatelessWidget {
  final PackResult pack;
  final String? setName;
  final double? setCompletionAfter;

  const _PackRow({
    required this.pack,
    this.setName,
    this.setCompletionAfter,
  });

  @override
  Widget build(BuildContext context) {
    final accent = switch (pack.outfit.rarity) {
      Rarity.common => AppColors.textSecondary,
      Rarity.rare => AppColors.cyan,
      Rarity.epic => AppColors.violet,
      Rarity.legendary => AppColors.gold,
    };

    // Explicitly check for outfit PNG first (logs unresolved starter IDs),
    // then resolve operative portrait art from assets/roster/.
    final outfitAsset = AssetResolver.resolveOutfit(pack.outfit.id);
    final portraitAsset =
        AssetResolver.resolveOperativePortrait(pack.outfit.operativeId);
    final resolvedThumb = outfitAsset ?? portraitAsset;

    final op = RosterCatalog.starter.operativeById(pack.outfit.operativeId);
    final resolvedSet = setName ?? op?.name ?? pack.outfit.operativeId.toUpperCase();
    final setProgress = setCompletionAfter == null
        ? ''
        : ' · ${(setCompletionAfter! * 100).round()}% SET';

    return Container(
      padding: const EdgeInsets.all(AppSpacing.s12),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent, width: 1),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: resolvedThumb != null
                ? Image.asset(
                    resolvedThumb,
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                    errorBuilder: (_, error, __) {
                      AssetResolver.logLoadError(resolvedThumb, error);
                      return _MonogramBox(
                        label: pack.outfit.name,
                        accent: accent,
                      );
                    },
                  )
                : _MonogramBox(label: pack.outfit.name, accent: accent),
          ),
          const SizedBox(width: AppSpacing.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pack.outfit.name.toUpperCase(),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: AppSpacing.s4),
                Text(
                  'SET: $resolvedSet$setProgress',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
                const SizedBox(height: AppSpacing.s4),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: accent, width: 1),
                      ),
                      child: Text(
                        pack.outfit.rarity.name.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s8),
                    Text(
                      pack.wasDuplicate ? 'DUPLICATE' : 'NEW UNLOCK',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: pack.wasDuplicate
                            ? AppColors.textSecondary
                            : AppColors.volt,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MonogramBox extends StatelessWidget {
  final String label;
  final Color accent;
  const _MonogramBox({required this.label, required this.accent});

  @override
  Widget build(BuildContext context) => Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accent, width: 1),
          color: AppColors.surface,
        ),
        alignment: Alignment.center,
        child: Text(
          label.isEmpty ? '?' : label.substring(0, 1).toUpperCase(),
          style: TextStyle(
              fontSize: 20, fontWeight: FontWeight.w800, color: accent),
        ),
      );
}
