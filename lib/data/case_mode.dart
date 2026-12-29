// Phase 4/4c (non-core): case-mode catalogue for the Hub selector
// and RunScreen launch plumbing. Pure presentation/routing data —
// no game math (depth, shields, rewards) lives here; that stays in
// lib/core and is driven per-mode by RunScreen.
//
// All five modes are launchable as of Phase 4c. The selector row
// renders [shortLabel]s so five chips fit one phone-width row;
// assistive labels always use the full [label].
//
// Phase 2 (Hub clarity): each mode also carries a one-line plain
// language [readout] for the Hub and a short [debriefFraming] line
// for the post-run debrief, plus a [family] tag the selector uses to
// emphasise the primary observation path and subtly set the
// specialist exercises and the daily schedule wrapper apart.

/// How a mode sits in the Hub's mode framing.
///
/// * [observation] — the primary observation path (the two runs that
///   read a card: the clean FIELD run and AUDIT Δ).
/// * [specialist] — targeted drills that exercise one interference
///   skill (inhibitory control, sequence memory).
/// * [schedule] — the DAILY wrapper around today's case.
enum CaseModeFamily { observation, specialist, schedule }

enum CaseMode {
  standard(
    id: 'standard',
    label: 'STANDARD',
    shortLabel: 'FIELD',
    tagline: 'Standard run',
    readout: 'Clean run: read the card, call the target.',
    debriefFraming: 'FIELD RUN — clean observation, no modifiers.',
    family: CaseModeFamily.observation,
    availableNow: true,
  ),
  dailyCase(
    id: 'daily_case',
    label: 'DAILY CASE',
    shortLabel: 'DAILY',
    tagline: 'Daily case',
    readout: "Today's case — clear it for 2× XP.",
    debriefFraming: "DAILY CASE — today's wrapper was scored in this run.",
    family: CaseModeFamily.schedule,
    availableNow: true,
  ),
  auditDelta(
    id: 'audit_delta',
    label: 'AUDIT Δ',
    shortLabel: 'AUDIT Δ',
    tagline: 'Audit delta — spot the change',
    readout: 'Spot the single change.',
    debriefFraming: 'AUDIT Δ — one change per round. You called the deltas.',
    family: CaseModeFamily.observation,
    availableNow: true,
  ),
  stroopGauntlet(
    id: 'stroop_gauntlet',
    label: 'STROOP GAUNTLET',
    shortLabel: 'STROOP',
    tagline: 'Stroop gauntlet — name the ink',
    readout: 'Name the ink, ignore the word.',
    debriefFraming: 'STROOP GAUNTLET — ink calls only; the words were decoys.',
    family: CaseModeFamily.specialist,
    availableNow: true,
  ),
  deadDrop(
    id: 'dead_drop',
    label: 'DEAD DROP',
    shortLabel: 'DROP',
    tagline: 'Dead drop — sequence recall',
    readout: 'Repeat the pad sequence from memory.',
    debriefFraming: 'DEAD DROP — pad sequences replayed from memory.',
    family: CaseModeFamily.specialist,
    availableNow: true,
  );

  const CaseMode({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.tagline,
    required this.readout,
    required this.debriefFraming,
    required this.family,
    required this.availableNow,
  });

  /// Stable routing id. Never written into core GameState
  /// serialization (launch plumbing only).
  final String id;
  final String label;

  /// Compact visual label for the single-row selector at phone width.
  final String shortLabel;
  final String tagline;

  /// ONE short, plain-language line for the Hub describing what the
  /// player actually does in this mode (shown under the selector).
  final String readout;

  /// Short player-facing framing line for the debrief / briefcase
  /// sheet, shown just before the next-action CTA.
  final String debriefFraming;

  /// Selector framing: observation path vs specialist drill vs the
  /// daily schedule wrapper.
  final CaseModeFamily family;

  final bool availableNow;

  /// True for the primary observation path (FIELD + AUDIT Δ).
  bool get isObservationPath => family == CaseModeFamily.observation;

  /// True for the focused drills (STROOP, DROP).
  bool get isSpecialist => family == CaseModeFamily.specialist;

  /// True for the daily schedule wrapper.
  bool get isScheduleWrapper => family == CaseModeFamily.schedule;

  /// Modes the Hub selector offers, in catalogue order.
  static List<CaseMode> get selectable =>
      values.where((mode) => mode.availableNow).toList();
}
