# 02 — Roster and Cosmetics

Status: PLANNING ONLY. No code. This doc supersedes the earlier
"no gacha" position in the archived brief — the user explicitly re-scoped
the rebuild to include a roster. The guardrails below are what keep it
from becoming a currency maze: **packs are earned, never sold for money;
everything here is cosmetic; no pack, outfit, or currency changes
timing, shields, choices, or XP.**

## 1. Callsign and identity

- Every player has a **callsign** (default `WITNESS_07`). Editable in the
  Field Dossier, once per UTC day, 3–16 characters, letters / digits /
  underscore only. Shown on the Hub header as `CALLSIGN // RANK · DIVISION`
  and stamped on gift envelopes.
- One **affinity** per player: `COLOR`, `SHAPE`, or `DIRECTION`. Picked in
  the Dossier, changeable anytime. Affinity only affects pack-drop
  weighting (§3) and which mastery bar is highlighted. It never changes
  question difficulty.

## 2. Manifest-driven catalog (no UI rewrites for new content)

Operatives and outfits are **data, not screens**. A manifest (shipped as
an asset / data file) declares each entry; the UI renders whatever the
manifest contains, sorted and filtered by the same rules.

Each operative entry carries: unique id, display name, affinity tag
(`COLOR` / `SHAPE` / `DIRECTION` / `GENERAL`), rarity tier
(`COMMON` / `RARE` / `EPIC` / `LEGENDARY`), portrait asset, and a list
of outfit ids. Each outfit entry carries: unique id, operative id, name,
rarity, asset, and cost in Coins if it is a Coin-shop piece (see §6).

- Catalog views support: sort by **name, rarity, set completion, or
  recently unlocked**; filter by **rarity, affinity, owned / missing**.
- Adding an operative or outfit = one manifest entry + one asset.
  No screen, tab, or state-shape change. Seasonal entries are ordinary
  entries with a `season` tag and a validity window (see `03_...`).
- Ownership is stored as a list of owned outfit ids (see `04_...`).
  Operative "unlocked" is derived: an operative is unlocked when at
  least one of its outfits is owned; a *set* is complete when all of its
  outfits are owned.

## 3. Card packs — calculated drops

Packs are **earned, not bought**. Sources (all free):

| Pack source | Frequency |
|---|---|
| Daily pack | Once per UTC day, from the Hub |
| Case pack | When a Daily Case is cleared |
| Depth pack | First time a new best-depth tier is reached (10, 15, 20, 25, 30, 40 …) |
| Comeback pack | First run after a 3+ day absence (see `03_...`) |
| **7-day streak bonus pack** | **On reaching a 7-day return streak** (see `03_...` §3). This replaces the previously proposed 3-day extra-daily-pack idea — there is no second daily pack. One bonus pack per 7-day streak milestone. |

Each pack contains **1 outfit piece** (plus a small Coins bonus, §6).
Packs open from a single reveal sheet (same sheet as §5 in `01_...`).

Drop calculation, in order:

1. **Rarity roll** — base weights: COMMON 55%, RARE 32%, EPIC 11%,
   LEGENDARY 2%. Season Pass / Director change nothing here.
2. **Affinity weighting** — operatives matching the player's affinity get
   ×2 weight in the piece selection.
3. **Set-completion bias** — pieces belonging to a set the player has
   started but not finished get ×1.5 weight. This is the anti-frustration
   rule: finishing sets is more likely than collecting singletons.
4. **Pity (hard guarantees, LOCKED)** — 10 consecutive packs without a
   RARE or better forces at least RARE; **25 consecutive packs without
   an EPIC or better forces at least EPIC (EPIC/LEGENDARY pity at 25)**.
   The 25 threshold is a single configurable constant,
   `PITY_EPIC_THRESHOLD = 25`, defined in exactly one place. LEGENDARY
   has no separate pity: it rides on the EPIC guarantee (a pity drop may
   still roll LEGENDARY by weight). Pity counters reset on a qualifying
   drop and are stored as two small integers (see `04_...`).

Pity and set-bias together mean a determined player finishes a set;
they do not mean a specific piece can be bought. There is no targeted
purchase of any single outfit.

## 4. Duplicates, Dust, forging and swapping

There is **one** duplicate currency: **Dust** (also called Shards in
earlier drafts — the single canonical name is **Dust**).

- A duplicate outfit piece converts **automatically** on pack opening:
  COMMON 10 Dust, RARE 25 Dust, EPIC 50 Dust, LEGENDARY 100 Dust.
  No manual scrap, no confirmation dialog.
