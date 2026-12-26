// Phase 1 core: calculated card-pack drops. Pure Dart.
// Docs: 02_ROSTER_AND_COSMETICS.md §3-4. Packs are earned, never sold.
// LOCKED: PITY_EPIC_THRESHOLD = 25; coin-shop outfits never drop from packs.

import 'dart:math' as math;

import 'game_state.dart';
import 'roster_catalog.dart';

/// Single configurable pity constant (docs/02 §3).
const int pityEpicThreshold = 25;
const int pityRareThreshold = 10;

enum PackSource { daily, casePack, depth, comeback, streak7 }

class PackResult {
  final PackSource source;
  final Outfit outfit;
  final bool wasDuplicate;
  final int dustGained;
  final int coinsGained;
  final int pityNoRareAfter;
  final int pityNoEpicAfter;

  const PackResult({
    required this.source,
    required this.outfit,
    required this.wasDuplicate,
    required this.dustGained,
    required this.coinsGained,
    required this.pityNoRareAfter,
    required this.pityNoEpicAfter,
  });
}

class PackEngine {
  final RosterCatalog catalog;
  final math.Random _rng;

  PackEngine({required this.catalog, math.Random? rng})
      : _rng = rng ?? math.Random();

  static int dustValueFor(Rarity rarity) => switch (rarity) {
        Rarity.common => 10,
        Rarity.rare => 25,
        Rarity.epic => 50,
        Rarity.legendary => 100,
      };

  static int coinBonusFor(Rarity rarity) => switch (rarity) {
        Rarity.common => 5,
        Rarity.rare => 15,
        Rarity.epic => 25,
        Rarity.legendary => 50,
      };

  static int forgeCostFor(Rarity rarity) => switch (rarity) {
        Rarity.common => 50,
        Rarity.rare => 125,
        Rarity.epic => 250,
        Rarity.legendary => 500,
      };

  /// Base rarity weights (docs/02 §3): COMMON 55 / RARE 32 / EPIC 11 / LEG 2.
  Rarity _rollRarity(int pityNoRare, int pityNoEpic) {
    Rarity? minimum;
    if (pityNoEpic >= pityEpicThreshold) {
      minimum = Rarity.epic; // Epic guarantee takes precedence.
    } else if (pityNoRare >= pityRareThreshold) {
      minimum = Rarity.rare;
    }
    final allowed = Rarity.values
        .where((r) => minimum == null || r.rank >= minimum.rank)
        .toList();
    const weights = {
      Rarity.common: 55.0,
      Rarity.rare: 32.0,
      Rarity.epic: 11.0,
      Rarity.legendary: 2.0,
    };
    return _weightedPick(allowed, (r) => weights[r]!, _rng);
  }

  /// Open one pack. [source] is recorded only; the roll is identical for
  /// every source (including the 7-day streak bonus pack).
  PackResult openPack(GameState state, PackSource source) {
    final rarity = _rollRarity(state.pityNoRare, state.pityNoEpic);
    final candidates =
        catalog.packOutfits.where((o) => o.rarity == rarity).toList();
    assert(candidates.isNotEmpty, 'catalog has no pack outfits for $rarity');
    final outfit = _weightedPick(
      candidates,
      (o) {
        var weight = 1.0;
        final op = catalog.operativeById(o.operativeId);
        if (op != null &&
            op.affinity != null &&
            op.affinity == state.affinity) {
          weight *= 2.0; // affinity weighting
        }
        if (op != null &&
            !catalog.isSetComplete(state, op.id) &&
            catalog.isUnlocked(state, op.id)) {
          weight *= 1.5; // set-completion bias
        }
        return weight;
      },
      _rng,
    );
    final wasDuplicate = state.ownsOutfit(outfit.id);
    final pityNoRareAfter =
        rarity.rank >= Rarity.rare.rank ? 0 : state.pityNoRare + 1;
    final pityNoEpicAfter =
        rarity.rank >= Rarity.epic.rank ? 0 : state.pityNoEpic + 1;
    return PackResult(
      source: source,
      outfit: outfit,
      wasDuplicate: wasDuplicate,
      dustGained: wasDuplicate ? dustValueFor(rarity) : 0,
      coinsGained: coinBonusFor(rarity),
      pityNoRareAfter: pityNoRareAfter,
      pityNoEpicAfter: pityNoEpicAfter,
    );
  }

  /// Apply a pack result to state (new outfit, or Dust on duplicate).
  GameState applyPackResult(GameState state, PackResult result) {
    final owned = result.wasDuplicate
        ? state.ownedOutfitIds
        : [...state.ownedOutfitIds, result.outfit.id];
    return state.copyWith(
      ownedOutfitIds: owned,
      coins: state.coins + result.coinsGained,
      dust: state.dust + result.dustGained,
      pityNoRare: result.pityNoRareAfter,
      pityNoEpic: result.pityNoEpicAfter,
    );
  }

  /// Forge a random unowned piece of a chosen rarity. Never produces a
  /// duplicate, never sells a specific piece. Null on failure.
  Outfit? forge(GameState state, Rarity rarity) {
    final cost = forgeCostFor(rarity);
    if (state.dust < cost) return null;
    final candidates = catalog.packOutfits
        .where((o) => o.rarity == rarity && !state.ownsOutfit(o.id))
        .toList();
    if (candidates.isEmpty) return null;
    return _weightedPick<Outfit>(candidates, (Outfit o) {
      final op = catalog.operativeById(o.operativeId);
      if (op != null && !catalog.isSetComplete(state, op.id)) return 1.5;
      return 1.0;
    }, _rng);
  }

  GameState applyForge(GameState state, Outfit forged) => state.copyWith(
        ownedOutfitIds: [...state.ownedOutfitIds, forged.id],
        dust: state.dust - forgeCostFor(forged.rarity),
      );

  static T _weightedPick<T>(
      List<T> items, double Function(T) weight, math.Random rng) {
    final total = items.fold<double>(0, (sum, i) => sum + weight(i));
    var roll = rng.nextDouble() * total;
    for (final item in items) {
      roll -= weight(item);
      if (roll <= 0) return item;
    }
    return items.last;
  }
}
