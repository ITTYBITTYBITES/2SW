# 01 — Screens and Modals

Status: PLANNING ONLY. No code. Visual north star: `uploads/1798028566091.jpg`
(the 4-phone mockup). Where the mockup and this doc disagree on data
(e.g. choice-button labels), this doc wins — the mockup is art direction,
not a spec.

## 0. Navigation — 4 core views, 3 destinations

| # | View | Role | Navigation |
|---|---|---|---|
| 01 | Tunnel Hub | Main menu / launch point | Bottom destination |
| 02 | Active Run | The tunnel — the only playable screen | Full-screen takeover from Hub. No tab, no back stack during a run |
| 03 | Field Dossier | Progress, ranks, commendations, mastery, callsign | Bottom destination |
| 04 | System Rig | Entitlements, themes, optics, roster entry | Bottom destination |

Bottom bar: **HUB · DOSSIER · RIG** only. No Sectors, no Store, no Settings
tab, no Profile tab. Settings lives inside Dossier (gear). Roster/cosmetics
live inside System Rig (see `02_ROSTER_AND_COSMETICS.md`). Starting a run
hides the bottom bar; exiting returns to Hub.

## 1. The core loop (unchanged by any screen)

One verb, one engine. A *round* is one memorize → question → answer cycle.
A *run* is a sequence of rounds until shields run out or a Breach is declined.

```
ENTER THE TUNNEL
  → memorize: each stimulus shown SERIALLY, memorizeSeconds each
  → 180 ms blank gap between stimuli
  → all stimuli hidden → question + choices
  → answer or timeout (= wrong) → 650 ms feedback
  → correct: depth +1, streak +1, distance +100, XP
    wrong:   shield −1, streak reset, depth unchanged (monotonic)
  → shields left: next round (deeper) · shields 0: Breach modal (§4)
```

Stimulus pool: **6 colours × 6 shapes × 4 directions = 144 combinations**.
A stimulus is rendered visually only — a shape filled with a colour, with a
direction arrow beside it. Names are never shown during memorize.

| Depth | Cards | Question | Choices |
|---|---|---|---|
| 1–5 | 1 | Any attribute (colour / shape / direction) | 4 |
| 6–10 | 1 | Direction only | 4 |
| 11–25 | 2 | Attribute of the 1st or 2nd card | 4 |
| 26+ | 3 | **Colour or shape only** of the 1st / 2nd / 3rd card | 6 |

Timing: base exposure per stimulus — 1–5: 2.00s · 6–10: 1.75s · 11–25: 1.50s ·
26+: 1.25s — plus a rank offset (see `03_PROGRESSION_AND_SEASONAL.md`),
floor 0.90s. Answer window: the greater of 2.0s or memorizeSeconds + 1.5s.
Multi-card rounds must use distinct values for every attribute across
shown cards (no shared colour, shape, or direction).

Foil rule (the mechanic): in 4-choice questions the first foil is the same
attribute from the other shown card, then random foils. In 6-choice questions
the choices are all 3 shown cards' values for that attribute plus 3 foils.
Direction is never asked at depth 26+: there are only 4 direction values,
so 6 distinct choices would be impossible there (colour and shape have
6 values each, which is why the 26+ band is colour/shape only).
No hint ever removes, highlights, or reorders choices.

Shields: 3, or 4 with `directors_access`. Depth never decreases on a wrong
answer, so Best Depth is an honest brag metric.

## 2. 01 — Tunnel Hub

Purpose: one tap to play. Everything else is subordinate.

