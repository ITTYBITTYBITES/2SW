// Phase 4 (non-core): case-mode catalogue for the Hub selector and
// RunScreen launch plumbing. Pure presentation/routing data — no
// game math (depth, shields, rewards) lives here; that stays in
// lib/core and is driven per-mode by RunScreen.
//
// standard / dailyCase / auditDelta are launchable now.
// stroopGauntlet and deadDrop are reserved slots for the next step:
// they exist in the catalogue with stable ids but report
// availableNow == false and are excluded from the selector row
// until their round logic lands.

enum CaseMode {
  standard(
    id: 'standard',
    label: 'STANDARD',
    tagline: 'Standard run',
    availableNow: true,
  ),
  dailyCase(
    id: 'daily_case',
    label: 'DAILY CASE',
    tagline: 'Daily case',
    availableNow: true,
  ),
  auditDelta(
    id: 'audit_delta',
    label: 'AUDIT Δ',
    tagline: 'Audit delta — spot the change',
    availableNow: true,
  ),
  stroopGauntlet(
    id: 'stroop_gauntlet',
    label: 'STROOP',
    tagline: 'Stroop gauntlet — coming soon',
    availableNow: false,
  ),
  deadDrop(
    id: 'dead_drop',
    label: 'DEAD DROP',
    tagline: 'Dead drop — coming soon',
    availableNow: false,
  );

  const CaseMode({
    required this.id,
    required this.label,
    required this.tagline,
    required this.availableNow,
  });

  /// Stable routing id. Never written into core GameState
  /// serialization (launch plumbing only).
  final String id;
  final String label;
  final String tagline;
  final bool availableNow;

  /// Modes the Hub selector offers, in catalogue order.
  static List<CaseMode> get selectable =>
      values.where((mode) => mode.availableNow).toList();
}
