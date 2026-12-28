// Shared asset key resolver with explicit unresolved-key logging.
// Maps logical IDs from lib/core to bundled files under assets/ matching
// pubspec.yaml and assets/manifest.json. Never silently falls back without
// logging the exact unresolved key once.

import 'package:flutter/foundation.dart';

import '../core/game_state.dart';

abstract final class AssetResolver {
  static final Set<String> _loggedMismatches = {};

  static void logMismatch(String key, {String? reason}) {
    final token = reason == null ? key : '$key ($reason)';
    if (_loggedMismatches.add(token)) {
      debugPrint(
        '[AssetKeyMismatch] Unresolved asset key: "$key"${reason == null ? '' : ' — $reason'}',
      );
    }
  }

  static void logLoadError(String key, Object error) {
    debugPrint('[AssetKeyMismatch] Failed to load asset "$key": $error');
  }

  static const Map<String, String> _operativePortraitMap = {
    'operative_01': 'assets/roster/op_01.png',
    'operative_02': 'assets/roster/op_02.png',
    'operative_03': 'assets/roster/op_03.png',
    'operative_04': 'assets/roster/op_04.png',
    'operative_05': 'assets/roster/op_05.png',
    'op_01': 'assets/roster/op_01.png',
    'op_02': 'assets/roster/op_02.png',
    'op_03': 'assets/roster/op_03.png',
    'op_04': 'assets/roster/op_04.png',
    'op_05': 'assets/roster/op_05.png',
  };

  // Labels mirror OperativesCatalog profile names (data/operatives.dart
  // is the canonical name source; keep these in sync — the identity
  // picker and the Dossier must show the same name per operative).
  static const List<({String id, String label, String assetPath})>
      selectableAvatars = [
    (id: 'op_01', label: 'WITNESS', assetPath: 'assets/roster/op_01.png'),
    (id: 'op_02', label: 'CHROMA', assetPath: 'assets/roster/op_02.png'),
    (id: 'op_03', label: 'GEOMETRY', assetPath: 'assets/roster/op_03.png'),
    (id: 'op_04', label: 'VECTOR', assetPath: 'assets/roster/op_04.png'),
    (id: 'op_05', label: 'KINETIC', assetPath: 'assets/roster/op_05.png'),
  ];

  /// Exact outfit PNGs currently bundled under assets/roster/.
  static const Map<String, String> _bundledOutfitMap = {
    'outfit_field_jacket': 'assets/roster/outfit_field_jacket.png',
    'outfit_signal_shell': 'assets/roster/outfit_signal_shell.png',
    'outfit_phantom_cloak': 'assets/roster/outfit_phantom_cloak.png',
    'outfit_director_coat': 'assets/roster/outfit_director_coat.png',
    'outfit_tac_glasses': 'assets/roster/outfit_tac_glasses.png',
    'outfit_scan_visor': 'assets/roster/outfit_scan_visor.png',
    'outfit_prism_mask': 'assets/roster/outfit_prism_mask.png',
    'outfit_oracle_visor': 'assets/roster/outfit_oracle_visor.png',
    'outfit_comms_harness': 'assets/roster/outfit_comms_harness.png',
    'outfit_optic_rig': 'assets/roster/outfit_optic_rig.png',
    'outfit_tether_rig': 'assets/roster/outfit_tether_rig.png',
    'outfit_warden_rig': 'assets/roster/outfit_warden_rig.png',
    // Starter catalog outfit IDs mapped to bundled outfit PNGs on disk.
    'volt_starter': 'assets/roster/outfit_field_jacket.png',
    'cyan_halo': 'assets/roster/outfit_scan_visor.png',
    'chroma_volt': 'assets/roster/outfit_signal_shell.png',
    'chroma_gold': 'assets/roster/outfit_comms_harness.png',
    'geometry_ice': 'assets/roster/outfit_optic_rig.png',
    'geometry_violet': 'assets/roster/outfit_tac_glasses.png',
    'vector_crimson': 'assets/roster/outfit_phantom_cloak.png',
    'vector_chronos': 'assets/roster/outfit_tether_rig.png',
    'coin_frame_operative_02': 'assets/roster/outfit_warden_rig.png',
  };

