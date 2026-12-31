// Phase 2/3: System Rig (docs/01 §9). Entitlement rows use the pure
// BillingCatalog + canSell supersession.
// Fixes compile errors (AppSpacing.s8, non-const AppColors.volt), keeps filter
// controls inside viewport bounds with Flexible/Expanded and OWNED scroll reset,
// renders lens swatch artwork, and adds rarity/unlock/effect captions.
//
// Phase 3 scope polish (presentation only — no economy math lives here):
// one currency legend (Star Beans / Dust / XP), a cosmetic-scope note on
// the 3-slot loadout, per-card ownership tags (EQUIPPED / OWNED /
// LOCKED), explicit `COSMETIC · <set>` lines, `BUY <price>` + Star Bean
// icon for locked gear, and `PACK DROP ONLY` for outfit chips that are
// not on the bean shop.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_config.dart';
import '../core/billing_service.dart';
import '../core/game_state.dart';
import '../core/pack_engine.dart';
import '../core/roster_catalog.dart';
import '../core/round_factory.dart';
import '../data/gear_catalog.dart';
import '../services/audio_service.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/asset_resolver.dart';
import '../widgets/star_bean_icon.dart';
import '../widgets/stimulus_card.dart';
import '../widgets/ui_helpers.dart';

/// Attempts a rewarded 24h trial and formats the snackbar message,
/// including any punchcard coins the trial's stamp landed (F9).
Future<String> grantTrialMessage(
  AppController controller,
  String themeId,
  String themeName,
) async {
  final (success, punchCoins) = await controller.grantTrial(themeId);
  if (!success) return 'Trial ad unavailable.';
  return punchCoins > 0
      ? '24h trial unlocked for $themeName! Punchcard complete — +$punchCoins star beans!'
      : '24h trial unlocked for $themeName!';
}

/// Slot roles for the 3-slot loadout. Presentation only — the slot ids
/// themselves are `optics` / `rig` / `fieldTag` everywhere in the app.
const Map<String, String> gearSlotLabels = {
  'optics': 'OPTICS',
  'rig': 'RIG',
  'fieldTag': 'FIELD TAG',
};

class RigScreen extends StatefulWidget {
  final AppController controller;
  const RigScreen({super.key, required this.controller});

  @override
  State<RigScreen> createState() => _RigScreenState();
}

class _RigScreenState extends State<RigScreen> {
  final ScrollController _scrollController = ScrollController();
  CatalogSort _sort = CatalogSort.setCompletion;
  String _filter = 'all'; // all | unlocked | missing
  List<StoreProductDetails> _productDetails = const [];
  Rarity _forgeRarity = Rarity.common;

  /// Live optic preview: last tapped theme (locked taps preview here
  /// instead of doing nothing).
  OpticTheme? _previewTheme;

