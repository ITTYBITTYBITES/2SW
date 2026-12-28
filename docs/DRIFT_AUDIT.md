# DRIFT AUDIT — code ↔ docs reconciliation (canonical status)

Last reconciled: Phase 4c audit (post-PR #8, base `main` @ merge of PR #8).

**How to read drift:** the code is ground truth; this file + `README.md`
are the canonical descriptions. The numbered specs in `docs/01…06` are
design intent written earlier — where they lag (notably the
"coins" → Star Beans display rename), this file wins and the spec is
left as historical context. Fixes to behavior must update this file
and `README.md` in the same PR.

## What shipped, per phase

| Phase | PR | Shipped |
|---|---|---|
| 0–1 | — | Core engine (`lib/core/**`, protected), storage keys, roster/pack systems |
| 2 | #2–#4 | UI shell, seamless BGM loop + SFX pool, streak chimes, web storage fallback, exact-delta gift sheet |
| 3 | #5–#6 | Settings sheet, accessibility semantics, ad UX; flagged border/polarity stimulus channels (flags off) |
| 4 | #7 | `CaseMode` catalogue + Hub selector, AUDIT Δ UI-layer rounds, shared debrief/Reward Briefcase routing |
| 4c | #8 | STROOP GAUNTLET + DEAD DROP enabled in the same selector; short chip labels; Star Beans string polish |

## Case modes (all five selectable)

| Mode | Id | Engine? | Session shape | Reward hook |
|---|---|---|---|---|
| STANDARD | `standard` | core `RunEngine` | endless depth run | normal |
| DAILY CASE | `daily_case` | core `RunEngine` (`isCaseRun`) | daily target | case-clear bonuses |
| AUDIT Δ | `audit_delta` | UI-layer only | 10 rounds default, before→after→call | colour/shape/direction outcomes banked |
| STROOP GAUNTLET | `stroop_gauntlet` | UI-layer only | 10 rounds default, call the ink | +5 Star Beans/correct via `finishRun(bonusCoins:)` |
| DEAD DROP | `dead_drop` | UI-layer only | 10 rounds default, 2–4 step recall | completes → free next-eligible dossier log |

Launch plumbing: `MainShell._caseMode` → `HubScreen` selector →
`onStartRun(mode:, isCaseRun:)` → `RunScreen(caseMode:)`. UI-layer
modes never start the core engine; they build a local `RunResult`
and exit through the same `_finishRun` tail (debrief → ad gate →
`GiftSheet`). Round counts/seeds are injectable in tests
(`auditRoundCount`, `stroopRoundCount`, `deadDropRoundCount`, …).

## Terminology rule (Star Beans)

- **User-facing:** `STAR BEANS`, `BEAN DELTA`, `StarBeanIcon`. No
  `COIN`/`COINS`/`COIN DELTA` display strings exist in `lib/`
  outside `lib/core/` (audit grep: `grep -rn "'[^']*COIN" lib/`).
- **Internal (do not rename):** core serialization key `'coins'`,
  `GameState.coins`, and non-core identifiers that feed it
  (`coinsEarned`, `effectiveCoins`, `bonusCoins`, `punchcardCoins`,
  `purchaseCoinOutfit`, `coinShop`/`coinCost`). Renaming these buys
  nothing and risks serialization drift.

## Protected boundaries

Never modify `lib/core/**`, `test/run_tests.dart`,
`android/key.properties`. Every PR verifies:

```sh
git diff -- lib/core/ test/run_tests.dart android/key.properties   # must be empty
```

## Build flags (compile-time, `--dart-define=NAME=true`)

| Flag | Default | Effect |
|---|---|---|
| `STIMULUS_BORDER_CHANNEL` | false | border-state frame on stimulus cards |
| `STIMULUS_POLARITY_CHANNEL` | false | hollow/filled polarity rendering |

Both are `bool.fromEnvironment` in `lib/widgets/stimulus_card.dart`
(`StimulusChannelConfig.production()`); tests inject explicit configs.
AdMob/app IDs accept `String.fromEnvironment` overrides in core-owned
`lib/core/app_config.dart` (read-only for feature work).

## Verification (canonical — identical to CI)

Flutter **3.35.1** pinned in `.github/workflows/ci.yml` (PRs to
`main` + pushes to `main`):

```sh
flutter pub get
flutter analyze lib
dart analyze test
dart run test/run_tests.dart      # core checks, expect 0 failed
flutter test test/widgets         # 49 widget tests
```

## Test inventory & surface policy

| File | Tests | Notes |
|---|---|---|
| `case_mode_audit_test.dart` | 6 + 4 | pins 800×900 (runs) / 420×900 (hub) surfaces |
| `case_mode_phase4c_test.dart` | 6 + 5 | pins surfaces; includes 360dp/412dp @1.6× overflow checks |
| `debrief_gift_test.dart` | 1 | pins 800×900 (sheet safe under Ahem font) |
| `star_beans_catalog_test.dart` | 1 + 2 | pins 800×900 (sheet safe under Ahem font) |
| `flows_test.dart` | 4 | dialog harnesses at default surface |
| `stimulus_channels_test.dart` | 8 + 4 | card-level, default surface |
| `stimulus_card_test.dart` | 2 | card-level, default surface |
| `profile_gear_test.dart` | 1 + 3 | icon/catalogue, default surface |
| `run_header_test.dart` | 1 | HUD-level, default surface |
| `settings_sheet_test.dart` | 1 | sheet-level, default surface |

Surface policy: full-screen `RunScreen`/sheet tests pin an explicit
surface (the Ahem test font is ~1em-square glyphs and overflows
phone-width rows that are fine with Roboto on-device). Component
tests at the default 800×600 surface are accepted as-is. New
full-screen tests must call `tester.binding.setSurfaceSize(...)`
and reset it in `addTearDown`.

## Assets & ID conventions

- `AssetResolver` (`lib/widgets/asset_resolver.dart`) maps logical
  IDs to bundled PNGs. Unresolved keys log once
  (`[AssetKeyMismatch]`) and return null — never a silent wrong
  asset. Callers fall back within the same art family only.
- Dual ID spellings are intentional legacy support: core roster uses
  `operative_01…05`, data/UI uses `op_01…05`; resolver maps carry
  both. Outfit IDs likewise include legacy core ids
  (e.g. `coin_frame_operative_02` → `outfit_warden_rig.png`).
- **Canonical operative names** live in `OperativesCatalog`
  (`lib/data/operatives.dart`): WITNESS, CHROMA, GEOMETRY, VECTOR,
  KINETIC. `AssetResolver.selectableAvatars` labels mirror them —
  keep in sync (they drifted once; fixed in the 4c audit).
- Bundled assets are enumerated in `pubspec.yaml`. On-disk-only
  reference material (`assets/art_reference/`, `assets/svg/`,
  `assets/tools/`, unbundled `.wav` cues, `CC0_SOURCES.md`) is
  intentionally **not** in the APK — do not widen asset globs.
- Android-only repo: no `ios/`/`macos/` tracked files (verified in
  the 4c audit); `.gitignore` template lines mentioning iOS build
  ids are inert.

## Reconciliation log

### Confirmed issues — fixed in the Phase 4c audit
1. **Avatar name drift:** identity-picker labels (VESPER/KROMA/
   AXIOM/NULL) disagreed with Dossier profile names for the same
   operatives. Aligned to `OperativesCatalog` names.
2. **Dead code:** `lib/services/telemetry_service.dart` was never
   imported or referenced (README already declared telemetry
   deferred). Removed.
3. **README drift:** current-state section stopped at PR #4; core
   test count brittle; sandbox note stale; flags undocumented.
   Synced through PR #8 with exact CI commands.
4. **pubspec description** still said "Phase 3 … Migration". Synced.
5. **Comment terminology:** five user-facing descriptions still said
   "coin(s)" (hub daily crate, gift sheet header, punchcard grant,
   finishRun notes). Reworded to Star Beans.
6. **Unguarded test surfaces:** sheet tests relied on the implicit
   default surface. Pinned 800×900 with rationale comments.

### Accepted drift (documented, intentionally left)
- `docs/01…06` specs still say "coins" in places (~35 mentions).
  They are design history; this file + README are canonical.
- `docs/01_SCREENS_AND_MODALS.patch-notes.md` is a historical
  edit-brief for the spec, not a status doc.
- Internal `coins*` identifiers (see Terminology) — load-bearing.

### Deferred risks (known, not bugs today)
- Gateway/service `catch` blocks swallow errors by design
  (best-effort init; app must always launch). Startup problems that
  matter surface via `AppController.startupNotice` only.
- `web_storage_web.dart` is reached via conditional import
  (`dart.library.html`), so import-graph greps must account for it —
  it is not dead code.
- UI-layer modes construct (but never start) a `RunEngine`; harmless
  and keeps shared HUD fields safe.
- Gift-sheet rows overflow narrow widths only under the Ahem test
  font; on-device Roboto at 360dp with clamped scaling is covered
  by the `_GiftRow` Flexible layout + phone-width widget tests.

## Maintenance rules

1. Behavior change ⇒ update this file + `README.md` in the same PR.
2. Before merging, run the audit greps: user-facing `COIN` strings
   in `lib/` (outside core), `TODO/FIXME` in `lib/` + tests, stray
   `print(` in `lib/`, and the protected-path diff above.
3. New case modes belong in `CaseMode` + the single-row selector;
   new currency/display terms belong in this Terminology section
   first, code second.
