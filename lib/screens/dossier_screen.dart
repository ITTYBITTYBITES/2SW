// Phase 2/3: Field Dossier (docs/01 §8). All seals and mastery bars are
// derived from lib/core — this screen only displays them.
// Telemetry renamed to CAREER STATS; duplicate inline Identity/Affinity
// controls replaced with a single trigger to the Identity modal sheet.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/game_state.dart';
import '../data/gear_catalog.dart';
import '../data/operatives.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/asset_resolver.dart';
import '../widgets/identity_sheet.dart';
import '../widgets/star_bean_icon.dart';
import '../widgets/ui_helpers.dart';

class DossierScreen extends StatefulWidget {
  final AppController controller;
  const DossierScreen({super.key, required this.controller});

  @override
  State<DossierScreen> createState() => _DossierScreenState();
}

class _DossierScreenState extends State<DossierScreen> {
  bool _settingsOpen = false;

  String _sealHint(StampId id, GameState state) {
    final accPct = (state.accuracy * 100).round();
    final colShown = state.byAttribute['color']?.shown ?? 0;
    final colAcc = (state.attributeAccuracy('color') * 100).round();
    final shpShown = state.byAttribute['shape']?.shown ?? 0;
    final shpAcc = (state.attributeAccuracy('shape') * 100).round();
    final dirShown = state.byAttribute['direction']?.shown ?? 0;
    final dirAcc = (state.attributeAccuracy('direction') * 100).round();
    return switch (id) {
      StampId.sharpEye => '85%+ / 20Q ($accPct%·${state.totalShown})',
      StampId.streakKeeper => 'STREAK ${state.bestStreak}/15',
      StampId.deepDiver => 'DEPTH ${state.bestDepth}/30',
      StampId.zeroBlink => '0-MISS ${state.zeroBlinkRuns}/1',
      StampId.colourWatch => '85%+ ($colAcc%·$colShown/30)',
      StampId.shapeEye => '85%+ ($shpAcc%·$shpShown/30)',
      StampId.directionSense => '85%+ ($dirAcc%·$dirShown/30)',
      StampId.multiCardMaster => 'DEPTH ${state.bestDepth}/26',
      StampId.caseAce => 'CASES ${state.casesCleared}/7',
      StampId.veteran => 'RUNS ${state.runsCompleted}/100',
      StampId.prestigeStar => 'XP ${state.xp}/100000',
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        final info = state.clearanceInfo;
        return Scaffold(
          backgroundColor: AppColors.canvas,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('FIELD DOSSIER',
                          style: Theme.of(context).textTheme.headlineLarge),
                      IconButton(
                        icon: const Icon(Icons.settings_outlined),
                        tooltip: 'Toggle Audio & Haptics',
                        onPressed: () =>
                            setState(() => _settingsOpen = !_settingsOpen),
                      ),
                    ],
                  ),
                  if (_settingsOpen)
                    _SettingsPanel(controller: widget.controller),
                  const SizedBox(height: AppSpacing.s16),
                  Center(
                    child: _XpRing(
                      fraction: info.nextThreshold == info.clearance.threshold
                          ? 0.0
                          : (state.xp - info.clearance.threshold) /
                              (info.nextThreshold - info.clearance.threshold),
                      label: '${info.clearance.name} · ${info.division}',
                      sublabel: '${state.xp} / ${info.nextThreshold}',
                      footlabel:
                          'XP TO ${info.nextThreshold == 0 ? '' : 'NEXT'}',
                    ),
                  ),
                  const SectionHeader('COMMENDATION SEALS'),
                  SizedBox(
                    height: 146,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: state.stamps.length,
                      itemBuilder: (context, index) {
                        final stamp = state.stamps[index];
                        final sealAsset = AssetResolver.resolveSeal(stamp.id);
                        return Padding(
                          padding: const EdgeInsets.only(right: AppSpacing.s12),
                          child: Container(
                            width: 102,
                            padding: const EdgeInsets.all(AppSpacing.s8),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: stamp.earned
                                    ? AppColors.gold
                                    : AppColors.hairline,
                                width: 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: stamp.earned
                                          ? AppColors.gold
                                          : AppColors.hairline,
                                      width: 1,
                                    ),
                                  ),
                                  child: ClipOval(
                                    child: sealAsset != null
                                        ? Image.asset(
                                            sealAsset,
                                            width: 48,
                                            height: 48,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, error, __) {
                                              AssetResolver.logLoadError(
                                                  sealAsset, error);
                                              return MonogramTile(
                                                label: stamp.name,
                                                color: stamp.earned
                                                    ? AppColors.gold
                                                    : AppColors.textSecondary,
                                                size: 48,
                                              );
                                            },
                                          )
                                        : MonogramTile(
                                            label: stamp.name,
                                            color: stamp.earned
                                                ? AppColors.gold
                                                : AppColors.textSecondary,
                                            size: 48,
                                          ),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.s8),
                                Text(
                                  stamp.name,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: stamp.earned
                                        ? AppColors.textPrimary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  stamp.earned
                                      ? 'UNLOCKED'
                                      : _sealHint(stamp.id, state),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w600,
                                    color: stamp.earned
                                        ? AppColors.volt
                                        : AppColors.textSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SectionHeader('COGNITIVE MASTERY'),
                  _MasteryRow(
                      label: 'COLOUR RECALL',
                      accuracy: state.attributeAccuracy('color'),
                      shown: state.byAttribute['color']?.shown ?? 0),
                  _MasteryRow(
                      label: 'SHAPE RECALL',
                      accuracy: state.attributeAccuracy('shape'),
                      shown: state.byAttribute['shape']?.shown ?? 0),
                  _MasteryRow(
                      label: 'DIRECTION RECALL',
                      accuracy: state.attributeAccuracy('direction'),
                      shown: state.byAttribute['direction']?.shown ?? 0),
                  const SectionHeader('CAREER STATS'),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.s16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.hairline, width: 1),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _Stat('BEST DEPTH', '${state.bestDepth}'),
                        _Stat('BEST STREAK', '${state.bestStreak}'),
                        _Stat('RUNS', '${state.runsCompleted}'),
                        _Stat('ACCURACY', '${(state.accuracy * 100).round()}%'),
                      ],
                    ),
                  ),
                  const SectionHeader('OPERATIVE DOSSIER & LORE'),
                  Builder(
                    builder: (context) {
                      final op = OperativesCatalog.profileFor(widget.controller.avatarId) ?? OperativesCatalog.seeded.operatives.first;
                      final equippedOptics = GearCatalog.seeded.items.firstWhere(
                        (i) => i.id == widget.controller.equippedGear['optics'],
                        orElse: () => GearCatalog.seeded.items.first,
                      );
                      final equippedRig = GearCatalog.seeded.items.firstWhere(
                        (i) => i.id == widget.controller.equippedGear['rig'],
                        orElse: () => GearCatalog.seeded.items[2],
                      );
                      final equippedFieldTag = GearCatalog.seeded.items.firstWhere(
                        (i) => i.id == widget.controller.equippedGear['fieldTag'],
                        orElse: () => GearCatalog.seeded.items[4],
                      );

                      return Container(
                        padding: const EdgeInsets.all(AppSpacing.s16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.hairline, width: 1),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('${op.name} // ${op.callsign}',
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    border: Border.all(color: AppColors.cyan),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(op.rarity, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: AppColors.cyan)),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.s8),
                            Text(op.bio, style: Theme.of(context).textTheme.bodyMedium),
                            const SizedBox(height: AppSpacing.s8),
                            Row(
                              children: [
                                Icon(Icons.bolt, size: 14, color: AppColors.volt),
                                const SizedBox(width: 4),
                                Text('PERK: ${op.perkTag}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.volt)),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.s12),
                            const Text('ACTIVE 3-SLOT LOADOUT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                            const SizedBox(height: AppSpacing.s4),
                            Text('• Optics: ${equippedOptics.name} (${equippedOptics.perkLabel})', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                            Text('• Rig: ${equippedRig.name} (${equippedRig.perkLabel})', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                            Text('• Field Tag: ${equippedFieldTag.name} (${equippedFieldTag.perkLabel})', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                            const SizedBox(height: AppSpacing.s16),
                            const Text('CLASSIFIED LOGS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                            const SizedBox(height: AppSpacing.s8),
                            for (final log in op.logEntries) ...[
                              Builder(
                                builder: (context) {
                                  final unlocked = widget.controller.isLogUnlocked(log.id);
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: AppSpacing.s8),
                                    padding: const EdgeInsets.all(AppSpacing.s12),
                                    decoration: BoxDecoration(
                                      color: AppColors.canvas,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: unlocked ? AppColors.volt : AppColors.hairline),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(log.title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                              const SizedBox(height: 2),
                                              Text(unlocked ? log.text : '████████████████████ (Depth ${log.milestoneDepth} required)',
                                                  style: TextStyle(fontSize: 11, color: unlocked ? AppColors.textPrimary : AppColors.textSecondary)),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: AppSpacing.s8),
                                        unlocked
                                          ? Text('DECLASSIFIED', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.volt))
                                          : OutlinedButton(
                                              onPressed: () async {
                                                final (success, msg) = await widget.controller.declassifyLog(log.id, log.unlockCostBeans);
                                                if (!context.mounted) return;
                                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                                              },
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text('DECLASSIFY (${log.unlockCostBeans})'),
                                                  const SizedBox(width: 4),
                                                  const StarBeanIcon(size: 12),
                                                ],
                                              ),
                                            ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                  const SectionHeader('IDENTITY'),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => showIdentitySheet(
                      context,
                      controller: widget.controller,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.s12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.hairline, width: 1),
                      ),
                      child: Row(
                        children: [
                          OperativeAvatarButton(
                            avatarId: widget.controller.avatarId,
                            callsign: state.callsign,
                            size: 40,
                            onTap: () => showIdentitySheet(
                              context,
                              controller: widget.controller,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.s12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  state.callsign,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'AFFINITY: ${state.affinity.name.toUpperCase()}',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                  color: AppColors.cyan, width: 1),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () => showIdentitySheet(
                              context,
                              controller: widget.controller,
                            ),
                            child: const Text('EDIT'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s24),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _XpRing extends StatelessWidget {
  final double fraction;
  final String label;
  final String sublabel;
  final String footlabel;
  const _XpRing({
    required this.fraction,
    required this.label,
    required this.sublabel,
    required this.footlabel,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 176,
      height: 176,
      child: CustomPaint(
        painter: _RingPainter(fraction: fraction.clamp(0.0, 1.0)),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700)),
              Text(
                sublabel,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(footlabel, style: Theme.of(context).textTheme.labelLarge),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;
  const _RingPainter({required this.fraction});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 8;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AppColors.hairline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    if (fraction > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        fraction * math.pi * 2,
        false,
        Paint()
          ..color = AppColors.cyan
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.fraction != fraction;
}

class _MasteryRow extends StatelessWidget {
  final String label;
  final double accuracy;
  final int shown;
  const _MasteryRow(
      {required this.label, required this.accuracy, required this.shown});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.s8),
      child: Row(
        children: [
          SizedBox(
              width: 140,
              child:
                  Text(label, style: Theme.of(context).textTheme.labelLarge)),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: accuracy.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: AppColors.surface,
                color: AppColors.cyan,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.s12),
          SizedBox(
            width: 48,
            child: Text(
              '${(accuracy * 100).round()}%',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              '($shown)',
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  const _Stat(this.label, this.value);

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: 9,
                  ),
            ),
          ],
        ),
      );
}

class _SettingsPanel extends StatelessWidget {
  final AppController controller;
  const _SettingsPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final settings = controller.state.settings;
    void update(AppSettings next) => controller.updateSettings(next);
    return Column(
      children: [
        const Hairline(),
        SwitchListTile(
          title: const Text('SOUND FX'),
          value: settings.soundFx,
          onChanged: (v) => update(AppSettings(
            soundFx: v,
            music: settings.music,
            sfxVolume: settings.sfxVolume,
            musicVolume: settings.musicVolume,
            vibration: settings.vibration,
          )),
        ),
        SwitchListTile(
          title: const Text('GAME MUSIC'),
          value: settings.music,
          onChanged: (v) => update(AppSettings(
            soundFx: settings.soundFx,
            music: v,
            sfxVolume: settings.sfxVolume,
            musicVolume: settings.musicVolume,
            vibration: settings.vibration,
          )),
        ),
        SwitchListTile(
          title: const Text('VIBRATION'),
          value: settings.vibration,
          onChanged: (v) => update(AppSettings(
            soundFx: settings.soundFx,
            music: settings.music,
            sfxVolume: settings.sfxVolume,
            musicVolume: settings.musicVolume,
            vibration: v,
          )),
        ),
        ListTile(
          title: const Text('SFX VOLUME'),
          trailing: SizedBox(
            width: 160,
            child: Row(
              children: [
                Expanded(
                  child: Slider(
                    value: settings.sfxVolume,
                    onChanged: (v) => update(AppSettings(
                      soundFx: settings.soundFx,
                      music: settings.music,
                      sfxVolume: v,
                      musicVolume: settings.musicVolume,
                      vibration: settings.vibration,
                    )),
                  ),
                ),
                Text(
                  '${(settings.sfxVolume * 100).round()}%',
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        ListTile(
          title: const Text('MUSIC VOLUME'),
          trailing: SizedBox(
            width: 160,
            child: Row(
              children: [
                Expanded(
                  child: Slider(
                    value: settings.musicVolume,
                    onChanged: (v) => update(AppSettings(
                      soundFx: settings.soundFx,
                      music: settings.music,
                      sfxVolume: settings.sfxVolume,
                      musicVolume: v,
                      vibration: settings.vibration,
                    )),
                  ),
                ),
                Text(
                  '${(settings.musicVolume * 100).round()}%',
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        const Hairline(),
      ],
    );
  }
}

/// Real settings sheet (Hub gear icon): reuses the Dossier
/// [_SettingsPanel] controls (SFX/music/haptics + volumes), plus
/// Restore Purchases and a version/credits line. Reset Progress is
/// intentionally not offered here (no core schema change).
Future<void> showSettingsSheet(
    BuildContext context, AppController controller) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    builder: (sheetContext) {
      var restoring = false;
      return StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.s16, AppSpacing.s24, AppSpacing.s16, AppSpacing.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionHeader('SETTINGS'),
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) =>
                      _SettingsPanel(controller: controller),
                ),
                ListTile(
                  title: const Text('RESTORE PURCHASES'),
                  subtitle:
                      const Text('Re-apply Play purchases on this device'),
                  trailing: restoring
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.restore),
                  onTap: restoring
                      ? null
                      : () async {
                          setSheetState(() => restoring = true);
                          await controller.restorePurchases();
                          if (!context.mounted) return;
                          setSheetState(() => restoring = false);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Purchases restored.')),
                          );
                        },
                ),
                const Hairline(),
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.s8),
                  child: Text(
                    // Keep in sync with pubspec.yaml version.
                    'Second Witness v4.0.0+400 · ITTYBITTYBITES',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