```
┌─────────────────────────────────────────┐
│ WITNESS_07 // OPERATIVE · II      [⚙]  │  ← callsign // rank · division
│ XP: 1,278                               │
│                                         │
│        ╭─────────────────────╮          │  ← fake-3D tunnel, idle drift
│        │   THE 2-SECOND      │          │
│        │   WITNESS           │          │
│        │ 2.0s SPLIT-DECISION │          │
│        │  MEMORY ENGINE      │          │
│        ╰─────────────────────╯          │
│                                         │
│ ┌─ DAILY CASE #2025122 ─────────┐      │
│ │ REACH DEPTH 12     [2× XP PENDING]│     │  ← tapping STARTS a tagged run
│ └─────────────────────────────────┘      │
│                                         │
│   [ ENTER THE TUNNEL  ▶ ]               │  ← primary CTA (blue in mockup)
│   BEST DEPTH: 27 (GHOST PACE)           │
│                                         │
│   [ 🗃 REWARD CRATE · READY ]            │
├─────────────────────────────────────────┤
│  HUB        DOSSIER        RIG          │
└─────────────────────────────────────────┘
```

Rules:
- Daily Case card is not a menu. Tapping it locks today's challenge into
  the next run and starts the run immediately (see §5 / `03_...`).
  If already claimed, the card reads CLAIMED and tapping starts a normal run.
- Reward Crate: once per UTC day. Free tap for `directors_access`, rewarded
  ad for all other tiers (see `04_MONETIZATION_AND_STATE.md`).
- Best Depth line uses pace flavour only ("GHOST PACE" at depth ≥ 15, etc.).
  No district unlocking, no sector list.
- Banner ad may appear on this idle screen only (hidden when `isAdFree`).
  Never during a run.

## 3. 02 — Active Run

Full-screen takeover. No bottom bar, no banner, no interstitial, no hint.

```
┌─────────────────────────────────────────┐
│ EXIT      DEPTH 14 · NEON GRID   +140 XP│  ← HUD: exit, depth·district,
│                    ♥ ♥ ♥               │     run XP earned
│                                         │
│        ╭─────────────────────╮          │
│        │                     │           │  ← stimulus (visual only):
│        │     ▲  ←           │           │     cyan triangle, arrow left
│        │                     │           │
│        ╰─────────────────────╯          │
│                                         │
│  ───────────────▮───────────  MEMORIZE · 1.50s
│                                         │
│  ┌──────────┬──────────┐                │
│  │  SHAPE   │  COLOR   │  ← see note    │
│  ├──────────┼──────────┤                │
│  │ DIRECTION│ SEQUENCE │                │
│  └──────────┴──────────┘                │
└─────────────────────────────────────────┘
```

Note on the mockup's choice row: the labels SHAPE / COLOR / DIRECTION /
SEQUENCE in the mockup illustrate *question types*, not answers. In the
real screen the choice grid shows **attribute values** — colour swatches +
names for colour questions, shape icons + names for shape questions, big
arrows for direction questions. 4 buttons for depth 1–25, 6 for depth 26+.

Rules:
- Memorize phase: timer bar drains, stimulus serial. Question phase: the
  prompt appears ("WHAT COLOUR WAS THE 2ND CARD?") and the answer window
  drains. Feedback (650 ms): correct choice lights green, wrong choice
  lights red and shows the correct one.
- District text (NEON GRID, QUANTUM VAULT, …) is a header label every
  5 depths. Pure flavour, zero logic.
- EXIT confirms only if depth > 1 and shields were lost; otherwise it
  ends the run immediately. An exited run still banks stats.
- Case chip (if tagged): small `CASE #2025122 — REACH DEPTH 12` under the
  HUD, tracked silently.
