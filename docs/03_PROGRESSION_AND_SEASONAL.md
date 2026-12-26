# 03 — Progression and Seasonal

Status: PLANNING ONLY. No code. `xp` is the single source of truth for
rank. Everything else in this doc is derived from stored counters or
from the UTC date — no parallel XP, no stored ranks, no stored badges.

## 1. Clearance curve — base ranks, divisions, Echelon, Prestige

| Clearance | Cumulative XP | Unlocks |
|---|---|---|
| RECRUIT | 0 | VOLT theme, base speed offset +0.25s |
| WITNESS | 500 | CYAN theme, speed offset +0.10s |
| OPERATIVE | 1,000 | GOLD theme, speed offset 0.00s |
| GHOST | 2,500 | VIOLET theme, speed offset −0.15s |
| PRIME | 5,000 | CRIMSON theme, speed offset −0.30s |
| ECHELON I | 8,000 | Tunnel palette: GRID-CLASSIFIED |
| ECHELON II | 12,000 | Tunnel palette: VAULT-CLASSIFIED |
| ECHELON III | 18,000 | Tunnel palette: SYNTH-CLASSIFIED |
| ECHELON IV | 26,000 | Tunnel palette: OVERDRIVE |
| ECHELON V | 36,000 | Tunnel palette: SINGULARITY |
| ECHELON VI | 48,000 | Tunnel palette: ZERO-G |
| ECHELON VII | 64,000 | Tunnel palette: EVENT HORIZON |
| ECHELON VIII | 84,000 | Tunnel palette: PRIME DIRECTIVE |

Beyond ECHELON VIII, the next threshold is the previous threshold × 1.25,
rounded to the nearest 1,000 XP. The curve never caps and never resets.

**Division display (derived only):** progress fraction within the current
clearance band — `I` below 1/3, `II` from 1/3 to 2/3, `III` at or above
2/3. E.g. `OPERATIVE · II`. Pure display, no unlocks.

**Prestige (post-cap loop):** every 100,000 cumulative XP grants one
Prestige star (PRESTIGE I at 100k, II at 200k …). Prestige is additive
and cosmetic only: it never lowers clearance, speed offset, themes, or
palettes, and it never resets XP. A Prestige star grants a gift envelope
(§4) and a Dossier star badge. Migration is trivial: a legacy player at
1,400 XP is OPERATIVE (band 1,000–2,500), division I by the fraction rule
— the mockup's `OPERATIVE · II` at 1,278 XP is art, not data; the
fraction rule governs.

**Speed offset is monotonic with highest clearance ever reached**
(derived from cumulative XP, which never decreases). PRIME is the
fastest offset; Echelon and Prestige do not make exposure faster than
the 0.90s floor.

**XP economy:** 10 XP per correct answer × multiplier (×2 when Season
Pass is active or a daily double is armed; the two do not stack). At this
rate WITNESS lands in ~3–5 runs, GHOST in ~2 weeks of daily play, PRIME
in ~a month. Echelon pace is intentionally long-tail.

## 2. Derived Field Commendations / Stamps

Stamps are computed from stored counters at display time. None are
stored as flags. Each stamp shows in the Dossier seal row and may be
equipped as a Hub frame. Stamps change nothing about gameplay.

| Stamp | Derived rule |
|---|---|
| SHARP EYE | Overall accuracy ≥ 85% with ≥ 20 answers shown |
| STREAK KEEPER | Best streak ≥ 15 |
| DEEP DIVER | Best depth ≥ 30 (best distance ≥ 3,000) |
| ZERO BLINK | A completed run with ≥ 15 answers and no shield lost |
| COLOUR WATCH | Colour questions: accuracy ≥ 85% with ≥ 30 shown |
| SHAPE EYE | Shape questions: accuracy ≥ 85% with ≥ 30 shown |
| DIRECTION SENSE | Direction questions: accuracy ≥ 85% with ≥ 30 shown |
| MULTI-CARD MASTER | Best depth ≥ 26 (3-card rounds reached) |
| CASE ACE | ≥ 7 Daily Cases cleared (cumulative) |
| VETERAN | ≥ 100 completed runs |
| PRESTIGE STAR | Prestige I or higher (100,000+ XP) |

Per-attribute counters (`shown` / `correct` for colour, shape, direction)
are stored once (see `04_...` § State schema); every stamp above is a
function of those counters plus best-depth / best-streak / runs / cases.
"VIEW ALL MILESTONES" lists stamps earned and in progress with their
remaining gap ("12 more direction answers at ≥ 85%").

## 3. Daily Cases, return streaks, and comeback gifts

