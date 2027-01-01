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

  /// True only on the idle Hub tab (never on Dossier, Rig, or active runs).
  final bool isIdleHubScreen;

  /// Test-only hook to exercise bounded retry & recovery deterministically
  /// without a live AdMob platform channel. Returning true marks the banner
  /// loaded; returning false triggers the bounded retry timer.
  @visibleForTesting
  final Future<bool> Function()? bannerLoader;

  /// Test-only override for retry backoff durations.
  @visibleForTesting
  final List<Duration>? retryDelays;

  const BannerPlaceholder({
    super.key,
    required this.isAdFree,
    this.isIdleHubScreen = true,
    this.bannerLoader,
    this.retryDelays,
  });

  @override
  State<BannerPlaceholder> createState() => _BannerPlaceholderState();
}

/// Fixed height reserved for the banner slot (standard banner is
/// 50dp tall; 60dp leaves breathing room and never changes size).
const double bannerSlotHeight = 60;

class _BannerPlaceholderState extends State<BannerPlaceholder> {
  static const List<Duration> _defaultRetryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];

  BannerAd? _bannerAd;
  bool _isLoaded = false;
  bool _loadInFlight = false;
  int _retryAttempts = 0;
  int _loadGeneration = 0;
  Timer? _retryTimer;

  bool get _isEligible =>
      !kIsWeb &&
      shouldShowBanner(
        isAdFree: widget.isAdFree,
        isIdleHubScreen: widget.isIdleHubScreen,
      );

  @override
  void initState() {
    super.initState();
    if (_isEligible) {
      _loadBanner();
    }
  }

  void _safeDispose(Ad? ad) {
    if (ad == null) return;
    try {
      ad.dispose().ignore();
    } catch (_) {}
  }

  void _teardownBanner() {
    _loadGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _loadInFlight = false;
    _retryAttempts = 0;
    _isLoaded = false;
    final ad = _bannerAd;
    _bannerAd = null;
    _safeDispose(ad);
  }

  void _scheduleRetry() {
    if (!mounted || !_isEligible || _loadInFlight) return;
    final delays = widget.retryDelays ?? _defaultRetryDelays;
    if (_retryAttempts >= delays.length) return;
    final delay = delays[_retryAttempts];
    _retryAttempts++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!mounted || !_isEligible) return;
      _loadBanner();
    });
  }

  void _loadBanner() {
    if (_loadInFlight || !_isEligible) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _loadInFlight = true;
    final gen = ++_loadGeneration;

    final customLoader = widget.bannerLoader;
    if (customLoader != null) {
      unawaited(() async {
        var loaded = false;
        try {
          loaded = await customLoader();
        } catch (e) {
          debugPrint('[BannerPlaceholder] custom load failed: $e');
          loaded = false;
        }
        if (gen != _loadGeneration || !mounted || !_isEligible) return;
        _loadInFlight = false;
        if (loaded) {
          _retryAttempts = 0;
          setState(() => _isLoaded = true);
        } else {
          setState(() => _isLoaded = false);
          _scheduleRetry();
        }
      }());
      return;
    }

    try {
      final ad = BannerAd(
        adUnitId: AppConfig.bannerAdUnitId,
        size: AdSize.banner,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (loadedAd) {
            if (gen != _loadGeneration ||
                !mounted ||
                !_isEligible ||
                !identical(_bannerAd, loadedAd)) {
              _safeDispose(loadedAd);
              return;
            }
            _loadInFlight = false;
            _retryAttempts = 0;
            setState(() => _isLoaded = true);
          },
          onAdFailedToLoad: (failedAd, error) {
            _safeDispose(failedAd);
            if (gen != _loadGeneration) return;
            if (identical(_bannerAd, failedAd)) {
              _bannerAd = null;
            }
            _loadInFlight = false;
            if (mounted) {
              setState(() => _isLoaded = false);
            }
            _scheduleRetry();
          },
        ),
      );
      _bannerAd = ad;
      unawaited(
        ad.load().catchError((Object e, StackTrace st) {
          debugPrint('[BannerPlaceholder] load failed: $e');
          if (gen != _loadGeneration) return;
          if (identical(_bannerAd, ad)) {
            _bannerAd = null;
            _safeDispose(ad);
          }
          _loadInFlight = false;
          if (mounted) {
            setState(() => _isLoaded = false);
          }
        }),
      );
    } catch (e) {
      debugPrint('[BannerPlaceholder] init failed: $e');
      _bannerAd = null;
      _loadInFlight = false;
    }
  }

  @override
  void didUpdateWidget(covariant BannerPlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasEligible = !kIsWeb &&
        shouldShowBanner(
          isAdFree: oldWidget.isAdFree,
          isIdleHubScreen: oldWidget.isIdleHubScreen,
        );
    final nowEligible = _isEligible;
    // Going ad-free or leaving the idle Hub tab: drop the ad and cancel
    // any pending retry timer instead of keeping them alive off-screen.
    if (wasEligible && !nowEligible) {
      _teardownBanner();
    } else if (!wasEligible && nowEligible) {
      _retryAttempts = 0;
      _loadBanner();
    }
  }

  @override
  void dispose() {
    _teardownBanner();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Gated off (ad-free, non-Hub tab, or web): no slot at all. When a
    // banner is eligible the slot is ALWAYS reserved at a fixed height —
    // before load, during retries, after load, and after failed loads —
    // so surrounding layout (Hub bottom nav) never jumps.
    if (!_isEligible) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      key: const ValueKey('banner-placeholder-slot'),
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

class _AdLoadingOverlay extends StatefulWidget {
  final VoidCallback onCancel;
  final VoidCallback onDisposed;

  const _AdLoadingOverlay({
    required this.onCancel,
    required this.onDisposed,
  });

  @override
  State<_AdLoadingOverlay> createState() => _AdLoadingOverlayState();
}

class _AdLoadingOverlayState extends State<_AdLoadingOverlay> {
  @override
  void dispose() {
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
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
                onPressed: widget.onCancel,
                child: const Text('CANCEL'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Runs [operation] (an ad load/show) behind a minimal modal
/// loading indicator with a Cancel button, so a slow rewarded load
/// never looks like a silent hang.
///
/// Returns the operation result, or null if the user cancelled the
/// indicator, the caller/overlay unmounted, or the operation threw.
/// Cancelling dismisses the indicator immediately; the underlying
/// operation is not aborted (the ad gateway has no cancel), so an ad
/// that still loads may show and grant — callers treat null as "user
/// backed out" and skip their success UI. Errors are logged and
/// reported as null (callers show their existing "ad unavailable"
/// fallback).
Future<T?> withAdLoadingIndicator<T>(
  BuildContext context,
  Future<T> Function() operation,
) async {
  if (!context.mounted) return null;
  final overlay = Overlay.of(context, rootOverlay: true);
  final cancelCompleter = Completer<void>();
  var dismissed = false;
  var entryRemoved = false;
  late final OverlayEntry entry;

  void removeEntryOnce() {
    if (entryRemoved) return;
    entryRemoved = true;
    if (entry.mounted) {
      entry.remove();
    }
  }

  void dismiss({required bool removeEntry}) {
    if (dismissed) return;
    dismissed = true;
    if (removeEntry) {
      removeEntryOnce();
    } else {
      entryRemoved = true;
    }
    if (!cancelCompleter.isCompleted) {
      cancelCompleter.complete();
    }
  }

  entry = OverlayEntry(
    builder: (overlayContext) => _AdLoadingOverlay(
      onCancel: () => dismiss(removeEntry: true),
      onDisposed: () {
        // Triggered if the root Overlay tears down while the indicator is
        // still active; never call entry.remove() from inside dispose().
        if (!entryRemoved) {
          dismiss(removeEntry: false);
        }
      },
    ),
  );
  overlay.insert(entry);
  try {
    final Future<T?> safeOperation = () async {
      try {
        final value = await operation();
        if (dismissed || !context.mounted) return null;
        return value;
      } catch (e, st) {
        debugPrint('[AdLoading] operation failed: $e\n$st');
        return null;
      }
    }();
    final result = await Future.any<T?>([
      safeOperation,
      cancelCompleter.future.then<T?>((_) => null),
    ]);
    return (dismissed || !context.mounted) ? null : result;
  } finally {
    removeEntryOnce();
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
