// Phase 1 core: manifest-driven roster catalog. Pure Dart.
// Adding an operative/outfit is one entry here (later: manifest.json)
// plus one asset — no screen or state-shape change. Docs/02 §2.

import 'game_state.dart';

enum Rarity { common, rare, epic, legendary }

enum CatalogSort { name, rarity, setCompletion, recentlyUnlocked }

extension RarityOrder on Rarity {
  int get rank => index; // common < rare < epic < legendary
}

class Outfit {
  final String id;
  final String operativeId;
  final String name;
  final Rarity rarity;
  final bool coinShop; // LOCKED: coin-shop is a separate subset (docs/02 §6)
  final int coinCost;

  const Outfit({
    required this.id,
    required this.operativeId,
    required this.name,
    required this.rarity,
    this.coinShop = false,
    this.coinCost = 0,
  });
}

class Operative {
  final String id;
  final String name;
  final Affinity? affinity; // null = GENERAL
  final Rarity rarity;
  final List<String> outfitIds;

  const Operative({
    required this.id,
    required this.name,
    required this.affinity,
    required this.rarity,
    required this.outfitIds,
  });
}

class RosterCatalog {
  final List<Operative> operatives;
  final List<Outfit> outfits;

  const RosterCatalog({required this.operatives, required this.outfits});

  static const starter = RosterCatalog(
    operatives: [
      Operative(
        id: 'operative_01',
        name: 'WITNESS',
        affinity: null,
        rarity: Rarity.common,
        outfitIds: ['volt_starter', 'cyan_halo'],
      ),
      Operative(
        id: 'operative_02',
        name: 'CHROMA',
        affinity: Affinity.color,
        rarity: Rarity.rare,
        outfitIds: ['chroma_volt', 'chroma_gold'],
      ),
      Operative(
        id: 'operative_03',
        name: 'GEOMETRY',
        affinity: Affinity.shape,
        rarity: Rarity.rare,
        outfitIds: ['geometry_ice', 'geometry_violet'],
      ),
      Operative(
        id: 'operative_04',
        name: 'VECTOR',
        affinity: Affinity.direction,
        rarity: Rarity.epic,
        outfitIds: ['vector_crimson', 'vector_chronos'],
      ),
    ],
    outfits: [
      Outfit(
          id: 'volt_starter',
          operativeId: 'operative_01',
          name: 'Volt Starter',
          rarity: Rarity.common),
      Outfit(
          id: 'cyan_halo',
          operativeId: 'operative_01',
          name: 'Cyan Halo',
          rarity: Rarity.rare),
      Outfit(
          id: 'chroma_volt',
          operativeId: 'operative_02',
          name: 'Chroma Volt',
          rarity: Rarity.rare),
      Outfit(
          id: 'chroma_gold',
          operativeId: 'operative_02',
          name: 'Chroma Gold',
          rarity: Rarity.common),
      Outfit(
          id: 'geometry_ice',
          operativeId: 'operative_03',
          name: 'Geometry Ice',
          rarity: Rarity.rare),
      Outfit(
          id: 'geometry_violet',
          operativeId: 'operative_03',
          name: 'Geometry Violet',
          rarity: Rarity.common),
      Outfit(
          id: 'vector_crimson',
          operativeId: 'operative_04',
          name: 'Vector Crimson',
          rarity: Rarity.epic),
      Outfit(
          id: 'vector_chronos',
          operativeId: 'operative_04',
          name: 'Vector Chronos',
          rarity: Rarity.common,
          coinShop: true,
          coinCost: 300),
      // Coin-shop only piece: never appears in a pack roll.
      Outfit(
          id: 'coin_frame_operative_02',
          operativeId: 'operative_02',
          name: 'Coin Shop Frame',
          rarity: Rarity.rare,
          coinShop: true,
          coinCost: 200),
    ],
  );

  Outfit? outfitById(String id) {
    for (final o in outfits) {
      if (o.id == id) return o;
    }
    return null;
  }

  Operative? operativeById(String id) {
    for (final o in operatives) {
      if (o.id == id) return o;
    }
    return null;
  }

  /// Pack-eligible outfits: everything except the coin-shop subset.
  List<Outfit> get packOutfits => outfits.where((o) => !o.coinShop).toList();

  bool isUnlocked(GameState state, String operativeId) =>
      operativeById(operativeId)?.outfitIds.any(state.ownsOutfit) ?? false;

  bool isSetComplete(GameState state, String operativeId) {
    final op = operativeById(operativeId);
    if (op == null || op.outfitIds.isEmpty) return false;
    return op.outfitIds.every(state.ownsOutfit);
  }

  double setCompletion(GameState state, String operativeId) {
    final op = operativeById(operativeId);
    if (op == null || op.outfitIds.isEmpty) return 0.0;
    final owned = op.outfitIds.where(state.ownsOutfit).length;
    return owned / op.outfitIds.length;
  }

  List<Operative> sortOperatives(GameState state, CatalogSort sort) {
    final list = List<Operative>.from(operatives);
    switch (sort) {
      case CatalogSort.name:
        list.sort((a, b) => a.name.compareTo(b.name));
      case CatalogSort.rarity:
        list.sort((a, b) => b.rarity.rank.compareTo(a.rarity.rank));
      case CatalogSort.setCompletion:
        list.sort((a, b) =>
            setCompletion(state, b.id).compareTo(setCompletion(state, a.id)));
      case CatalogSort.recentlyUnlocked:
        // Unlocked first, then by manifest order (stable proxy for recency
        // until per-outfit unlock timestamps are added in Phase 2).
        list.sort((a, b) => (isUnlocked(state, b.id) ? 1 : 0)
            .compareTo(isUnlocked(state, a.id) ? 1 : 0));
    }
    return list;
  }
}