**Daily Case:** one per UTC day, deterministic from day-of-year mod 5
(reach depth 12 / streak of 6 / reach depth 15 / 10+ answers at ≥ 80% /
reach depth 10 with all shields intact). Tapping the Hub card starts a
tagged run immediately — there is no case screen. Clearing grants
+250 XP, arms a 2× XP bonus for the next run, and drops one Case pack
(see `02_...`). Un-cleared cases stay open until the day ends; retry
is free.

**Return streak:** consecutive UTC days with at least one completed run
or a Daily Case clear. Stored as `dailyStreakDays` plus `lastDailyClaim`.
Cadence rewards (one-time per streak, envelope via §4):

| Streak | Reward |
|---|---|
| 3 days | +150 XP, +50 Coins, "RETURNING WITNESS" stamp |
| 7 days | +300 XP, +150 Coins, tunnel palette: RETURN SIGNAL, **+1 Streak Bonus Pack** |
| 14 days | +500 XP, +300 Coins, Dossier frame: SEVEN-DAY WITNESS |
| 30 days | +1,000 XP, +500 Coins, Dossier frame: THIRTY-DAY WITNESS |

A missed day resets the streak to 0. The 3/7-day cadence is the core
retention loop; 14/30 are veteran milestones.

**Comeback gift:** first run after a 3+ day absence grants one Comeback
pack (see `02_...`) and a +100 XP envelope. No penalty, no catch-up
grind — the gift is for returning, not for staying away.

## 4. Gift envelopes (Milestone Classified Envelopes)

Envelopes are a reveal sheet (§5 in `01_...`), not inventory. A gift is
detected by comparing pre-run and post-run state at banking time; at most
one sheet per run, highest priority first. Rewards apply at banking,
not at COLLECT tap.

| Trigger | Reward |
|---|---|
| First launch | Welcome Gift: +100 XP, "FIRST WITNESS" frame |
| Rank-up (any clearance) | +100 XP, stamp for the new rank, tunnel palette if the rank grants one |
| New best depth tier (10 / 15 / 20 / 25 / 30 / 40 / 50 …) | +50 XP, Depth pack |
| Streak milestone (6 / 10 / 15 / 20 / 25 correct) | +25 XP callout only — no envelope, no clutter |
| Daily Case cleared | +250 XP, next-run 2×, Case pack |
| 3 / 7 / 14 / 30-day return streak | See §3 table |
| Prestige star (every 100k XP) | +500 XP, Prestige star badge |
| Trial / ad-punchcard complete | See §5 |

Gift XP is deliberately small and one-time per milestone so it never
distorts the rank curve. Claimed milestone ids are stored as a small
list so no envelope re-fires; rank, depth, and streak gifts can also be
derived from thresholds, but the list prevents double-granting on the
same banking pass.

## 5. Seasonal operatives and the ad-punchcard

**Seasonal operatives** are manifest entries tagged with a season and a
validity window (see `02_...`). They drop from the same earned packs
during the window, at the same rarity weights. After the window they
remain obtainable only if the player already owns one piece (set-bias
then applies); otherwise they retire to a "Veteran Reserve" display.
Seasonal content is cosmetic only, exactly like permanent content.

**Ad-punchcard track:** a seasonal, 5-stamp track. Each stamp is earned
by *either* watching one rewarded ad *or* completing one run — one stamp
per UTC day maximum. Completing 5 stamps in a season grants the seasonal
operative's starter outfit (guaranteed, not a pack roll) plus 200 Coins.
Because runs also stamp the card, `remove_ads` and `directors_access`
players have a complete, ad-free path to the same reward. The track
resets each season; unspent stamps do not carry over.

## 6. Post-run "Witness Bonus" callouts

Informational callouts on the Debrief modal, computed from the run just
banked. They add flavour, not a second economy:

- `SHARP WITNESS` — 100% accuracy on ≥ 8 answers (+25 XP, once per run)
- `CLEAN FEED` — no shield lost (+25 XP, once per run)
- `NEW BEST DEPTH` — depth exceeded the previous best
- `CASE CLEARED` / `CASE MISSED` — Daily Case outcome
- `DOUBLE-XP ARMED` — next run is ×2 (daily double or Season Pass)

Callout XP is capped at +50 per run from this section combined, so a
perfect run still earns its XP mostly from correct answers.

## 7. What progression must never do

- Never gate a question, shield, speed, choice, or XP rate behind a
  stamp, operative, outfit, Coins, Dust, pack, trial, or seasonal item.
- Never store rank, division, stamps, or badge state separately from
  the counters they derive from.
- Never reset XP, clearance, or Prestige on purchase, subscription
  lapse, or season change. Season Pass expiry only removes 2× XP and
  SOLARIS / CHRONOS eligibility.
