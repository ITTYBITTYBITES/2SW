// Phase 3 shared UI primitives. Editorial rules from docs/05:
// hairline dividers, negative space, no bordered box around every
// label/metric. The banner placeholder reserves a fixed-height slot
// whenever a banner is eligible, so the Hub layout never jumps when
// an ad loads or fails; it collapses only when ads are gated off.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../core/ad_service.dart';
import '../core/app_config.dart';
import '../theme/app_theme.dart';

class BannerPlaceholder extends StatefulWidget {
  final bool isAdFree;
  const BannerPlaceholder({super.key, required this.isAdFree});

  @override
  State<BannerPlaceholder> createState() => _BannerPlaceholderState();
}

/// Fixed height reserved for the banner slot (standard banner is
/// 50dp tall; 60dp leaves breathing room and never changes size).
const double bannerSlotHeight = 60;

class _BannerPlaceholderState extends State<BannerPlaceholder> {
  BannerAd? _bannerAd;
  bool _isLoaded = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb &&
        shouldShowBanner(isAdFree: widget.isAdFree, isIdleHubScreen: true)) {
      _loadBanner();
    }
  }

  void _loadBanner() {
    _bannerAd = BannerAd(
      adUnitId: AppConfig.bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (mounted) setState(() => _isLoaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          if (mounted) setState(() => _isLoaded = false);
        },
      ),
    )..load();
  }

  @override
  void didUpdateWidget(covariant BannerPlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Going ad-free mid-session (purchase or season pass): drop the
    // loaded banner instead of keeping a hidden ad alive until unmount.
    if (!oldWidget.isAdFree && widget.isAdFree) {
      _bannerAd?.dispose();
      _bannerAd = null;
      _isLoaded = false;
    }
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Gated off (ad-free or web): no slot at all. When a
    // banner is eligible the slot is ALWAYS reserved at a fixed
    // height — before load, after load, and after a failed load —
    // so surrounding layout (Hub bottom nav) never jumps.
    if (kIsWeb ||
        !shouldShowBanner(isAdFree: widget.isAdFree, isIdleHubScreen: true)) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: bannerSlotHeight,
      child: (_isLoaded && _bannerAd != null)
          ? Center(
              child: SizedBox(
                height: _bannerAd!.size.height.toDouble(),
                width: _bannerAd!.size.width.toDouble(),
                child: AdWidget(ad: _bannerAd!),
              ),
            )
          : const SizedBox(height: bannerSlotHeight),
    );
  }
}

/// Runs [operation] (an ad load/show) behind a minimal modal
/// loading indicator with a Cancel button, so a slow rewarded load
/// never looks like a silent hang.
///
/// Returns the operation result, or null if the user cancelled the
/// indicator or the operation threw. Cancelling dismisses the
/// indicator immediately; the underlying operation is not aborted
/// (the ad gateway has no cancel), so an ad that still loads may
/// show and grant — callers treat null as "user backed out" and
/// skip their success UI. Errors are logged and reported as null
/// (callers show their existing "ad unavailable" fallback).
Future<T?> withAdLoadingIndicator<T>(
  BuildContext context,
  Future<T> Function() operation,
) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final cancelCompleter = Completer<void>();
  var cancelled = false;
  final entry = OverlayEntry(
    builder: (overlayContext) => Material(
      color: Colors.black54,
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s24),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.gold),
              const SizedBox(height: AppSpacing.s16),
              const Text('Loading ad…'),
              const SizedBox(height: AppSpacing.s16),
              TextButton(
                onPressed: () {
                  if (cancelled) return;
                  cancelled = true;
                  if (!cancelCompleter.isCompleted) {
                    cancelCompleter.complete();
                  }
                },
                child: const Text('CANCEL'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    final Future<T?> safeOperation = () async {
      try {
        return await operation();
      } catch (e, st) {
        debugPrint('[AdLoading] operation failed: $e\n$st');
        return null;
      }
    }();
    final result = await Future.any<T?>([
      safeOperation,
      cancelCompleter.future.then<T?>((_) => null),
    ]);
    return cancelled ? null : result;
  } finally {
    entry.remove();
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  const SectionHeader(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          const EdgeInsets.only(top: AppSpacing.s24, bottom: AppSpacing.s12),
      child: Text(title, style: Theme.of(context).textTheme.labelLarge),
    );
  }
}

class Hairline extends StatelessWidget {
  const Hairline({super.key});

  @override
  Widget build(BuildContext context) =>
      Divider(height: AppSpacing.s24, color: AppColors.hairline);
}

/// Fallback portrait tile: monogram in theme accent when asset image is missing.
class MonogramTile extends StatelessWidget {
  final String label;
  final Color color;
  final double size;
  const MonogramTile({
    super.key,
    required this.label,
    required this.color,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
        color: AppColors.surface,
      ),
      alignment: Alignment.center,
      child: Text(
        label.isEmpty ? '?' : label.substring(0, 1).toUpperCase(),
        style: TextStyle(
            fontSize: size * 0.36, fontWeight: FontWeight.w800, color: color),
      ),
    );
  }
}

/// Small outlined scope tag: one glance tells the player whether a
/// surface is cosmetic/lore (`COSMETIC`, `LORE`, `LOCKED`) or a live
/// state (`EQUIPPED`, `OWNED`). Presentation only — never game state.
class ScopeTag extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  /// Optional leading glyph widget (e.g. `StarBeanIcon`) for currency
  /// or object tags where an [IconData] would be wrong.
  final Widget? leading;

  const ScopeTag(
    this.label, {
    super.key,
    required this.color,
    this.icon,
    this.leading,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 9,
      fontWeight: FontWeight.w800,
      letterSpacing: 0.8,
      color: color,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 3),
          ],
          if (icon != null) ...[
            Icon(icon, size: 10, color: color),
            const SizedBox(width: 3),
          ],
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ],
      ),
    );
  }
}

/// Shared confirmation copy for Restore Purchases (settings sheet and
/// Rig row) so the two call sites cannot drift.
const String kPurchasesRestoredMessage = 'Purchases restored.';