- Streak feedback (PR #3): at streak 6 / 10 / every 5th streak from 15 a
  distinct pitch-tiered chime plays on the separate SFX pool
  (`playStreakChime`, BGM untouched) with a medium haptic, respecting the
  soundFX/vibration settings.
- Decoy-rhythm cue (PR #3, presentation only): from depth >= 10 the HUD
  may show `DIRECTION FLIP — RE-READ` (only when both consecutive rounds
  asked DIRECTION and the target flipped direction) or
  `ECHO DECOY — RE-READ` (correct value repeats the previous round's).
- Hub -> Run entry uses a 260ms fade + slight rise over the shared dark
  canvas; results/debrief keep the Material dialog transition.

## 4. Breach Repair modal (1-time per run)

Shown when shields hit 0 and `continuedThisRun` is false.

```
┌─────────────────────────────────────────┐
│          SIGNAL LOST                    │
│      Your witness feed is down.         │
│                                         │
│  [ ▶ WATCH TO REPAIR ]   (Android, non- │
│                            Director)     │
│  [ CONTINUE — FREE ]      (Director)     │
│  [ END RUN ]                            │
└─────────────────────────────────────────┘
```

- Success (ad watched / free tap): shields = 1, `continuedThisRun` = true,
  resume at the **same depth** with a fresh round.
- Decline, ad failure, or already used: run ends → Debrief modal.
- Web: the ad button is replaced by "CONTINUE ON GOOGLE PLAY" and ends
  the run (no Play Billing / AdMob on web).
- `remove_ads` and `season_pass` still watch the ad — only
  `directors_access` is free. This is intentional (see `04_...`).

## 5. Case Unseal / Gift reveal sheet

This is a **reveal sheet, not a shop**. It appears once, after the
Debrief modal, when a run (or first launch) earned a gift: a cleared
Daily Case, a rank-up, a new best-depth tier, a streak milestone, a
return/comeback gift, or an earned card pack (details in `02_...` and
`03_...`). One sheet can carry several of these at once — it is the
single reveal surface for the whole run's rewards.

```
┌─────────────────────────────────────────┐
│  ✉  CLASSIFIED ENVELOPE                 │
│                                         │
│      CASE #2025122 CLEARED              │
│      +250 XP · NEXT RUN 2× XP           │
│      Stamp earned: CASE ACE             │
│                                         │
│      PACK OPENED — CYAN HALO (RARE)     │
│      +15 Coins                          │
│      DUPLICATE → +25 Dust (auto)        │
│                                         │
│  [ COLLECT ]                            │
└─────────────────────────────────────────┘
```

Rules:
- One sheet per run maximum (highest-priority gift only; others queue
  silently and are shown next time, never lost).
- The sheet also reveals **earned card packs** (daily / case / depth /
  comeback / 7-day streak bonus packs), the **Coins** granted by the
  pack, and any **automatic duplicate → Dust** conversion. Duplicate
  conversion happens at pack-open time and is reported here — there is
  no separate scrap action and no manual confirmation.
- COLLECT only dismisses the sheet. Rewards are applied at run banking
  / pack-open time, not at tap time — no farming by re-opening.
- No currency tree. Gifts are XP, a next-run 2× surge (daily case only),
  stamps, frames, tunnel palettes, packs, Coins, and Dust — all
  cosmetic except the fixed XP amounts (see `03_...`).

## 6. Replay / Debrief modal

Shown when `RunState.over` (shields exhausted and Breach declined, or EXIT).

```
┌─────────────────────────────────────────┐
│        DEBRIEF — RUN COMPLETE           │
│                                         │
│        DEPTH  14        3,500 m         │
│        ACCURACY  88%    (15 / 17)       │
│        BEST STREAK  9                   │
│        XP EARNED  +140 XP               │
│        CASE  ✓ CLEARED / ✗ NOT CLEARED  │
│                                         │
│   [ ▶ WATCH TO DOUBLE XP ]  (if eligible)│
│   [ RUN AGAIN ]        [ BACK TO TUNNEL ]│
└─────────────────────────────────────────┘
```

- Double-XP action: once per run, only when the run's multiplier was ×1
  (no Season Pass, no armed daily double). Free tap for `directors_access`,
  rewarded ad for all other tiers. If already ×2, the button is hidden.
- RUN AGAIN starts depth 1 immediately. BACK TO TUNNEL returns to Hub.
- **Interstitial gate (see §7) fires only after this modal is dismissed**,
  never while it is open and never mid-run.
- Stats are banked exactly once, whether or not the player watches an ad.

## 7. Post-Run Interstitial gate

Not a screen — a gate checked after the Debrief modal closes.

```
Debrief dismissed → check ALL conditions:
  1. NOT isAdFree AND NOT isSeasonPassActive
  2. runsCompleted % 5 == 0        (5th, 10th, 15th … completed run)
  3. Not the first run ever
  4. ≥ 5 questions answered in that run
  5. ≥ 90 seconds since last interstitial
  6. An interstitial is preloaded and ready
  → all pass: show interstitial, record timestamp
  → any fail / not ready: advance with ZERO stall (fail-open)
```

Preload the next interstitial in the background. The constant
`INTERSTITIAL_EVERY_N_RUNS = 5` lives in exactly one place.

## 8. 03 — Field Dossier

Purpose: proof of progress. Editorial layout — open canvas, hairline
dividers, no bordered box around every stat (see visual tokens in
`05_TECH_ARCHITECTURE.md` § Visual tokens; the mockup's boxed cards are
superseded by this rule).

**Shipped order (Phase 3):** the player's own record leads the screen.
`CAREER STATS` → clearance XP ring → `IDENTITY · ACTIVE PROFILE` →
commendation seals → cognitive mastery → `OPERATIVE DOSSIER & LORE`
(archetype flavour + cosmetic loadout + classified logs).

```
┌─────────────────────────────────────────┐
│ FIELD DOSSIER                      [⚙]  │
│                                         │
│ CAREER STATS                            │  ← the record comes first
│  27      18      44      92%            │
│  BEST    BEST    RUNS    ACCURACY       │
│  DEPTH   STREAK                         │
│                                         │
│        ╭───────────╮                    │
│        │ WITNESS · II │                 │  ← clearance ring
│        │ 1,278 / 2,500│                 │
│        ╰───────────╯  XP TO NEXT        │
│                                         │
│ IDENTITY · ACTIVE PROFILE               │
│ (avatar) WITNESS_07            [EDIT]   │
│ AFFINITY: DIRECTION · WITNESS · II      │
│                                         │
│ COMMENDATION SEALS                      │
│  [eye]   [flame]  [anchor] [eye]        │
│ SHARP    STREAK  DEEP    ZERO           │
│ EYE      KEEPER  DIVER   BLINK          │
│                                         │
│ COGNITIVE MASTERY                       │
│ COLOR RECALL:      92%  ──────────▮     │
│ SHAPE RECALL:      85%  ──────────▮     │
│ DIRECTION RECALL:  78%  ──────────▮     │
│                                         │
│ OPERATIVE DOSSIER & LORE      [LORE]    │  ← flavour, not the profile
│ VECTOR // VECTOR_09                     │
│ "Archetype flavour only — perks are     │
│  lore text, not an active modifier."    │
│ LORE PERK: DIRECTION SPEED +20%         │
│ ACTIVE 3-SLOT LOADOUT       [COSMETIC]  │
│  OPTICS     Tactical visor   [EQUIPPED] │
│  RIG        Comms harness    [EQUIPPED] │
│  FIELD TAG  Field jacket     [EQUIPPED] │
│ CLASSIFIED LOGS              0/2        │
│  Unlocks free at DEPTH, or for beans.   │
│  [LOG 01] [LOCKED]  [DEPTH 5] [100 ✦]   │
└─────────────────────────────────────────┘
```

Rules:
- Seals and mastery bars are **derived** from stored counters (see
  `03_...` and `04_...`). Nothing here is stored separately.
- **Identity vs operative:** `IDENTITY` is the player's live profile
  (callsign, affinity, portrait — one EDIT trigger into the identity
  sheet). `OPERATIVE DOSSIER & LORE` is the archetype's flavour card:
  bios, lore perks and the cosmetic 3-slot loadout. Perk percentages
  there are flavour text and never modify gameplay — the card says so
  explicitly (`LORE` / `COSMETIC` tags).
- **Classified logs** keep their two gates explicit: the `DEPTH <n>`
  milestone (free unlock once reached) or `<cost> BEANS` to declassify
  early. Gates are tagged and sit below every career stat so they never
  read as competing numbers.
- Settings gear opens sound/music/vibration. No speed-tier selector:
  difficulty is depth + rank offset.

## 9. 04 — System Rig

Purpose: entitlements and cosmetics. The mockup layout is the north star:
three entitlements top, then optic themes / tunnel lenses.

```
┌─────────────────────────────────────────┐
│ SYSTEM RIG // ENTITLEMENTS              │
│                                         │
│ ┌─────────────────────────────────────┐ │
│ │ REMOVE ADS                    $3.99 │ │
│ │ FORCED ADS ONLY · LIFETIME          │ │
│ └─────────────────────────────────────┘ │
│ ┌─────────────────────────────────────┐ │
│ │ SEASON PASS                   $5.99 │ │
│ │ 2× XP · SOLARIS & CHRONOS SKINS     │ │
│ │ · NO INTERSTITIALS · 3 MO           │ │
│ └─────────────────────────────────────┘ │
│ ┌─────────────────────────────────────┐ │  ← highlighted (gold)
│ │ DIRECTOR'S ACCESS              $14.99│ │
│ │ LIFETIME ANCHOR · 4 SHIELDS · ALL   │ │
│ │ THEMES · FULLY AD-FREE              │ │
│ └─────────────────────────────────────┘ │
│                                         │
│ OPTIC THEMES & TUNNEL LENSES            │
│  (●)  (●)  (●)  (●)  (●)                 │
│ VOLT CYAN SOLARIS CHRONOS ICE           │
│                                         │
│ [ ROSTER & COSMETICS ]  [ RESTORE ]     │
└─────────────────────────────────────────┘
```

Shipped below the entitlements (Phase 3 scope polish):

- **`SPEND` legend** — one line names all three currencies: Star Beans
  (gear + outfits), Dust (forge), XP (optic unlocks).
- **`3-SLOT GEAR LOADOUT & SHOP`** — one row per slot (`OPTICS` / `RIG`
  / `FIELD TAG`, each tagged `COSMETIC`). Every card shows the item, its
  perk label, `COSMETIC · <set>`, an ownership tag (`EQUIPPED` / `OWNED`
  / `LOCKED`) and one action (`ACTIVE` / `EQUIP` / `BUY ✦ <price>`).
  Gear perks are flavour text only — no stat effects.
- **`OPTIC THEMES & TUNNEL LENSES`** — lock/trial captions, live preview.
- **`DUST FORGE`** — rarity choice chips costed in DUST, never beans.
- **`ROSTER & COSMETICS`** — operative sets with sort/filter; outfit chips
  read `NAME · RARITY · EQUIPPED|OWNED|<cost> STAR BEANS|PACK DROP ONLY`
  so currency and source are unambiguous.

Rules:
- Prices are fetched from Play at runtime; the figures above are the
  Play Console anchors, never hardcoded in the app.
- Supersession: Director owned → all three shown as owned, none sellable.
  `remove_ads` owned → Season Pass still purchasable; `remove_ads` shows
  OWNED. Never sell `remove_ads` after `directors_access`.
- Banner may appear on this idle screen only (hidden when `isAdFree`).
- On web, the three product rows are replaced by a Google Play CTA;
  themes and roster still browseable.
- Rig copy is presentation only: `PackEngine.forgeCostFor`,
  `GearItem.starBeanPrice` and `Outfit.coinCost` are read, never
  re-derived, and `lib/core/**` pricing lives where it always did.

## 10. What this doc does not decide

- Exact XP thresholds beyond the base ranks — `03_PROGRESSION_AND_SEASONAL.md`.
- Card-pack weights, pity, Coins/Dust economy — `02_ROSTER_AND_COSMETICS.md`.
- Ad / entitlement matrices and restore flow — `04_MONETIZATION_AND_STATE.md`.
- Visual tokens, painter states, file layout — `05_TECH_ARCHITECTURE.md`.
