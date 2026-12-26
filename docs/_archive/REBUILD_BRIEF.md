# REBUILD_BRIEF.md — The 2-Second Witness

> **This is the locked brief. Build exactly this. Do not re-introduce the old structure.**
> Stack: **Flutter / Dart** — Android (primary) + Web mirror (same codebase).
> Old stack (Godot) is being replaced. Do not port scenes, `ContentManager`, sectors, or nodes.

---

## 1. What this game is

**The 2-Second Witness** — a split-second memory game. The player sees an evidence
card (a coloured shape with a direction arrow) for ~2 seconds, it disappears,
and they answer a question about it from 4 (later 6) choices. Correct answers
build a run. Wrong answers cost a shield. 3 shields = run over (4 with
Director's Access).

There is **one game loop, one engine, one data file**. Everything else is
derived from that file. If two numbers ever disagree, it is a bug — by
construction there should be only one source of truth.

## 2. What is DELETED (do not rebuild any of this)

- Sectors / Worlds / Nodes / `world_select`, `corridor`, `ContentManager`
- The 44 universes / 440 worlds dataset
- Sector unlock logic, trophy-vault grid, weekly Monday rotation
- Case Files as selectable levels / categories
- ROUTE tab, level-picker, checkpoint crates, leaderboards
- Two sources of XP/rank (XP ÷ 500 vs. 1400/1500), duplicate screens
- Corridor Match / Corridor Sequence as separate games
- **Interstitial ads during a run or between gates** (post-run only — §9)
- **Banner ads during a run** (idle hub screens only — §6/§9)
- Case Unseal / gacha tokens / duplicate-to-scrap economy
- Evidence-Peek hints that eliminate choices, Case Mulligan / shield buffers

Match and Sequence survive only as **question types** inside the one engine
(Section 4). That is the entire point.

## 3. Identity — preserve these exactly (4A: same package)

| Item | Value |
|---|---|
| Package / applicationId | `com.ittybittybites.the2secondwitness` |
| Old version | 3.9.0 → new versionName `4.0.0`, versionCode must be **greater** than the Godot build's (use `400`) |
| AdMob app ID | `ca-app-pub-1566091161594729~3477752177` |
| AdMob banner ID | `ca-app-pub-1566091161594729/8898589492` |
| AdMob rewarded ID | `ca-app-pub-1566091161594729/8515446112` |
| IAP product (permanent) | `directors_access` — **$14.99 anchor** (sale $7.99–$9.99), "all content forever", **fully ad-free** |
| IAP product (permanent) | `remove_ads` — **$3.99 one-time**, non-consumable, **forced ads only** (see §9) |
| IAP product (subscription) | `season_pass` — 3 months, 2× XP + exclusive tunnel skins + **no interstitials** (idle banner remains unless also `remove_ads` / `directors_access`) |
| Fonts | Inter (Bold / ExtraBold), as in the old app |

**Prices in Play Console are display/anchor prices. Fetch every price from
Play at runtime — never hardcode a price in Dart.** Changing the price of
`directors_access` in Play Console does **not** affect existing buyers:
anyone who bought it at $7.99 in the Godot build keeps their entitlement
under the **same SKU ID**. Do not create a replacement SKU
(`directors_access_v2`, etc.) — that would orphan existing owners.

**CRITICAL — signing key:** An update under the same package ID must be signed
with the **same upload keystore** as the Godot app. Verify this BEFORE building.
If the keystore is lost, stop and report — a same-package update is impossible
and this becomes a new listing instead.

**Debug builds:** use Google's official test ad IDs, never the live IDs.

## 4. The One Engine

### 4.1 One run

```
ENTER THE TUNNEL
  → memorizeSeconds shown, serially, one stimulus at a time
  → 180 ms blank gap between stimuli
  → all stimuli hidden → question + choices
  → answer (or timeout = wrong) → 650 ms feedback
  → correct: depth +1, streak +1, distance +100, XP
    wrong:   shield −1, streak = 0, depth unchanged
  → shields > 0: next round (deeper) · shields == 0: BREACH (4.4)
```

HUD during a run: `EXIT · DEPTH n · SHIELDS ♥♥♥ (or ♥♥♥♥) · XP +n`.
A timer bar drains during the memorize phase and again during the question
phase. **Depth only ever increases** (wrong answers never lower it), so
Best Depth is an honest brag metric. **No banner, no interstitial, no hint
button on this screen, ever** — the run screen is ad-free for everyone.

### 4.2 Stimulus pool — 144 combinations (not 864)

`6 colours × 6 shapes × 4 directions = 144`. Variety comes from the depth
staircase, not from a bigger card pool. Do not invent a 4th attribute.

| Colours (name + hex) | Shapes | Directions |
|---|---|---|
| RED `#FF3B5C`, VOLT `#CCFF00`, CYAN `#00E5FF`, GOLD `#FFB703`, VIOLET `#9D4EDD`, ICE `#E8F6FF` | SQUARE, CIRCLE, TRIANGLE, DIAMOND, HEXAGON, BAR (horizontal rectangle) | `←` `→` `↑` `↓` |

- A stimulus card renders **only visually**: a large shape filled with the
  colour, with the direction arrow beside it. **Never show the colour/shape
  name during memorize** — that defeats the game.
- In multi-card rounds, all shown cards must have **distinct values for
  every attribute** (no two share a colour, a shape, or a direction).
  This makes foil rules and sequence questions unambiguous.

### 4.3 Depth bands, timing, questions

`memorizeSeconds` is **per stimulus, shown serially**, then everything hides,
then the question. Base time by depth, plus a rank offset (Section 5):

| Depth | Cards | Question | Choices |
|---|---|---|---|
| 1–5 | 1 | Any attribute (colour / shape / direction) | 4 |
| 6–10 | 1 | **Direction only** | 4 |
| 11–25 | 2 | Attribute of the **1st or 2nd** card (random target) | 4 |
| 26+ | 3 | Attribute of the **1st / 2nd / 3rd** card (random target) | 6 |

Base exposure: `1–5 → 2.00s · 6–10 → 1.75s · 11–25 → 1.50s · 26+ → 1.25s`
Rank offset: `RECRUIT +0.25 · WITNESS +0.10 · OPERATIVE 0.00 · GHOST −0.15 · PRIME −0.30`
Floor: **0.90s**. (Prime at depth 26+ ⇒ 0.95s. Brutal, earned.)

Question-phase answer window: `max(2.0s, memorizeSeconds + 1.5s)`. Timeout = wrong.

**Foil rule (mandatory — this is the mechanic):**
- 4-choice questions: the first foil **must be the same attribute from the
  other shown card(s)** (depth 11–25), then 2 random foils. For single-card
  rounds, 3 random foils.
- 6-choice questions (depth 26+): choices = **all 3 shown cards' values for
  that attribute + 3 random foils**, shuffled. Guess floor ≈ 17%.
- No hint / Evidence-Peek may ever remove, highlight, or reorder choices.

**Scoring:** correct → `xp += 10 × xpMultiplier` (equivalent to
`distance ~/ 10` since distance increments by 100). `xpMultiplier` = 2 when
Season Pass is active or the daily double is armed, else 1. The two 2×
sources **do not stack** (max ×2). Wrong → no XP.

### 4.4 BREACH continue

When shields hit 0 and the player has not continued yet this run
(`continuedThisRun == false`):

```
RunState.breach — overlay: "SIGNAL LOST — WATCH TO REPAIR?"
  Director's Access owner → free CONTINUE button (no ad)
  Android, any other tier (incl. remove_ads / season_pass) → WATCH AD TO REPAIR
  Web                      → "CONTINUE ON GOOGLE PLAY" (ends the run)
  on success → shields = 1, continuedThisRun = true, resume at SAME depth
  decline / ad fails → RunState.over, bank results
```

One bool, no new screen, no economy. `remove_ads` does **not** make Breach
free — it only removes *forced* ads. Rewarded ads exist on exactly **three**
surfaces: Breach continue, Reward Crate (§4.6), and Results Double-XP (§4.8).
No other rewarded placements. Interstitials are post-run only (§9).

### 4.5 Daily Case File — what "opening a case" does

There is **no case list, no case screen, no case level, no unseal/gacha.**
One case per UTC day, shown as a card on the RUN tab.

**Tapping the card does not navigate.** It:
1. Locks today's challenge into the next run and **starts the run immediately**.
2. Shows a chip during the run: `CASE #2025122 — REACH DEPTH 12`.
3. Tracks depth / streak / accuracy / shields silently.
4. At run end: **cleared → +250 XP, mark claimed for the day, arm a 2× XP
   bonus for the next run.** Not cleared → stays open, retry allowed.

Challenge = deterministic from the UTC date (day-of-year mod 5):

| # | Challenge |
|---|---|
| 0 | Reach depth 12 |
| 1 | Streak of 6 correct in a row |
| 2 | Reach depth 15 |
| 3 | 10+ answers with ≥ 80% correct |
| 4 | Reach depth 10 with all shields intact |

Case ID displayed as `CASE #YYYYDDD` (e.g. `2025122`). If already claimed,
the card shows `CLAIMED` and tapping it starts a normal run. Clearing a case
grants **XP + next-run double only** — no tokens, no cosmetic drops, no drawer.

### 4.6 Reward Crate

RUN tab button, once per UTC day (track `lastCrateClaim` date):
Android Director's Access → free, once per day.
Android any other tier (incl. `remove_ads`) → rewarded ad → +250 XP.
Web → hidden, replaced by a Google Play CTA.

### 4.7 First run only

One dismissible coach overlay on the very first run (Watch → Wait → Answer),
stored via `hasSeenTraining`. No training toggle in Settings. Post-run
interstitials are also suppressed on the first run (§9).

### 4.8 Results Double-XP (third rewarded surface)

On the results overlay only, **once per run**, and only when that run's
multiplier was 1 (no Season Pass, no armed daily double — if already 2× the
button is hidden, watching would be pointless):

```
Free / remove_ads / season_pass tiers (×1 run):
  WATCH TO DOUBLE XP → on complete, grant a second copy of the run's XP
  (so total run XP = 2×). Decline / ad fails → nothing.
Director's Access:
  Free tap, no ad — same second copy of the run's XP, once per run.
```

Stats are banked exactly once per run regardless. Director's Access is
**not** already at ×2 — its value is shields/themes/ad-free lifetime, not
XP speed. Do not hide its Double-XP button with a "already ×2" justification;
it is free because Director is ad-free.

## 5. Progression — derived, never stored

One function: `clearanceForXp(xp)`. Rank, speed offset, theme unlocks,
badges, daily eligibility and shield count are **all computed** from the state
file. Never store them.

| Clearance | XP | Unlocks |
|---|---|---|
| RECRUIT | 0 | VOLT theme |
| WITNESS | 500 | CYAN theme |
| OPERATIVE | 1,000 | GOLD theme |
| GHOST | 2,500 | VIOLET theme |
| PRIME | 5,000 | CRIMSON theme |

Derived entitlement getters in `game_state.dart` (all computed, none stored):

```dart
bool get isAdFree => directorsAccess || removeAds;   // forced ads only
bool get isSeasonPassActive => seasonPassExpiry != null &&
    DateTime.now().toUtc().isBefore(seasonPassExpiry);
int  get shieldCount => directorsAccess ? 4 : 3;
bool get hasAllThemes => directorsAccess;
```

- Top rank renamed to **PRIME** so it never collides with Director's Access.
- Director's Access unlocks **all 5 themes immediately**, 4 shields, **no ads at all**
  (forced or rewarded; its breach/crate/double-XP are free taps).
- `remove_ads` unlocks **nothing** except `isAdFree`: no 4th shield, no extra
  themes, no free breach/crate. It is a price anchor, not a bundle.
- Season Pass (while active) unlocks two extra tunnel skins: **SOLARIS**,
  **CHRONOS**. Skins are eligibility, not ownership — they lapse with the pass.
  Season Pass also removes interstitials (§9); the idle banner remains unless
  the user also owns `remove_ads` or `directors_access`.
- Badges (computed): `SHARP EYE` (accuracy ≥ 85% and 20+ answers shown),
  `STREAK KEEPER` (best streak ≥ 15), `DEEP DIVER` (best distance ≥ 3,000).
- **Division display (derived only):** progress fraction within the current
  clearance band → `I` (< 1/3), `II` (1/3–2/3), `III` (≥ 2/3), e.g.
  `OPERATIVE · II`. PRIME shows `PRIME · MAX`. Pure display — no unlocks,
  no storage, no new tier logic.

District names (NEON GRID / QUANTUM VAULT / SYNTH CITY …) may appear as
**header text only**, every 5 depths, as a pure label map. Zero logic.

## 6. Screens — exactly three tabs

```
[ RUN ]   [ DOSSIER ]   [ LOCKER ]
```

| Tab | Contents |
|---|---|
| **RUN** | Player header (`WITNESS_07 // {RANK}`, XP pill), big **ENTER THE TUNNEL**, Daily Case File card, Reward Crate, banner ad **on the idle screen only** (never during a run, and hidden when `isAdFree`). |
| **DOSSIER** | XP ring, rank + division, XP-to-next, stats (runs, challenges answered, accuracy, best depth, best streak), computed badges, Settings gear. Settings = sound FX / music toggles + volume sliders, vibration toggle. **No speed-tier selector** — difficulty is depth + rank offset. Banner on idle screen only, hidden when `isAdFree`. |
| **LOCKER** | `directors_access` (status / Buy), `remove_ads` (status / Buy or "UPGRADE TO DIRECTOR"), `season_pass` (status / Buy), Restore Purchases, theme row (5 themes + 2 season skins). On web: products replaced by a Google Play CTA; themes still selectable. Banner on idle screen only, hidden when `isAdFree`. |

**Locker supersession rules:** if `directorsAccess` is true, show all three
products as OWNED/UNLOCKED — do not sell any of them. If `removeAds` is true
but not Director, keep `season_pass` purchasable (2× XP + skins are still new)
and show `remove_ads` as OWNED. Never sell `remove_ads` after `directors_access`.

**Banner layout rule (hub screens only):** reserve a fixed slot for the
actual `AdSize` (use `AdSize.banner` / adaptive), place it as the last item
in the idle screen's `Column`, **above** the 3-tab bar with `SafeArea`.
Never insert a banner into `run_screen.dart` — no banner during showing,
question, feedback, or breach. Banners hidden when `isAdFree` (i.e.
`directorsAccess || removeAds`).

Results after a run: overlay with distance, correct/total, accuracy, best
streak this run, XP earned, the Daily Case result if the run was tagged, and
the Double-XP button (§4.8) when eligible. Buttons: **RUN AGAIN**,
**BACK TO RUN**. Bank stats exactly once per run.

## 7. State — one file, everything else derived

`game_state.json` in app documents (web: `localStorage` key
`second_witness_state_v1`). Same Dart logic either way, via a storage
abstraction. Example:

```json
{
  "xp": 1400,
  "totalCorrect": 312, "totalShown": 401, "runsCompleted": 44,
  "bestDistance": 4100, "bestStreak": 18, "bestDepth": 27,
  "lastDailyClaim": "2025-12-22", "lastCrateClaim": "2025-12-22",
  "lastInterstitialAt": "2025-12-22T18:04:00Z",
  "dailyDoubleNextRun": false,
  "directorsAccess": false, "removeAds": false, "seasonPassExpiry": null,
  "activeThemeId": "volt",
  "hasSeenTraining": true,
  "settings": { "soundFx": true, "music": true,
                "sfxVolume": 0.6, "musicVolume": 0.7, "vibration": true }
}
```

**Do not add** `pendingCases`, `unlockedCosmetics`, `roundsSinceInterstitial`
counters, or any stored rank/badge/theme-ownership/`isAdFree` field.
Interstitial eligibility is derived from `runsCompleted` + `lastInterstitialAt`
(§9); rank, badges, shields, themes, and `isAdFree` are derived (§5).

Transient (never persisted): current depth/shields/streak, `continuedThisRun`,
case tag for the active run, XP multiplier for the active run.

### 7.1 Legacy migration (best-effort, one-time)

On first launch, look for the old Godot `progress.cfg` in the app documents
directory. If found, parse it **tolerantly** (match keys case-insensitively,
accept any of `xp`, `total_correct`, `best_depth`, etc.), merge with **max**
values into the new state, then rename it to `progress.cfg.migrated` so it
never re-imports. If not found, start fresh. This is the only legacy code
allowed in the rebuild. A `directors_access` purchase made at $7.99 in the
old build must survive via Play restore under the **same SKU ID** — never
rename it.

## 8. Tunnel (fake-3D, shader/painter)

A `CustomPainter` warp tunnel — **not** a real 3D engine. Perspective grid +
converging rings + speed lines + glow, tinted by the active theme. Inputs
only: `speedFactor = clamp(depth / 30, 0.2, 1.0)` and a `lastResult` flag
(idle / correct / wrong).

- Correct → brief speed burst + light flash.
- Wrong → red vignette flash + shake.
- No strobe effects at any depth (accessibility).
- Web and Android use the identical painter.

## 9. Monetization — official SDKs only, entitlement ladder

Entitlement drives ads. **Season Pass holders: interstitials OFF, idle
banner ON (unless also `remove_ads` / `directors_access`). Director's
Access: everything OFF. `remove_ads`: forced ads OFF, rewarded still
optional.** This is locked — do not make Season Pass fully ad-free, and do
not price `remove_ads` anywhere near `directors_access` (anchor: $3.99).

| Surface | Free | `remove_ads` $3.99 | `season_pass` | `directors_access` $14.99 |
|---|---|---|---|---|
| Banner (idle hub screens only) | Yes | **No** | Yes* | **No** |
| Interstitial (post-run only, §9.2) | Capped | **No** | **No** | **No** |
| Rewarded — Breach continue | Watch ad | Watch ad | Watch ad | Free tap |
| Rewarded — Reward Crate | Watch ad | Watch ad | Watch ad | Free tap |
| Rewarded — Results Double-XP | Watch ad (if run ×1) | Watch ad (if run ×1) | Hidden (already ×2) | **Free tap** |

\* Banner for Season Pass is shown only when the user does not also own
`remove_ads` or `directors_access`. All checks go through the single derived
`isAdFree` getter — do not scatter `directorsAccess` checks through ad code.

- **AdMob:** `google_mobile_ads` (official Flutter plugin). Keep the app /
  banner / rewarded IDs in Section 3. Initialise before `runApp()`, respect
  UMP consent. Debug builds use test IDs.
- **Billing:** `in_app_purchase` → `in_app_purchase_android 0.5.5`,
  **Billing Library 9.1.0**. Products: `directors_access` and `remove_ads`
  (non-consumable / managed), `season_pass` (subscription). Fetch prices
  from Play at runtime — never hardcode. Acknowledge purchases, support
  Restore Purchases. Season Pass expiry = purchase time + 3 months, locally
  tracked. Flag (do not silently accept): local-only entitlement checks are
  bypassable; if a backend exists, verify receipts server-side.
- The new `remove_ads` product must be created in Play Console as a
  **non-consumable** product before release (price $3.99). Wiring it into
  `billing_service.dart` mirrors `directors_access` exactly.

### 9.1 Banners

Idle hub screens only (§6). Never during a run. Hidden when `isAdFree`.
If an ad fails, the slot collapses with zero layout shift in the interactive
content above it.

### 9.2 Interstitials — post-run only, every 5th completed run

"Every 5 rounds" means **every 5th completed run**, never inside a run.
An interstitial may be shown only when **all** of the following are true,
checked in `RunState.over` **after the results overlay is dismissed**
(user taps RUN AGAIN or BACK TO RUN):

1. `!isAdFree && !isSeasonPassActive`
2. `runsCompleted % 5 == 0` (i.e. 5th, 10th, 15th … completed run)
3. Not the first run ever (`hasSeenTraining` must already be true)
4. At least 5 questions answered in that run
5. `lastInterstitialAt` is null **or** ≥ 90 seconds have elapsed
6. An interstitial is already preloaded and ready

**Fail-open:** if any condition fails or the ad is not ready, advance
straight to the destination with zero stall. Preload the next interstitial
in the background. On a successful show, set `lastInterstitialAt = now`.
The constant `INTERSTITIAL_EVERY_N_RUNS = 5` lives in exactly one place
(`ad_service.dart`) so frequency can be tuned from data later.

### 9.3 Rewarded ads — three surfaces only

Breach continue (§4.4), Reward Crate (§4.6), Results Double-XP (§4.8).
No hint, mulligan, salvage, or case-unseal rewarded surfaces. Rewarded
ads never appear during the memorize phase.

- **Web:** no Play Billing, no AdMob. Locker = Play CTA. This is expected —
  the web build is a playable mirror that drives installs.

## 10. File structure

```
lib/
  main.dart                 # nav shell, 3 tabs, ad init
  core/
    game_state.dart         # load/save, clearanceForXp, all derived getters
                            # (incl. isAdFree, isSeasonPassActive, shieldCount)
    round_factory.dart      # depth → Round (stimuli, timing, question, foils)
    run_engine.dart         # state machine: showing/question/feedback/breach/over
    storage_service.dart    # file (Android) / localStorage (web)
    ad_service.dart         # google_mobile_ads wrapper (banner + interstitial
                            # preload / every-5-runs rule + rewarded surfaces)
    billing_service.dart    # in_app_purchase wrapper (directors_access,
                            # remove_ads, season_pass)
    audio_service.dart      # SFX/music + haptics (no-op on web)
  widgets/
    tunnel_painter.dart     # fake-3D tunnel
    stimulus_card.dart      # shape+colour+arrow, visual only
  screens/
    run_screen.dart         # THE one screen: show → hide → question → score
                            # (NO banner on this screen)
    dossier_screen.dart     # ring, rank, badges, settings
    locker_screen.dart      # 3 products + theme row
  theme/app_theme.dart       # 5 themes (hex in Section 4.2 / 5)
test/
  round_factory_test.dart   # foil rule, choice counts, distinct-attribute rule
  run_engine_test.dart      # shields, breach once-only, depth monotonic
  game_state_test.dart      # clearance thresholds, badge derivation,
                            # isAdFree / shieldCount / season derivation
  ad_service_test.dart      # interstitial: every-5th-run, 90s cooldown,
                            # remove_ads / season / director suppression, fail-open
```

## 11. Acceptance criteria

- [ ] Exactly 3 bottom tabs; no sectors, nodes, route, corridor, or case screens.
- [ ] One `RoundFactory` generates every round; no content dataset files.
- [ ] Foil rule verified by unit tests (other card's attribute is foil #1).
- [ ] Breach triggers once per run; Director's Access continues free.
- [ ] Daily Case: one per UTC day, embedded in a run, +250 XP on clear.
- [ ] Same `applicationId`, same AdMob IDs, same product IDs; signed with the
      original keystore; `versionCode` > Godot build.
- [ ] `flutter analyze` clean; unit tests pass.
- [ ] **Ads:** no banner or interstitial during a run; interstitial only after
      the results overlay, every 5th completed run, 90s cooldown, suppressed
      for `remove_ads`, Season Pass, and Director's Access; rewarded only on the
      3 locked surfaces. Season Pass keeps idle banner (unless also
      `remove_ads`); Director's Access has no ads at all.
- [ ] **Pricing:** `remove_ads` is a non-consumable SKU at $3.99 in Play
      Console, wired beside `directors_access` ($14.99 anchor) and
      `season_pass`; all prices fetched from Play, never hardcoded; existing
      $7.99 `directors_access` buyers restore under the same SKU ID.
- [ ] Web build runs at `nocharge.net/experiences/second-witness/` with
      `base-href` set, persistence via localStorage, Locker = Play CTA.

## 12. Do not

- Add a 4th tab, a level picker, or a second source of truth for XP/rank.
- Store rank, badges, shield count, theme ownership, `isAdFree`, pending
  cases, or unlocked cosmetics — derive them.
- Hardcode prices, ad IDs in debug, or legacy sector/world data.
- Put ads between gates, during a run, or on `run_screen.dart`; never show
  an interstitial before the results overlay is dismissed.
- Make Season Pass fully ad-free, or give Director's Access any ad surface.
- Price `remove_ads` near `directors_access`, or rename `directors_access`
  (existing buyers would lose their entitlement).
- Sell `remove_ads` after `directors_access`, or hide Director's Double-XP
  with a false "already ×2" justification.
- Add hints that eliminate choices, Case Mulligan / shield buffers, or
  Case Unseal / gacha.
- Let `depth` decrease on a wrong answer.
- Use strobe effects at high depth.
