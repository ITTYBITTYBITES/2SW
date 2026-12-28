# 04 — Monetization and State

Status: PLANNING ONLY. No code. Prices below are Play Console anchors
(from the mockup where shown). **Every price is fetched from Play at
runtime — never hardcoded in the app.**

## 1. Pricing ladder (locked)

| Product ID | Type | Anchor price | Grants |
|---|---|---|---|
| `remove_ads` | Non-consumable (managed) | **$3.99** | Forced ads off only: banners + post-run interstitials. Nothing else |
| `season_pass` | Subscription, 3 months | **$5.99 / 3 mo** | 2× XP, SOLARIS & CHRONOS skins, no interstitials |
| `directors_access` | Non-consumable (managed) | **$14.99** (promo headroom: sale $7.99–$9.99) | Fully ad-free, 4 shields, all themes, free breach / crate / double-XP tap |

The ladder is anchored low → middle → lifetime. `remove_ads` at $3.99 is
an impulse buy; `directors_access` at $14.99 is the lifetime anchor that
is worth more on sale. Never price `remove_ads` near `directors_access`
(it would cannibalize the bundle and convert nobody).

## 2. Entitlement derivation (single source)

All ad / shield / theme decisions go through derived getters in one
place. No screen checks a raw purchase flag directly.

- `isAdFree = directorsAccess || removeAds` — forced ads only
  (banners + interstitials). Rewarded ads are *optional* choices and
  are not covered by this flag.
- `isSeasonPassActive` — `seasonPassExpiry` is set and in the future
  (UTC). Expiry = purchase time + 3 months, locally tracked.
- `shieldCount` — 4 when `directorsAccess`, else 3.
- Rank, division, badges, theme eligibility, `isAdFree` — all derived
  (see `03_...` and `05_...`). None of them are stored.

`remove_ads` grants no 4th shield, no extra themes, and no free
breach / crate / double-XP. Those stay with `directors_access`.
Season Pass grants no ad-free status by itself — a Season holder still
sees the idle banner unless they also own `remove_ads` or
`directors_access`.

## 3. Ad-surface matrix

| Surface | Free | `remove_ads` | `season_pass` | `directors_access` |
|---|---|---|---|---|
| Banner (idle hub screens only) | Yes | **No** | Yes* | **No** |
| Interstitial (post-run only) | Capped | **No** | **No** | **No** |
| Rewarded — Breach continue | Watch ad | Watch ad | Watch ad | Free tap |
| Rewarded — Reward Crate | Watch ad | Watch ad | Watch ad | Free tap |
| Rewarded — Results Double-XP | Watch ad (if run ×1) | Watch ad (if run ×1) | Hidden (already ×2) | Free tap |

\* Season Pass banner is shown only when the user does not also own
`remove_ads` or `directors_access`.

Identities to preserve (from the live Godot app): package
`com.ittybittybites.the2secondwitness`, AdMob app ID
`ca-app-pub-1566091161594729~3477752177`, banner ID
`ca-app-pub-1566091161594729/8898589492`, rewarded ID
`ca-app-pub-1566091161594729/8515446112`. Debug builds use Google's
official test IDs only.

## 4. Interstitial caps (locked)

`INTERSTITIAL_EVERY_N_RUNS = 5`, defined in exactly one place.
An interstitial may be shown only when **all** hold, checked after the
Debrief modal is dismissed (never mid-run, never while it is open):

1. `!isAdFree && !isSeasonPassActive`
2. `runsCompleted % 5 == 0` (5th, 10th, 15th … completed run)
3. Not the first run ever
4. ≥ 5 questions answered in that run
5. ≥ 90 seconds since `lastInterstitialAt`
6. An interstitial is preloaded and ready

Fail-open: any failure or a missing ad advances straight to the
destination with zero stall. On a successful show, record
`lastInterstitialAt`. Banners appear only on idle hub screens (Hub,
Dossier, Rig), above the bottom bar, hidden when `isAdFree`. No banner
ever appears on the Active Run screen.