  @override
  void initState() {
    super.initState();
    _loadPrices();
    _previewTheme = opticById(widget.controller.effectiveThemeId);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Runtime Play prices only — never the hardcoded anchor labels.
  Future<void> _loadPrices() async {
    try {
      final details = await widget.controller.billingGateway.queryProducts();
      if (!mounted) return;
      setState(() => _productDetails = details);
    } catch (_) {
      // Keep empty: rows hide the price and disable BUY.
    }
  }

  String? _priceFor(String productId) {
    for (final details in _productDetails) {
      if (details.id == productId && details.priceLabel.isNotEmpty) {
        return details.priceLabel;
      }
    }
    return null;
  }

  String _filterLabel(String filter) => switch (filter) {
        'unlocked' => 'OWNED',
        'missing' => 'MISSING',
        _ => 'ALL',
      };

  bool _themeEligible(OpticTheme theme, GameState state) {
    if (state.hasAllThemes ||
        state.isTrialActiveFor(theme.id, DateTime.now())) {
      return true;
    }
    if (theme.seasonOnly) {
      return theme.id == 'ice'
          ? false // ICE: trial-only premium optic (docs/02 §5)
          : state.isSeasonPassActive(DateTime.now());
    }
    return state.xp >= theme.unlockXp;
  }

  String _themeCaption(OpticTheme theme, bool eligible, bool selected) {
    if (selected) return 'ACTIVE';
    if (eligible) return 'UNLOCKED';
    if (theme.id == 'ice') return 'TRIAL ONLY';
    if (theme.seasonOnly) return 'SEASON PASS';
    return '${theme.unlockXp} XP';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        const catalog = RosterCatalog.starter;
        var operatives = catalog.sortOperatives(state, _sort);
        if (_filter == 'unlocked') {
          operatives =
              operatives.where((o) => catalog.isUnlocked(state, o.id)).toList();
        } else if (_filter == 'missing') {
          operatives = operatives
              .where((o) => !catalog.isUnlocked(state, o.id))
              .toList();
        }

        return Scaffold(
          backgroundColor: AppColors.canvas,
          body: SafeArea(
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.all(AppSpacing.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SYSTEM RIG // ENTITLEMENTS',
                      style: Theme.of(context).textTheme.headlineLarge),
                  const SizedBox(height: AppSpacing.s8),
                  Text(
                    'STAR BEANS: ${state.coins} · DUST: ${state.dust}',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: AppColors.gold,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                  const SizedBox(height: AppSpacing.s4),
                  // One line so no row below can be misread as the other
                  // currency (Star Beans vs Dust vs XP).
                  Text(
                    'SPEND — STAR BEANS: gear & outfits · DUST: forge · '
                    'XP: optic unlocks',
                    key: const ValueKey('rig-currency-legend'),
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.2,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  const SectionHeader('3-SLOT GEAR LOADOUT & SHOP'),
                  Text(
                    'Cosmetic loadout — gear perks are flavour text, never '
                    'stat modifiers. Every price below is in Star Beans.',
                    key: const ValueKey('rig-gear-scope'),
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.25,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s4),
                  for (final slot in ['optics', 'rig', 'fieldTag']) ...[
                    Padding(
                      padding: const EdgeInsets.only(
                          top: AppSpacing.s8, bottom: AppSpacing.s4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'SLOT: ${gearSlotLabels[slot] ?? slot.toUpperCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.s8),
                          ScopeTag('COSMETIC', color: AppColors.textSecondary),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 112,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children:
                            GearCatalog.seeded.itemsForSlot(slot).map((item) {
                          final unlocked =
                              widget.controller.isGearUnlocked(item.id);
                          final equipped = widget.controller
                                  .equippedGearIdForSlot(slot) ==
                              item.id;
                          // Ownership state is spelled out on the card so
                          // the button never has to carry it alone.
                          final status = equipped
                              ? 'EQUIPPED'
                              : (unlocked ? 'OWNED' : 'LOCKED');
                          final statusColor = equipped
                              ? AppColors.volt
                              : (unlocked
                                  ? AppColors.cyan
                                  : AppColors.textSecondary);
                          return Container(
                            width: 180,
                            margin:
                                const EdgeInsets.only(right: AppSpacing.s8),
                            padding: const EdgeInsets.all(AppSpacing.s8),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: equipped
                                    ? AppColors.volt
                                    : (unlocked
                                        ? AppColors.cyan
                                        : AppColors.hairline),
                                width: equipped ? 1.5 : 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(item.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800)),
                                    ),
                                    const SizedBox(width: 4),
                                    ScopeTag(status, color: statusColor),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(item.perkLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: AppColors.textSecondary)),
                                const SizedBox(height: 2),
                                Text('COSMETIC · ${item.setTag}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 9,
                                        color: AppColors.textSecondary)),
                                const SizedBox(height: 6),
                                SizedBox(
                                  height: 26,
                                  width: double.infinity,
                                  child: OutlinedButton(
                                    key: ValueKey('gear-action-${item.id}'),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8),
                                      side: BorderSide(
                                          color: equipped
                                              ? AppColors.volt
                                              : AppColors.cyan),
                                    ),
                                    onPressed: () async {
                                      final (_, msg) = await widget.controller
                                          .unlockAndEquipGear(item);
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                              SnackBar(content: Text(msg)));
                                    },
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (equipped)
                                          const Text('ACTIVE',
                                              style:
                                                  TextStyle(fontSize: 10)),
                                        if (!equipped && unlocked)
                                          const Text('EQUIP',
                                              style:
                                                  TextStyle(fontSize: 10)),
                                        if (!unlocked) ...[
                                          const Text('BUY',
                                              style:
                                                  TextStyle(fontSize: 10)),
                                          const SizedBox(width: 4),
                                          const StarBeanIcon(size: 10),
                                          const SizedBox(width: 3),
                                          Text('${item.starBeanPrice}',
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  fontFeatures: [
                                                    FontFeature
                                                        .tabularFigures()
                                                  ])),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.s16),
                  if (kDebugMode)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.s16),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: AppColors.volt, width: 1),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: Icon(Icons.volume_up, color: AppColors.volt),
                        label: Text('TEST 440HZ SYNTH TONE',
                            style: TextStyle(color: AppColors.volt)),
                        onPressed: () {
                          final gateway = widget.controller.audioGateway;
                          if (gateway is LiveAudioGateway) {
                            gateway.playProcedural440HzTest();
                          }
                        },
                      ),
                    ),
                  if (kIsWeb)
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.hairline, width: 1),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('GOOGLE PLAY REQUIRED',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: AppSpacing.s8),
                          const Text('Purchases are handled in the Android app. '
                              'Play the full Locker on Google Play.'),
                          const SizedBox(height: AppSpacing.s12),
                          FilledButton(
                            onPressed: () async {
                              final uri = Uri.parse(
                                'https://play.google.com/store/apps/details'
                                '?id=${AppConfig.packageName}',
                              );
                              final launched = await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                              if (!launched && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'Could not open Google Play listing.'),
                                  ),
                                );
                              }
                            },
                            child: const Text('GET IT ON GOOGLE PLAY'),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final product in BillingCatalog.products)
                      _ProductRow(
                        product: product,
                        // Director's Access owns/includes all three.
                        owned: state.directorsAccess ||
                            switch (product.id) {
                              'directors_access' => state.directorsAccess,
                              'remove_ads' => state.removeAds,
                              'season_pass' =>
                                state.isSeasonPassActive(DateTime.now()),
                              _ => false,
                            },
                        priceLabel: _priceFor(product.id),
                        canBuy: state.canSell(product.id) &&
                            _priceFor(product.id) != null,
                        onBuy: () async {
                          await widget.controller.purchase(product.id);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Purchase flow invoked for ${product.displayName}.'),
                            ),
                          );
                        },
                      ),
                  if (!kIsWeb)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.s8),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side:
                              BorderSide(color: AppColors.hairline, width: 1),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.restore),
                        label: const Text('RESTORE PURCHASES'),
                        onPressed: () async {
                          await widget.controller.restorePurchases();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(kPurchasesRestoredMessage),
                            ),
                          );
                        },
                      ),
                    ),
                  const SectionHeader('OPTIC THEMES & TUNNEL LENSES'),
                  Wrap(
                    spacing: AppSpacing.s12,
                    runSpacing: AppSpacing.s12,
                    children: opticThemes.map((theme) {
                      final eligible = _themeEligible(theme, state);
                      final selected =
                          widget.controller.effectiveThemeId == theme.id;
                      final swatchPath =
                          AssetResolver.resolveLensSwatch(theme.id);
                      return SizedBox(
                        width: 84,
                        child: Column(
                          children: [
                            InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () async {
                                // Every tap updates the live preview;
                                // locked themes stop there (preview
                                // before unlock/trial), eligible ones
                                // also become active as before.
                                setState(() => _previewTheme = theme);
                                if (!eligible) return;
                                await widget.controller.selectTheme(theme.id);
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content:
                                        Text('Optic theme set: ${theme.name}'),
                                    duration: const Duration(seconds: 1),
                                  ),
                                );
                              },
                              child: Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: selected
                                        ? theme.color
                                        : (_previewTheme?.id == theme.id
                                            ? theme.secondary
                                            : AppColors.hairline),
                                    width: selected ? 2 : 1,
                                  ),
                                  color: eligible
                                      ? AppColors.surface
                                      : AppColors.canvas,
                                ),
                                child: ClipOval(
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      if (swatchPath != null)
                                        Opacity(
                                          opacity: eligible ? 1.0 : 0.35,
                                          child: Image.asset(
                                            swatchPath,
                                            width: 56,
                                            height: 56,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, error, __) {
                                              AssetResolver.logLoadError(
                                                  swatchPath, error);
                                              return Container(
                                                color: eligible
                                                    ? theme.color
                                                    : AppColors.surface,
                                              );
                                            },
                                          ),
                                        )
                                      else
                                        Container(
                                          color: eligible
                                              ? theme.color
                                              : AppColors.surface,
                                        ),
                                      if (!eligible)
                                        Icon(
                                          Icons.lock_outline,
                                          color: AppColors.textPrimary,
                                          size: 20,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.s4),
                            Text(
                              theme.name,
                              style: Theme.of(context).textTheme.labelLarge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              _themeCaption(theme, eligible, selected),
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: selected
                                    ? AppColors.volt
                                    : AppColors.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                            if (!kIsWeb &&
                                !eligible &&
                                (theme.seasonOnly || theme.unlockXp > 0))
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 0),
                                  minimumSize: const Size(0, 24),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () async {
                                  final message =
                                      await withAdLoadingIndicator<String>(
                                    context,
                                    () => grantTrialMessage(
                                        widget.controller, theme.id, theme.name),
                                  );
                                  if (message == null || !context.mounted) {
                                    return;
                                  }
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(message)),
                                  );
                                },
                                child: const Text('TRY 24H',
                                    style: TextStyle(fontSize: 10)),
                              ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  if (_previewTheme != null)
                    _buildOpticPreview(context, _previewTheme!, state),
                  const SectionHeader('DUST FORGE'),
                  Text(
                    'DUST: ${state.dust} · Forge a random unowned piece of the chosen rarity.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  Wrap(
                    spacing: AppSpacing.s8,
                    runSpacing: AppSpacing.s4,
                    children: Rarity.values.map((rarity) {
                      final cost = PackEngine.forgeCostFor(rarity);
                      return ChoiceChip(
                        label: Text(
                          '${rarity.name.toUpperCase()} · $cost DUST',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        selected: _forgeRarity == rarity,
                        onSelected: (_) =>
                            setState(() => _forgeRarity = rarity),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: AppColors.cyan, width: 1),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.auto_fix_high, size: 18),
                    label: Text(
                      'FORGE ${ _forgeRarity.name.toUpperCase()} (${PackEngine.forgeCostFor(_forgeRarity)} DUST)',
                    ),
                    onPressed: state.dust <
                            PackEngine.forgeCostFor(_forgeRarity)
                        ? null
                        : () async {
                            final forged = await widget.controller
                                .forgeOutfit(_forgeRarity);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  forged == null
                                      ? 'Forge failed — not enough Dust or nothing unowned.'
                                      : 'Forged ${forged.name} (${forged.rarity.name.toUpperCase()})!',
                                ),
                              ),
                            );
                          },
                  ),
                  const SectionHeader('ROSTER & COSMETICS'),
                  Text(
                    'Outfits and frames are cosmetic. Star Beans buy '
                    'coin-shop pieces; PACK DROP items come only from packs.',
                    key: const ValueKey('rig-roster-scope'),
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.25,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  // Constrained filter controls inside viewport bounds (no horizontal overflow).
                  Row(
                    children: [
                      Flexible(
                        flex: 5,
                        child: DropdownButtonFormField<CatalogSort>(
                          initialValue: _sort,
                          isExpanded: true,
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.s8,
                              vertical: AppSpacing.s8,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: AppColors.hairline),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: AppColors.cyan),
                            ),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: CatalogSort.setCompletion,
                              child: Text('Set completion',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12)),
                            ),
                            DropdownMenuItem(
                              value: CatalogSort.name,
                              child: Text('Name',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12)),
                            ),
                            DropdownMenuItem(
                              value: CatalogSort.rarity,
                              child: Text('Rarity',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ],
                          onChanged: (value) =>
                              setState(() => _sort = value ?? _sort),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s8),
                      Expanded(
                        flex: 7,
                        child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            textStyle: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                            side: BorderSide(
                                color: AppColors.hairline, width: 1),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          segments: const [
                            ButtonSegment(value: 'all', label: Text('ALL')),
                            ButtonSegment(
                                value: 'unlocked', label: Text('OWNED')),
                            ButtonSegment(
                                value: 'missing', label: Text('MISSING')),
                          ],
                          selected: {_filter},
                          onSelectionChanged: (values) {
                            setState(() => _filter = values.first);
                            if (_scrollController.hasClients) {
                              _scrollController.jumpTo(0.0);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s8),
                  Text(
                    'FILTER: ${_filterLabel(_filter)} (${operatives.length}/${catalog.operatives.length} SETS) · SORT: ${_sort.name.toUpperCase()}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s12),
                  if (operatives.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.hairline, width: 1),
                      ),
                      child: Text(
                        'NO OPERATIVES MATCH "${_filterLabel(_filter)}".',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    )
                  else
                    for (final operative in operatives)
                      _OperativeRow(
                        operative: operative,
                        state: state,
                        catalog: catalog,
                        onBuyCoinOutfit: (outfit) async {
                          final bought = await widget.controller
                              .purchaseCoinOutfit(outfit.id);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                bought
                                    ? 'Purchased ${outfit.name} for ${outfit.coinCost} Star Beans!'
                                    : 'Need ${outfit.coinCost} Star Beans (have ${widget.controller.state.coins}).',
                              ),
                            ),
                          );
                        },
                        onEquip: (outfitId, outfitName) async {
                          await widget.controller
                              .equipOutfit(operative.id, outfitId);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Equipped $outfitName on ${operative.name}.'),
                              duration: const Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
  /// Nearest bundled stimulus ink for a theme id (preview only).
  StimulusColor _previewInkFor(String themeId) => switch (themeId) {
        'cyan' => StimulusColor.cyan,
        'gold' => StimulusColor.gold,
        'violet' => StimulusColor.violet,
        'crimson' => StimulusColor.red,
        'solaris' => StimulusColor.gold,
        'chronos' => StimulusColor.violet,
        'ice' => StimulusColor.ice,
        _ => StimulusColor.volt,
      };

  /// Compact live optic preview: theme arrow + dark keyline over the
  /// ink, plus contrast swatches — shown before unlock/trial.
  Widget _buildOpticPreview(
    BuildContext context,
    OpticTheme theme,
    GameState state,
  ) {
    final eligible = _themeEligible(theme, state);
    final selected = widget.controller.effectiveThemeId == theme.id;
    final trialable =
        !kIsWeb && !eligible && (theme.seasonOnly || theme.unlockXp > 0);
    final contrastColors = [
      AppColors.canvas,
      AppColors.surface,
      theme.color,
      theme.secondary,
      AppColors.textPrimary,
    ];
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.s12),
      padding: const EdgeInsets.all(AppSpacing.s16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.color, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'LIVE PREVIEW · ${theme.name}',
                  style: TextStyle(
                    color: theme.color,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Close preview',
                onPressed: () => setState(() => _previewTheme = null),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s8),
          Center(
            child: StimulusCard(
              size: 168,
              stimulus: Stimulus(
                color: _previewInkFor(theme.id),
                shape: StimulusShape.hexagon,
                direction: StimulusDirection.right,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s8),
          Row(
            children: [
              Text('INK CONTRAST',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(width: AppSpacing.s12),
              Wrap(
                spacing: AppSpacing.s4,
                children: contrastColors
                    .map(
                      (c) => Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: c,
                          border:
                              Border.all(color: AppColors.hairline, width: 1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s8),
          Text(
            selected
                ? 'ACTIVE'
                : eligible
                    ? 'UNLOCKED — tap SET ACTIVE to equip'
                    : 'LOCKED · ${_themeCaption(theme, eligible, selected)}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: selected ? AppColors.volt : AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.s8),
          Row(
            children: [
              if (eligible && !selected)
                FilledButton(
                  onPressed: () async {
                    await widget.controller.selectTheme(theme.id);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Optic theme set: ${theme.name}'),
                        duration: const Duration(seconds: 1),
                      ),
                    );
                  },
                  child: const Text('SET ACTIVE'),
                ),
              if (trialable) ...[
                const SizedBox(width: AppSpacing.s8),
                OutlinedButton(
                  onPressed: () async {
                    final message = await withAdLoadingIndicator<String>(
                      context,
                      () => grantTrialMessage(
                          widget.controller, theme.id, theme.name),
                    );
                    if (message == null || !context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(message)),
                    );
                  },
                  child: const Text('TRY 24H'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }


}

class _ProductRow extends StatelessWidget {
  final StoreProduct product;
  final bool owned;
  final bool canBuy;

  /// Runtime Play price label; null when the store query failed, in
  /// which case the price is hidden and BUY is disabled.
  final String? priceLabel;
  final VoidCallback onBuy;

  const _ProductRow({
    required this.product,
    required this.owned,
    required this.canBuy,
    required this.priceLabel,
    required this.onBuy,
  });

  String get _status {
    if (owned) return 'OWNED';
    if (!canBuy) return 'INCLUDED WITH DIRECTOR';
    return 'BUY';
  }

  bool get _buyEnabled => !owned && canBuy && priceLabel != null;

  @override
  Widget build(BuildContext context) {
    final isDirector = product.id == 'directors_access';
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.s12),
      padding: const EdgeInsets.all(AppSpacing.s16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDirector ? AppColors.gold : AppColors.hairline,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(product.displayName,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: AppSpacing.s4),
                // Runtime price only; never the hardcoded anchor.
                Text(
                  priceLabel ?? 'Price unavailable',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: priceLabel == null
                            ? AppColors.textSecondary
                            : null,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s8),
          Flexible(
            child: FilledButton(
              onPressed: _buyEnabled ? onBuy : null,
              child: Text(_status, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }
}

class _OperativeRow extends StatelessWidget {
  final Operative operative;
  final GameState state;
  final RosterCatalog catalog;
  final void Function(String outfitId, String outfitName) onEquip;
  final void Function(Outfit outfit) onBuyCoinOutfit;

  const _OperativeRow({
    required this.operative,
    required this.state,
    required this.catalog,
    required this.onEquip,
    required this.onBuyCoinOutfit,
  });

  Color _rarityColor(Rarity rarity) => switch (rarity) {
        Rarity.common => AppColors.textSecondary,
        Rarity.rare => AppColors.cyan,
        Rarity.epic => AppColors.violet,
        Rarity.legendary => AppColors.gold,
      };

  @override
  Widget build(BuildContext context) {
    final outfits = operative.outfitIds
        .map(catalog.outfitById)
        .whereType<Outfit>()
        .toList();
    final completion = catalog.setCompletion(state, operative.id);
    final unlocked = catalog.isUnlocked(state, operative.id);
    final affinityText = operative.affinity == null
        ? 'EFFECT: GENERAL · 1× BASE PACK WEIGHT'
        : 'EFFECT: ${operative.affinity!.name.toUpperCase()} AFFINITY · 2× PACK WEIGHT';
    final equippedOutfitId =
        state.equippedOutfitByOperative[operative.id];
    // Base + equipped layer compositing: with an outfit equipped the
    // portrait resolves to op_0X_base.png and the outfit PNG is drawn
    // on top; otherwise the flat portrait.
    final portraitPath = AssetResolver.resolveOperativePortrait(
      operative.id,
      equippedOutfitId: equippedOutfitId,
    );
    final outfitLayerPath = equippedOutfitId == null
        ? null
        : AssetResolver.resolveOutfit(equippedOutfitId);
    final opAccent = _rarityColor(operative.rarity);

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.s12),
      padding: const EdgeInsets.all(AppSpacing.s12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: unlocked ? opAccent : AppColors.hairline,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    portraitPath != null
                        ? Image.asset(
                            portraitPath,
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                            errorBuilder: (_, error, __) {
                              AssetResolver.logLoadError(portraitPath, error);
                              return MonogramTile(
                                label: operative.name,
                                color: opAccent,
                                size: 48,
                              );
                            },
                          )
                        : MonogramTile(
                            label: operative.name,
                            color: opAccent,
                            size: 48,
                          ),
                    if (outfitLayerPath != null)
                      Image.asset(
                        outfitLayerPath,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        errorBuilder: (_, error, __) {
                          AssetResolver.logLoadError(outfitLayerPath, error);
                          return const SizedBox.shrink();
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(operative.name,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w800)),
                        const SizedBox(width: AppSpacing.s8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: opAccent, width: 1),
                          ),
                          child: Text(
                            operative.rarity.name.toUpperCase(),
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: opAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${unlocked ? 'OWNED' : 'LOCKED · PACK DROP'} · ${(completion * 100).round()}% SET',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontSize: 10,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    Text(
                      affinityText,
                      style: TextStyle(fontSize: 10, color: AppColors.volt),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s8),
          Wrap(
            spacing: AppSpacing.s8,
            runSpacing: AppSpacing.s4,
            children: outfits.map((outfit) {
              final owned = state.ownsOutfit(outfit.id);
              final equipped =
                  state.equippedOutfitByOperative[operative.id] == outfit.id;
              final rarityAccent = _rarityColor(outfit.rarity);
              final statusTag = equipped
                  ? 'EQUIPPED'
                  : (owned
                      ? 'OWNED'
                      : (outfit.coinShop
                          ? '${outfit.coinCost} STAR BEANS'
                          : 'PACK DROP ONLY'));
              return ChoiceChip(
                // Visible equipped checkmark + volt label/border on the
                // dark chip surface (never a bare pill with no label).
                showCheckmark: true,
                checkmarkColor: AppColors.volt,
                label: Text(
                  '${outfit.name} · ${outfit.rarity.name.toUpperCase()} · $statusTag',
                  style: TextStyle(
                    color: equipped
                        ? AppColors.volt
                        : (owned
                            ? AppColors.textPrimary
                            : AppColors.textSecondary),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                side: BorderSide(
                  color: equipped
                      ? AppColors.volt
                      : (owned ? rarityAccent : AppColors.hairline),
                  width: 1,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                selected: equipped,
                onSelected: owned
                    ? (_) => onEquip(outfit.id, outfit.name)
                    : (outfit.coinShop
                        ? (_) => onBuyCoinOutfit(outfit)
                        : null),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