- **Forging:** spend Dust to forge a **random unowned piece of a chosen
  rarity** (player picks rarity only, never the piece). Costs: COMMON 50,
  RARE 125, EPIC 250, LEGENDARY 500. Forging uses the same set-completion
  bias as packs. Forging cannot produce a duplicate.
- **Swapping:** a player may swap the *equipped* outfit of an unlocked
  operative to any other owned outfit of that same operative, anytime,
  free. Swapping never consumes or destroys an owned piece.
- Dust is never purchasable for money and never expires.

## 5. Tunnel / optic trials (24-hour)

- A **trial** is a 24-hour visual preview of a premium tunnel optic or
  theme (e.g. SOLARIS, CHRONOS, ICE) the player does not own. Starting a
  trial costs one rewarded ad on Android, once per optic per UTC day.
- The trial is stored as an expiry timestamp. While active, the optic
  behaves exactly like an owned one for display; after expiry the tunnel
  reverts to the player's active owned theme. No gameplay effect.
- `directors_access` owns all themes, so trials are irrelevant there.
  Season Pass owners already own SOLARIS / CHRONOS — trials cover the
  remaining optics. Web: no trials (no ads); optics are browseable only.

## 6. Coins ledger — separate, cosmetic only

**Coins** are a second soft currency with a strictly separate job:

- **Earned only from play:** 10 Coins per completed run, +20 on a new
  best depth, +50 on a Daily Case clear, +50 on a 3-day return streak,
  +150 on a 7-day return streak (see `03_...`). Pack opening grants
  +5 to +25 Coins by rarity (see §3).
- **Spent only on cosmetics:** outfit pieces flagged as Coin-shop pieces
  in the manifest (200–500 Coins), Dossier frames and stamps (150
  Coins), callsign badges. Never on XP, shields, timing, hints, or
  pack rarity.
- **LOCKED — Coin-shop is a separate subset:** Coin-shop outfits are a
  distinct, manifest-flagged subset (`coinShop: true`). A Coin-shop
  outfit can never appear in a pack roll, and a pack outfit can never be
  bought with Coins. Coins and Dust therefore never compete for the
  same item, and the two ledgers stay independent by construction.
- Coins cannot be bought for money, cannot be converted to Dust, and
  Dust cannot be converted to Coins. Two ledgers, no exchange rate,
  no third currency.

> **Shipped naming (Phase 2/3):** "Coins" in this doc is the design name
> for what ships as **Star Beans** (`+15 Star Beans`, `NEW BALANCE` in
> the briefcase; `STAR BEANS: N · DUST: N` in the Rig). The Rig names a
> currency on every row it sells: gear and coin-shop outfits in Star
> Beans, forge rolls in Dust, optic unlocks in XP — see
> `01_SCREENS_AND_MODALS.md` §9. Outfit chips read
> `NAME · RARITY · EQUIPPED|OWNED|<cost> STAR BEANS|PACK DROP ONLY`, and
> gear cards are tagged `COSMETIC` (their perk text is flavour, never a
> stat modifier). Internal identifiers (`coins`, `coinsEarned`,
> `coinShop`, `coinCost`) are load-bearing and are not renamed.

## 7. Fairness rules (locked)

- No operative, outfit, frame, optic, Coins, Dust, pack, or trial changes
  memorizeSeconds, answer window, shields, choice count, foil rules, or
  XP per correct answer.
- Ad-free players (`remove_ads` / `directors_access`) are never locked
  out of seasonal content: seasonal operatives drop from the same earned
  packs, and the ad-punchcard in `03_...` has a play-based stamp path.
- Packs are identical for free and paid players. Pity is global, not
  tiered. The only paid advantage anywhere in this doc is none — paid
  tiers change ads, shields (Director only), themes, and XP multiplier
  (Season only), as locked in `04_...`.

## 8. Locked decisions (previously open — now decided)

1. **Pack frequency LOCKED:** one daily pack only. No second daily pack
   and no 3-day extra pack. The extra pack source is the **7-day streak
   bonus pack** (see §3 table).
2. **EPIC/LEGENDARY pity LOCKED at 25** as the single constant
   `PITY_EPIC_THRESHOLD = 25` (see §3). No separate LEGENDARY pity.
3. **Coin-shop LOCKED as a separate manifest-flagged subset**
   (`coinShop: true`) — see §6. Coins and Dust never compete for the
   same item.
