// Phase 4/4c (non-core): case-mode catalogue for the Hub selector
// and RunScreen launch plumbing. Pure presentation/routing data —
// no game math (depth, shields, rewards) lives here; that stays in
// lib/core and is driven per-mode by RunScreen.
//
// All five modes are launchable as of Phase 4c. The selector row
// renders [shortLabel]s so five chips fit one phone-width row;
// assistive labels always use the full [label].

enum CaseMode {
  standard(
    id: 'standard',
    label: 'STANDARD',
    shortLabel: 'STD',
    tagline: 'Standard run',
    availableNow: true,
  ),
  dailyCase(
    id: 'daily_case',
    label: 'DAILY CASE',
    shortLabel: 'DAILY',
    tagline: 'Daily case',
    availableNow: true,
  ),
  auditDelta(
    id: 'audit_delta',
    label: 'AUDIT Δ',
    shortLabel: 'AUDIT Δ',
    tagline: 'Audit delta — spot the change',
    availableNow: true,
  ),
  stroopGauntlet(
    id: 'stroop_gauntlet',
    label: 'STROOP GAUNTLET',
    shortLabel: 'STROOP',
    tagline: 'Stroop gauntlet — name the ink',
    availableNow: true,
  ),
  deadDrop(
    id: 'dead_drop',
    label: 'DEAD DROP',
    shortLabel: 'DROP',
    tagline: 'Dead drop — sequence recall',
    availableNow: true,
  );

  const CaseMode({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.tagline,
    required this.availableNow,
  });

  /// Stable routing id. Never written into core GameState
  /// serialization (launch plumbing only).
  final String id;
  final String label;

  /// Compact visual label for the single-row selector at phone width.
  final String shortLabel;
  final String tagline;
  final bool availableNow;

  /// Modes the Hub selector offers, in catalogue order.
  static List<CaseMode> get selectable =>
      values.where((mode) => mode.availableNow).toList();
}
