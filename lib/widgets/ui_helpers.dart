// Phase 3 shared UI primitives. Editorial rules from docs/05:
// hairline dividers, negative space, no bordered box around every
// label/metric. Collapses cleanly when ads are not loaded or gated.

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
  void dispose() {
    _bannerAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!shouldShowBanner(isAdFree: widget.isAdFree, isIdleHubScreen: true) ||
        !_isLoaded ||
        _bannerAd == null) {
      return const SizedBox.shrink();
    }
    return Container(
      height: _bannerAd!.size.height.toDouble(),
      width: _bannerAd!.size.width.toDouble(),
      alignment: Alignment.center,
      child: AdWidget(ad: _bannerAd!),
    );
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