  static const Map<StampId, String> _sealMap = {
    StampId.sharpEye: 'assets/seals/seal_sharp_eye.png',
    StampId.streakKeeper: 'assets/seals/seal_streak_keeper.png',
    StampId.deepDiver: 'assets/seals/seal_deep_diver.png',
    StampId.zeroBlink: 'assets/seals/seal_zero_blink.png',
    StampId.colourWatch: 'assets/seals/seal_colour_watch.png',
    StampId.shapeEye: 'assets/seals/seal_shape_eye.png',
    StampId.directionSense: 'assets/seals/seal_direction_sense.png',
    StampId.multiCardMaster: 'assets/seals/seal_multi_card_master.png',
    StampId.caseAce: 'assets/seals/seal_case_ace.png',
    StampId.veteran: 'assets/seals/seal_veteran.png',
    StampId.prestigeStar: 'assets/seals/seal_prestige_star.png',
  };

  static const Map<String, String> _lensSwatchMap = {
    'volt': 'assets/swatches/swatch_volt.png',
    'cyan': 'assets/swatches/swatch_cyan.png',
    'gold': 'assets/swatches/swatch_gold.png',
    'violet': 'assets/swatches/swatch_violet.png',
    'crimson': 'assets/swatches/swatch_crimson.png',
    'solaris': 'assets/swatches/swatch_solaris.png',
    'chronos': 'assets/swatches/swatch_chronos.png',
    'ice': 'assets/swatches/swatch_ice.png',
  };

  static const Map<String, String> _modalAssetMap = {
    'crate_reward': 'assets/modals/crate_reward.png',
    'briefcase': 'assets/modals/crate_reward.png',
    'envelope_classified': 'assets/modals/envelope_classified.png',
    'frame_first_witness': 'assets/modals/frame_first_witness.png',
    'frame_seven_day': 'assets/modals/frame_seven_day.png',
    'frame_thirty_day': 'assets/modals/frame_thirty_day.png',
  };

  static String? resolveModal(String key) {
    final normalized = key.trim();
    if (_modalAssetMap.containsKey(normalized)) {
      return _modalAssetMap[normalized];
    }
    if (_modalAssetMap.values.contains(normalized)) {
      return normalized;
    }
    logMismatch(normalized, reason: 'missing from modal asset lookup map');
    return null;
  }

  static const Map<String, String> _operativeBaseMap = {
    'operative_01': 'assets/roster/op_01_base.png',
    'operative_02': 'assets/roster/op_02_base.png',
    'operative_03': 'assets/roster/op_03_base.png',
    'operative_04': 'assets/roster/op_04_base.png',
    'operative_05': 'assets/roster/op_05_base.png',
    'op_01': 'assets/roster/op_01_base.png',
    'op_02': 'assets/roster/op_02_base.png',
    'op_03': 'assets/roster/op_03_base.png',
    'op_04': 'assets/roster/op_04_base.png',
    'op_05': 'assets/roster/op_05_base.png',
  };

  /// Base portrait underneath equipped layers. When [equippedOutfitId]
  /// is set, returns the `op_0X_base.png` layer (the outfit PNG is
  /// composited on top by callers via [resolveOutfit]); otherwise the
  /// flat portrait.
  static String? resolveOperativePortrait(
    String operativeId, {
    String? equippedOutfitId,
  }) {
    if (equippedOutfitId != null && equippedOutfitId.isNotEmpty) {
      final base = _operativeBaseMap[operativeId];
      if (base != null) return base;
      logMismatch(
        'assets/roster/${operativeId}_base.png',
        reason: 'operative ID not found in base-portrait lookup map',
      );
    }
    final resolved = _operativePortraitMap[operativeId];
    if (resolved == null) {
      logMismatch(
        'assets/roster/$operativeId.png',
        reason: 'operative ID not found in portrait lookup map',
      );
    }
    return resolved;
  }

  static String? resolveOutfit(String outfitId) {
    final resolved = _bundledOutfitMap[outfitId];
    if (resolved == null) {
      logMismatch(
        'assets/roster/$outfitId.png',
        reason: 'outfit ID has no matching bundled PNG in assets/roster/',
      );
    }
    return resolved;
  }

  static String? resolveSeal(StampId id) {
    final resolved = _sealMap[id];
    if (resolved == null) {
      logMismatch(
        'assets/seals/seal_${id.name}.png',
        reason: 'stamp ID not found in seal lookup map',
      );
    }
    return resolved;
  }

  static String? resolveLensSwatch(String themeId) {
    final resolved = _lensSwatchMap[themeId];
    if (resolved == null) {
      logMismatch(
        'assets/swatches/swatch_$themeId.png',
        reason: 'theme ID not found in swatch lookup map',
      );
    }
    return resolved;
  }
}
