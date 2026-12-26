// Phase 1 core: billing product catalog + entitlement application.
// Pure Dart — no Play Billing SDK yet (Phase 3). Prices are NEVER
// hardcoded here: they are fetched from Play at runtime and only
// displayed via ProductDetails. The anchor labels below are docs only.
// Docs: 04_MONETIZATION_AND_STATE.md §1, §5.

import 'game_state.dart';

enum ProductType { nonConsumable, subscription }

class StoreProduct {
  final String id;
  final String displayName;
  final ProductType type;
  final String anchorLabel; // Play Console anchor, for docs/fallback text
  const StoreProduct({
    required this.id,
    required this.displayName,
    required this.type,
    required this.anchorLabel,
  });
}

class BillingCatalog {
  static const List<StoreProduct> products = [
    StoreProduct(
      id: 'remove_ads',
      displayName: 'Remove Ads',
      type: ProductType.nonConsumable,
      anchorLabel: r'$3.99 · forced ads only · lifetime',
    ),
    StoreProduct(
      id: 'season_pass',
      displayName: 'Season Pass',
      type: ProductType.subscription,
      anchorLabel: r'$5.99 / 3 months · 2× XP + skins · no interstitials',
    ),
    StoreProduct(
      id: 'directors_access',
      displayName: "Director's Access",
      type: ProductType.nonConsumable,
      anchorLabel: r'$14.99 anchor (promo $7.99–$9.99) · fully ad-free',
    ),
  ];

  static StoreProduct? byId(String id) {
    for (final p in products) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// A product as returned by the store at runtime. [priceLabel] is the
/// localized price fetched from Play — it is never a constant in code.
class StoreProductDetails {
  final StoreProduct product;
  final String priceLabel;
  const StoreProductDetails({
    required this.product,
    required this.priceLabel,
  });

  String get id => product.id;
  bool get isSubscription => product.type == ProductType.subscription;
}

/// Phase 3 adapter boundary (pure Dart, no SDK imports).
///
/// Phase 3 implements this with `in_app_purchase` in a Flutter-layer
/// adapter (e.g. `lib/services/play_billing_gateway.dart`). On purchase
/// completion / restore, the adapter calls the pure state hooks
/// [applyPurchase] / [applyRestore] — the engine and game_state never
/// import the billing SDK, so Phase 3 needs no rewrite of state logic.
abstract class BillingGateway {
  Future<void> initialize();
  Future<List<StoreProductDetails>> queryProducts();
  Future<void> purchase(String productId);
  Future<void> restorePurchases();
}

/// Phase 1 implementation: reports no products, performs no purchases.
/// Safe default for tests and for the Web build (no Play Billing there).
class NoOpBillingGateway implements BillingGateway {
  final List<String> requestedPurchases = [];
  bool restoreRequested = false;

  @override
  Future<void> initialize() async {}

  @override
  Future<List<StoreProductDetails>> queryProducts() async => const [];

  @override
  Future<void> purchase(String productId) async {
    requestedPurchases.add(productId);
  }

  @override
  Future<void> restorePurchases() async {
    restoreRequested = true;
  }
}

/// Applies a confirmed purchase to state. Phase 3 calls this after
/// Play Billing acknowledgement; Phase 1 tests exercise it directly.
GameState applyPurchase(GameState state, String productId, DateTime now) {
  switch (productId) {
    case 'directors_access':
      return state.purchaseDirectorsAccess();
    case 'remove_ads':
      return state.purchaseRemoveAds();
    case 'season_pass':
      return state.purchaseSeasonPass(now);
    default:
      return state;
  }
}

/// Restore: re-apply every active purchase reported by Play. Idempotent.
GameState applyRestore(
    GameState state, Iterable<String> activeProductIds, DateTime now) {
  var next = state;
  for (final id in activeProductIds) {
    if (BillingCatalog.byId(id) != null) next = applyPurchase(next, id, now);
  }
  return next;
}

/// Supersession guard: never sell remove_ads after directors_access,
/// and never sell season_pass after directors_access.
bool canSell(GameState state, String productId) => state.canSell(productId);
