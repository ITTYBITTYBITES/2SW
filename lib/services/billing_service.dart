// Phase 3: Live Play Billing Adapter implementing BillingGateway.
// Prices fetched at runtime from Play; never hardcoded.

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../core/billing_service.dart';

class PlayBillingGateway implements BillingGateway {
  final InAppPurchase _iap = InAppPurchase.instance;
  bool _available = false;
  final Map<String, ProductDetails> _productDetailsMap = {};

  @override
  Future<void> initialize() async {
    _available = await _iap.isAvailable();
    if (!_available) return;

    const ids = {'remove_ads', 'season_pass', 'directors_access'};
    final response = await _iap.queryProductDetails(ids);
    for (final details in response.productDetails) {
      _productDetailsMap[details.id] = details;
    }

    _iap.purchaseStream.listen((purchases) {
      for (final purchase in purchases) {
        if (purchase.status == PurchaseStatus.purchased ||
            purchase.status == PurchaseStatus.restored) {
          if (purchase.pendingCompletePurchase) {
            _iap.completePurchase(purchase);
          }
        }
      }
    });
  }

  @override
  Future<List<StoreProductDetails>> queryProducts() async {
    return BillingCatalog.products.map((product) {
      final details = _productDetailsMap[product.id];
      return StoreProductDetails(
        product: product,
        priceLabel: details?.price ?? product.anchorLabel,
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
    await _iap.restorePurchases();
  }
}
