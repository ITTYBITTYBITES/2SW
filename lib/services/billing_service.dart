// Phase 3: Live Play Billing Adapter implementing BillingGateway.
// Prices fetched at runtime from Play; never hardcoded.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../core/billing_service.dart';

class PlayBillingGateway implements BillingGateway {
  final InAppPurchase _iap = InAppPurchase.instance;
  bool _available = false;
  final Map<String, ProductDetails> _productDetailsMap = {};

  /// Confirmed-purchase / restore callbacks wired by AppController.
  /// The pure applyPurchase/applyRestore hooks live in lib/core; this
  /// adapter only reports Play-confirmed product ids to them.
  void Function(String productId)? onPurchaseConfirmed;
  void Function(List<String> productIds)? onPurchasesRestored;

  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  final List<String> _restoredProductIds = [];
  Completer<void>? _restoreCompleter;

  List<String> get restoredProductIds =>
      List<String>.unmodifiable(_restoredProductIds);

  @override
  Future<void> initialize() async {
    _available = await _iap.isAvailable();
    if (!_available) return;

    const ids = {'remove_ads', 'season_pass', 'directors_access'};
    final response = await _iap.queryProductDetails(ids);
    for (final details in response.productDetails) {
      _productDetailsMap[details.id] = details;
    }

    await _purchaseSub?.cancel();
    _purchaseSub = _iap.purchaseStream.listen(
      (purchases) {
        final restoredBatch = <String>[];
        for (final purchase in purchases) {
          if (purchase.status == PurchaseStatus.purchased ||
              purchase.status == PurchaseStatus.restored) {
            if (purchase.pendingCompletePurchase) {
              _iap.completePurchase(purchase);
            }
            if (purchase.status == PurchaseStatus.purchased) {
              onPurchaseConfirmed?.call(purchase.productID);
            } else {
              restoredBatch.add(purchase.productID);
              if (!_restoredProductIds.contains(purchase.productID)) {
                _restoredProductIds.add(purchase.productID);
              }
            }
          } else if (purchase.status == PurchaseStatus.error) {
            debugPrint(
                '[PlayBilling] Purchase stream error for ${purchase.productID}: ${purchase.error}');
          }
        }
        if (restoredBatch.isNotEmpty) {
          onPurchasesRestored?.call(restoredBatch);
          final completer = _restoreCompleter;
          if (completer != null && !completer.isCompleted) {
            completer.complete();
          }
        }
      },
      onError: (Object error) {
        debugPrint('[PlayBilling] Purchase stream failed: $error');
      },
    );
  }

  Future<void> dispose() async {
    await _purchaseSub?.cancel();
    _purchaseSub = null;
  }

  @override
  Future<List<StoreProductDetails>> queryProducts() async {
    return BillingCatalog.products.map((product) {
      final details = _productDetailsMap[product.id];
      return StoreProductDetails(
        product: product,
        // No runtime price fetched (store unavailable): report an empty
        // label so callers can hide the price instead of showing the
        // hardcoded anchor label as if it were a live Play price.
        priceLabel: details?.price ?? '',
      );
    }).toList();
  }

  @override
  Future<void> purchase(String productId) async {
    if (!_available) {
      if (kDebugMode) {
        debugPrint(
            '[PlayBilling Gateway] IAP unavailable in debug mode; test entitlement toggle enabled for $productId');
      }
      return;
    }
    final details = _productDetailsMap[productId];
    if (details == null) return;
    final purchaseParam = PurchaseParam(productDetails: details);
    await _iap.buyNonConsumable(purchaseParam: purchaseParam);
  }

  @override
  Future<void> restorePurchases() async {
    if (!_available) return;
    _restoreCompleter = Completer<void>();
    await _iap.restorePurchases();
    // Restored purchases arrive asynchronously on purchaseStream; wait
    // briefly for that batch, but never block forever when the user
    // owns nothing (no batch is then delivered).
    try {
      await _restoreCompleter!.future
          .timeout(const Duration(seconds: 5), onTimeout: () {});
    } catch (_) {
      // No restore batch / store error: callers keep local entitlements.
    } finally {
      _restoreCompleter = null;
    }
  }
}
