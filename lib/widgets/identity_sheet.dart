// Identity modal sheet: Callsign + Save, operative avatar picker, and Affinity selector.
// Keeps the 3-tab bottom bar intact and preserves GameState schema.

import 'package:flutter/material.dart';

import '../core/game_state.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'asset_resolver.dart';
import 'ui_helpers.dart';

Future<void> showIdentitySheet(
  BuildContext context, {
  required AppController controller,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      side: BorderSide(color: AppColors.hairline, width: 1),
    ),
    builder: (_) => _IdentitySheet(controller: controller),
  );
}

class OperativeAvatarButton extends StatelessWidget {
  final String avatarId;
  final String callsign;
  final double size;

  /// Null = display-only (no tap affordance). Callers that show the
  /// button inside the picker itself must pass null, not an empty
  /// callback that looks tappable but does nothing.
  final VoidCallback? onTap;

  const OperativeAvatarButton({
    super.key,
    required this.avatarId,
    required this.callsign,
    this.onTap,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    final assetPath = AssetResolver.resolveOperativePortrait(avatarId);
    return Tooltip(
      message: 'Identity — $callsign',
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppColors.surface,
            border: Border.all(color: AppColors.cyan, width: 1),
          ),
          child: ClipOval(
            child: assetPath != null
                ? Image.asset(
                    assetPath,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    errorBuilder: (_, error, __) {
                      AssetResolver.logLoadError(assetPath, error);
                      return MonogramTile(
                        label: callsign,
                        color: AppColors.cyan,
                        size: size,
                      );
                    },
                  )
                : MonogramTile(
                    label: callsign,
                    color: AppColors.cyan,
                    size: size,
                  ),
          ),
        ),
      ),
    );
  }
}

class _IdentitySheet extends StatefulWidget {
  final AppController controller;
  const _IdentitySheet({required this.controller});

  @override
  State<_IdentitySheet> createState() => _IdentitySheetState();
}

class _IdentitySheetState extends State<_IdentitySheet> {
  late final TextEditingController _callsignController;
  String? _statusMessage;
  bool _statusError = false;

  @override
  void initState() {
    super.initState();
    _callsignController =
        TextEditingController(text: widget.controller.state.callsign);
  }

  @override
  void dispose() {
    _callsignController.dispose();
    super.dispose();
  }

  Future<void> _saveCallsign() async {
    final trimmed = _callsignController.text.trim();
    // Docs/02 §1: 3–16 chars, letters/digits/underscore, once per UTC day.
    if (trimmed.length < 3 || trimmed.length > 16) {
      setState(() {
        _statusMessage =
            'CALLSIGN MUST BE 3–16 CHARACTERS (LETTERS, DIGITS, UNDERSCORE)';
        _statusError = true;
      });
      return;
    }
    if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(trimmed)) {
      setState(() {
        _statusMessage =
            'CALLSIGN MAY ONLY USE LETTERS, DIGITS AND UNDERSCORE';
        _statusError = true;
      });
      return;
    }
    if (widget.controller.callsignChangedToday) {
      setState(() {
        _statusMessage =
            'CALLSIGN ALREADY CHANGED TODAY — TRY AGAIN TOMORROW (UTC)';
        _statusError = true;
      });
      return;
    }
    final saved = await widget.controller.updateCallsign(trimmed);
    if (!mounted) return;
    if (!saved) {
      setState(() {
        _statusMessage =
            'CALLSIGN REJECTED — CHECK LENGTH, CHARACTERS OR DAILY LIMIT';
        _statusError = true;
      });
      return;
    }
    _callsignController.text = widget.controller.state.callsign;
    setState(() {
      _statusMessage = 'SAVED: ${widget.controller.state.callsign}';
      _statusError = false;
    });
  }

  Future<void> _selectAvatar(String id, String label) async {
    await widget.controller.updateAvatar(id);
    if (!mounted) return;
    setState(() {
      _statusMessage = 'AVATAR SET: $label';
      _statusError = false;
    });
  }

  Future<void> _selectAffinity(Affinity affinity) async {
    await widget.controller.updateAffinity(affinity);
    if (!mounted) return;
    setState(() {
      _statusMessage = 'AFFINITY SET: ${affinity.name.toUpperCase()}';
      _statusError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.state;
    final avatarId = widget.controller.avatarId;
    final clearance = state.clearanceInfo;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.s24,
          AppSpacing.s24,
          AppSpacing.s24,
          AppSpacing.s24 + bottomInset,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // Display-only header portrait (picker is below);
                  // no empty tap affordance.
                  OperativeAvatarButton(
                    avatarId: avatarId,
                    callsign: state.callsign,
                    size: 52,
                  ),
                  const SizedBox(width: AppSpacing.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('OPERATIVE IDENTITY',
                            style: Theme.of(context).textTheme.labelLarge),
                        Text(
                          '${state.callsign} // ${clearance.clearance.name} · ${clearance.division}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.s16),
              Divider(height: 1, color: AppColors.hairline),
              const SizedBox(height: AppSpacing.s16),
              Text('CALLSIGN', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: AppSpacing.s8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _callsignController,
                      maxLength: 16,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'WITNESS',
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.hairline),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.cyan),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.s12,
                          vertical: AppSpacing.s12,
                        ),
                      ),
                      onSubmitted: (_) => _saveCallsign(),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s8),
                  FilledButton(
                    onPressed: _saveCallsign,
                    child: const Text('SAVE'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.s16),
              Text('OPERATIVE PORTRAIT',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: AppSpacing.s8),
              Wrap(
                spacing: AppSpacing.s12,
                runSpacing: AppSpacing.s8,
                children: AssetResolver.selectableAvatars.map((avatar) {
                  final selected = avatarId == avatar.id;
                  return InkWell(
                    onTap: () => _selectAvatar(avatar.id, avatar.label),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 60,
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.s8,
                        horizontal: AppSpacing.s4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.canvas,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? AppColors.volt : AppColors.hairline,
                          width: 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          ClipOval(
                            child: Image.asset(
                              avatar.assetPath,
                              width: 40,
                              height: 40,
                              fit: BoxFit.cover,
                              errorBuilder: (_, error, __) {
                                AssetResolver.logLoadError(
                                    avatar.assetPath, error);
                                return MonogramTile(
                                  label: avatar.label,
                                  color: selected
                                      ? AppColors.volt
                                      : AppColors.textSecondary,
                                  size: 40,
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s4),
                          Text(
                            avatar.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? AppColors.volt
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: AppSpacing.s16),
              Text('AFFINITY (PACK WEIGHT ×2)',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: AppSpacing.s8),
              Wrap(
                spacing: AppSpacing.s8,
                runSpacing: AppSpacing.s4,
                children: Affinity.values.map((affinity) {
                  final selected = state.affinity == affinity;
                  return ChoiceChip(
                    label: Text(affinity.name.toUpperCase()),
                    selected: selected,
                    onSelected: (_) => _selectAffinity(affinity),
                  );
                }).toList(),
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: AppSpacing.s12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s12,
                    vertical: AppSpacing.s8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.canvas,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _statusError ? AppColors.crimson : AppColors.volt,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _statusError ? AppColors.crimson : AppColors.volt,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