## 5. Locker supersession and restore

- Director owned → all three products shown as owned; none sellable.
- `remove_ads` owned (not Director) → Season Pass still purchasable;
  `remove_ads` shows OWNED.
- Never sell `remove_ads` after `directors_access`.
- **Existing buyers:** anyone who bought `directors_access` at $7.99 in
  the Godot build keeps it. The SKU ID is never renamed; changing the
  Play Console price does not affect existing owners. Restore Purchases
  queries Play and re-applies ownership on first launch / on demand.
  Acknowledge every purchase. Season Pass expiry is recomputed from the
  active subscription on restore.
- Web: no Play Billing, no AdMob. The Rig shows a Google Play CTA;
  themes, roster, and trials are browseable only.

## 6. State schema — one file, Android and Web parity

Android: `game_state.json` in app documents. Web (PR #3/PR #4):
`window.localStorage` via `package:web`, using the **same storage keys**
as the Android files (`game_state.json`, `last_activity_day.txt`,
`daily_pack_day.txt`, `trial_days.txt`, ...). The localStorage-backed
`StorageService` (`lib/services/web_storage_web.dart`, conditional
import) probes storage at startup and mirrors/falls back to
`MemoryStorageService` if localStorage throws (private browsing/quota),
so web launch never bricks. Same schema, same logic, behind one storage
abstraction. Everything below is stored; everything else is derived.

```json
{
  "schemaVersion": 1,
  "xp": 1400,
  "totalCorrect": 312,
  "totalShown": 401,
  "runsCompleted": 44,
  "bestDistance": 4100,
  "bestStreak": 18,
  "bestDepth": 27,
  "byAttribute": {
    "color":     { "shown": 140, "correct": 129 },
    "shape":     { "shown": 135, "correct": 115 },
    "direction": { "shown": 126, "correct": 98 }
  },
  "casesCleared": 12,
  "lastDailyClaim": "2025-12-22",
  "lastCrateClaim": "2025-12-22",
  "lastInterstitialAt": "2025-12-22T18:04:00Z",
  "dailyStreakDays": 3,
  "dailyDoubleNextRun": false,
  "welcomeGiftClaimed": false,
  "claimedMilestoneIds": ["depth_10", "rank_witness"],
  "callsign": "WITNESS_07",
  "affinity": "DIRECTION",
  "coins": 320,
  "dust": 75,
  "ownedOutfitIds": ["volt_starter", "cyan_halo"],
  "equippedOutfitByOperative": { "operative_01": "cyan_halo" },
  "activeThemeId": "volt",
  "activePaletteId": "grid",
  "activeFrameId": "first_witness",
  "trials": { "solaris": "2025-12-23T10:00:00Z" },
  "pityNoRare": 4,
  "pityNoEpic": 11,
  "punchcard": { "season": "2026-01", "stamps": 3 },
  "directorsAccess": false,
  "removeAds": false,
  "seasonPassExpiry": null,
  "hasSeenTraining": true,
  "settings": {
    "soundFx": true,
    "music": true,
    "sfxVolume": 0.6,
    "musicVolume": 0.7,
    "vibration": true
  }
}
```

Transient — never persisted: current depth / shields / streak,
`continuedThisRun`, the active run's case tag, the active run's XP
multiplier, timer and painter animation state.

**Do not add** stored rank, badge, `isAdFree`, shield-count, or
theme-ownership fields. If a field can be computed from the ones above,
it must be computed.

## 7. Tolerant `progress.cfg` migration (one-time)

On first launch, look for the old Godot `progress.cfg` in the app
documents directory. Parse tolerantly: match keys case-insensitively,
accept any of `xp`, `total_correct`, `best_depth`, `best_streak`, etc.,
merge with **max** values into the new state, then rename it to
`progress.cfg.migrated` so it never re-imports. If not found, start
fresh. This is the only legacy code in the rebuild. Per-attribute
counters and roster data have no legacy source and start at zero.
A `directors_access` purchase at $7.99 must survive via Play restore
under the same SKU ID — never rename it.
