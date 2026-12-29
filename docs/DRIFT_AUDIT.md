# DRIFT AUDIT — code ↔ docs reconciliation (canonical status)

Last reconciled: Phase 1–3 polish pass (branch `arena/8454b862-2sw`,
branched from `main` @ merge of PR #8 / `fffef13`).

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
| 5 (Phase 1) | this branch | Pausable run timers, single deterministic exit path, radar mask / opaque answer deck, compact HUD + proportional rhythm |
| 6 (Phase 2) | this branch | `FIELD` chip label, one-line mode readout, mode families/accents, `+X Star Beans` + `NEW BALANCE` and mode framing in the briefcase/debrief |
| 7 (Phase 3) | this branch | Dossier hierarchy (career stats + active identity first), operative-vs-identity clarification, Rig scope/currency/ownership tagging |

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

## Phase 1 — run flow & layout (shipped)

| Requirement | Implementation | Anchor |
|---|---|---|
| Freeze the round when the exit modal opens | every phase delay is a `_PausableWait`; `_pauseRunTimers()` runs before `showExitConfirmDialog` | `run_screen.dart` `_wait` / `_pauseRunTimers` / `_onExit` |
| Cancel resumes with no penalty | `_resumeRunTimers()` continues each wait from its remaining time | `_PausableWait.resume` |
| Confirm exits once, cleanly | `_exitToHub`: `_runToken++`, `_cancelRunTimers()`, clears `_exitConfirming` / buffer / banner, banks silently, one `pop(false)` | `_exitToHub`, `_bankAbandonedRun` |
| Android Back identical | `PopScope(canPop: false)` → `_onExit` | `run_screen.dart` build |
| Rings never muddy the answers | full-screen `TunnelBackground` + `_RadarMask` overlay + opaque `_AnswerDeck` | `_RadarMask`, `_AnswerDeck` |
| Compact HUD | one `SafeArea` row (`<- EXIT`, depth/mode + hearts, `+XP`), `FittedBox` + clamped `TextScaler` | `_hudPrimaryLine` / `_hudScoreLine` |
| Anchored rhythm | `LayoutBuilder` `playGap` / `deckHeight` / `bottomGap` + scroll fallback | `run_screen.dart` build |
| Regressions | `test/widgets/run_exit_pause_test.dart` (3 cases) | hearts frozen, STAY resumes, one pop |

## Phase 2 — hub clarity & mode framing (shipped)

- `STD` is gone: the standard chip reads **`FIELD`** (assistive label
  stays `STANDARD mode`). `STD` appears nowhere in `lib/`.
- One plain-language readout line under the five-pill selector
  (`ValueKey('case-mode-readout')`), dot tinted by `caseModeAccent(mode)`.
- `CaseModeFamily { observation, specialist, schedule }` drives the
  emphasis: observation (FIELD / AUDIT Δ) stays brightest, specialist
  (STROOP / DROP) and the DAILY wrapper sit one step back. All five
  modes remain selectable — nothing is hidden or disabled.
- Reward Briefcase: rows are `STAR BEANS` (`+X Star Beans`) and
  `NEW BALANCE` (`<total> Star Beans`); `BEAN DELTA` no longer exists in
  `lib/` (audit grep below). Mode framing renders above the CTA in both
  `GiftSheet` (`gift-mode-label` / `gift-mode-framing`) and the debrief
  (`debrief-mode-label` / `debrief-mode-framing`).
- Regressions: `test/widgets/hub_mode_framing_test.dart` (6 cases).

## Phase 3 — dossier & rig scope (shipped)

**Dossier order (top to bottom):** CAREER STATS (BEST DEPTH / BEST
STREAK / RUNS / ACCURACY, `ValueKey('dossier-career-stats')`) → clearance
XP ring → `IDENTITY · ACTIVE PROFILE` card (`dossier-identity`: callsign,
`AFFINITY: …`, single EDIT trigger) → COMMENDATION SEALS → COGNITIVE
MASTERY → OPERATIVE DOSSIER & LORE (`dossier-operative`) → CLASSIFIED
LOGS inside the lore card.

- **Identity vs operative:** the lore card carries a `LORE` tag, the
  archetype rarity, and the note "Archetype flavour only — the perks
  below are lore text, not an active stat modifier"
  (`dossier-operative-scope`). The perk line is prefixed `LORE PERK:` so
  `+10%` / `+20%` can no longer read as live modifiers. The 3-slot
  loadout is tagged `COSMETIC` and each row shows role
  (`OPTICS` / `RIG` / `FIELD TAG`), item, perk label and `EQUIPPED`.
- **Classified logs:** each locked entry shows `LOCKED`, a masked body,
  and BOTH gates as tags — `DEPTH <n>` and `<cost> BEANS` — plus a hint
  line (`dossier-log-gate-hint`). Gates sit at the bottom of the screen,
  below every career stat, so they never compete with the record.
  DECLASSIFY still charges Star Beans and flips the tile to
  `DECLASSIFIED`.
- **Rig:** currency legend (`rig-currency-legend`: Star Beans / Dust /
  XP), cosmetic-scope note (`rig-gear-scope`), per-slot rows
  (`SLOT: OPTICS` / `SLOT: RIG` / `SLOT: FIELD TAG`, each tagged
  `COSMETIC`), per-card ownership tags (`EQUIPPED` / `OWNED` /
  `LOCKED`), `COSMETIC · <set>` lines, `BUY <price>` + `StarBeanIcon`
  for locked gear (`ValueKey('gear-action-<gearId>')`), roster scope
  note (`rig-roster-scope`), coin-shop chips with `<cost> STAR BEANS`
  and pack-only chips reading `PACK DROP ONLY`. Operative-set ownership
  now reads `OWNED` / `LOCKED · PACK DROP` (was `UNLOCKED`).
- **Economy untouched:** no price, cost, reward or unlock constant was
  added or changed; `lib/core/**` is unmodified (`PackEngine.forgeCostFor`,
  `GearItem.starBeanPrice`, `Outfit.coinCost` are only read).
- Regressions: `test/widgets/dossier_rig_scope_test.dart` (7 cases).

## Naming drift — operative archetypes

Canonical archetypes (ground truth) are defined in protected core:
`lib/core/roster_catalog.dart` → **WITNESS, CHROMA, GEOMETRY, VECTOR,
KINETIC** (five). They are mirrored by `lib/data/operatives.dart`
(`op_01…op_05`) and `AssetResolver.selectableAvatars` labels, and the
Hub's `operativeFlavorLines` is keyed by the same `op_0X` ids.

- `VECTOR` / `VECTOR_09` is **not** leftover legacy drift: it is the
  fourth canonical archetype and originates in `lib/core/**` (and in
  bundled `op_04.png` art). The Phase 3 brief lists only four names
  (WITNESS / CHROMA / GEOMETRY / KINETIC) and omitted it — flagged here
  rather than "fixed", because renaming would touch protected core,
  serialized roster ids and bundled art. **Follow-up decision for the
  owner:** keep five archetypes (recommended — `docs/02` and the art
  brief both assume five) or plan a core-side rename. No UI label was
  changed in this pass.
- Non-canonical drift that *was* fixed previously (4c audit) and stayed
  fixed: identity-picker labels (VESPER/KROMA/AXIOM/NULL) now use the
  catalogue names; `SLOT: FIELDTAG` now reads `SLOT: FIELD TAG`; the
  `STD` chip is `FIELD`.
- `test/widgets/dossier_rig_scope_test.dart` pins `WITNESS // WITNESS_07`
  from the catalogue so a future rename must update both sides.

**Roster parity drift (flagged, not fixed — core is protected):**

| Source | Archetypes | Path |
|---|---|---|
| `RosterCatalog.starter` (core) | WITNESS, CHROMA, GEOMETRY, VECTOR (4 operative sets) | `lib/core/roster_catalog.dart` |
| `OperativesCatalog` (data) | WITNESS, CHROMA, GEOMETRY, VECTOR, KINETIC (5 lore profiles) | `lib/data/operatives.dart` |
| `AssetResolver.selectableAvatars` + Hub flavour lines | op_01…op_05 (5 portraits) | `lib/widgets/asset_resolver.dart`, `lib/screens/hub_screen.dart` |

So a player can pick **KINETIC** (op_05) in the identity sheet — the
Dossier then shows the KINETIC lore card — but the Rig's
`ROSTER & COSMETICS` list has no KINETIC set, because the core roster
stops at four. Also `coin_frame_operative_02` ("Coin Shop Frame",
200 Star Beans) is defined in the core catalogue but appears in no
`Operative.outfitIds`, so the Rig never renders it
(`_OperativeRow` maps `outfitIds`). Both are **core-side** fixes
(`lib/core/roster_catalog.dart`) and are therefore out of scope for a
UI pass — recorded here as the follow-up, with the UI left honest
(no invented KINETIC set, no invented price).

## Toolchain drift (Gradle wrapper) — fixed

- **Before this pass:** `android/gradle/wrapper/gradle-wrapper.properties`
  pointed at `gradle-8.9-bin.zip` while `android/settings.gradle.kts`
  declares AGP **8.9.1** (Kotlin 2.1.0). AGP 8.9 requires Gradle
  **8.11.1** as a minimum, so any Gradle-driven Android build of this
  repo would fail AGP's version check — a real (if quiet) toolchain
  drift, not just a doc note.
- **Now:** the wrapper points at
  `gradle-8.11.1-all.zip`, matching the AGP already on the branch.
  Nothing else in the wrapper (`gradle-wrapper.jar`, `gradlew`,
  `gradlew.bat`) was touched — the distribution URL is the operative
  field for a version bump.
- **Still to do on an SDK machine:** regenerate properly with
  `./gradlew wrapper --gradle-version 8.11.1 --distribution-type all`
  (so the wrapper jar/scripts match) and run `assembleDebug` +
  `assembleRelease` once. This sandbox has no Android SDK/JDK, so the
  bump is unverified here — flagged rather than claimed as tested.
- **Accompanying Gradle/manifest hygiene (handoff packet pass):** the
  `buildToolsVersion = "34.0.0"` pin is gone (it contradicted the
  Flutter-provided `compileSdk`), the hardcoded Windows
  `org.gradle.java.home` is gone, `org.gradle.jvmargs` is down to
  `-Xmx2G -XX:MaxMetaspaceSize=1G`, the `System.getenv()` reflection hack
  in `settings.gradle.kts` is replaced by a printed warning, the generated
  `android/build/` report is untracked, and the main manifest now
  declares `INTERNET` (AdMob cannot load a single ad without it) plus
  `AD_ID`. Details and rationale: "Handoff-packet pass — P0/P1/P2".

## Doc drift found & fixed in this pass

1. `docs/05_TECH_ARCHITECTURE.md` §4 still listed
   `telemetry_service.dart` as shipped; that file was removed as dead
   code in the 4c audit. Corrected with a pointer to this file.
2. `docs/01_SCREENS_AND_MODALS.md` §8 described the pre-Phase-3 dossier
   order (ring first, career stats last) and §9 omitted the gear
   shop/Dust forge/roster rows. Both updated to the shipped layout.
3. `README.md` said "49 widget tests"; the suite is 65 cases across 13
   files (stale since Phase 1/2 added files). Counts are now derived from
   the file list, with a note to count files rather than trust the number.
4. Smoke-test copy: no `BEAN DELTA` reference remained in `docs/` or
   `README.md` (only the string in the Phase 2 test's `findsNothing`
   guard); nothing to update, and `grep -rn "BEAN DELTA" lib/ docs/
   README.md` stays clean.
5. `docs/05` §10/§11 kept as historical PR logs (not duplicated into
   this file beyond the phase table).

## Static code check & cleanup (this branch, non-core only)

Scans run with grep/AST-ish scripts (no Dart SDK in the analysis
sandbox):

- **Unused imports:** none. The four `as live_*` service imports in
  `app_controller.dart` / `run_screen.dart` look unused to a naive grep
  but are used through their prefixes (`live_ads.AdMobGateway`,
  `live_audio.LiveAudioGateway`, …).
- **Dead locals / orphaned members:** none. Every private member and
  every public top-level helper in `lib/` (outside `lib/core/`) has at
  least one reference; the only "unused" hits were `enum` type names
  used as `_AuditPhase.question`-style constants.
- **Duplicated literals:** `'Purchases restored.'` appeared in the
  Dossier settings sheet and the Rig → now `kPurchasesRestoredMessage`
  in `lib/widgets/ui_helpers.dart`.
- **Repeated tag chrome:** the Dossier and Rig both needed small
  outlined status tags → one `ScopeTag` widget (supports an `IconData`
  or a `leading` widget such as `StarBeanIcon`).
- **Naming/typo drift:** `SLOT: FIELDTAG` → `SLOT: FIELD TAG`
  (`gearSlotLabels`); the Rig tab used `Icons.settings` (the same glyph
  as the Settings action) → `Icons.tune`.
- **Redundant `const`:** `const SnackBar(content: const Text(...))` in
  the Rig restore row reduced to a single `const`.
- **Pointers / soft-locks:** no `AbsorbPointer` exists in `lib/`;
  the only `IgnorePointer`s are the non-interactive radar mask and the
  transient `SIGNAL SHIFT` banner (they never block taps). `PopScope`
  appears twice: consent (blocks Back) and the run screen (routes Back
  into `_onExit`). `setState` after `await` is guarded by `mounted` /
  `context.mounted` in every screen and sheet.
- **Timer/leak audit:** `boot_sequence_screen` cancels all three timers
  plus the sponsor controller in `dispose`; `run_screen` cancels timers,
  invalidates `_runToken` and disposes both controllers in `dispose`;
  `rig_screen`/`identity_sheet`/`tunnel_painter`/`BannerPlaceholder`
  dispose their controllers/ads. One gap fixed: `BannerPlaceholder`
  kept a loaded banner alive when the player went ad-free mid-session
  (now disposed in `didUpdateWidget`).

## Performance & memory hygiene audit (this branch, non-core only)

Read-only audit first, then six zero-behaviour-change fixes. There is no
Dart/Flutter SDK in the analysis sandbox, so everything below is
grep/AST-ish static reading plus delimiter-balance checks — anything
that needs a profiler stays flagged instead of "verified", and the new
test file has not been executed.

### Verified clean

- **Disposal:** all seven non-core `StatefulWidget`s release what they
  create — three timers + the sponsor controller (boot), `_bannerTimer`
  + both animation controllers + `_runToken` + BGM stop (run),
  `_scrollController` (rig), `_callsignController` (identity sheet),
  two controllers (tunnel). `BannerPlaceholder` disposes a loaded
  `BannerAd` in `didUpdateWidget` (ad-free teardown) and in `dispose`.
- **Listeners:** `LiveAudioGateway` is the only `WidgetsBindingObserver`;
  it removes itself, cancels all five subscriptions and the fade timer
  in `dispose`. No `addListener` outside that file, no `FocusNode`, no
  `StreamSubscription` in the widget layer.
- **Run teardown:** `_PausableWait.cancel()` drops its timer and never
  completes its completer; both exit paths (`_exitToHub`, and the
  banked-debrief exit) run `_runToken++` then `_cancelRunTimers()`,
  which cancels and clears `_activeWaits`. A cancelled wait has no root
  reference left (the set entry is gone, and the remaining
  completer/listener cycle is unreachable), so its suspended
  continuation — and the `State` it closes over — is collectable.
  Nothing is retained after a run ends.
- **Async gaps:** a scanner over every `await` in non-core `lib/` found
  exactly one `setState`/`Navigator`/`ScaffoldMessenger` use within
  eight lines of an unguarded `await` (`hub_screen.dart`, crate claim);
  inspecting it showed both the `claimed == null || !context.mounted`
  guard and the `context.mounted` branch guard are present. Every other
  site already guards.
- **Painter hygiene:** every `shouldRepaint` compares real fields
  (`TunnelPainter` 7, stimulus border 2, stimulus shape 3, dossier ring
  1); the static painters (boot scanline, `StarBeanIcon`) return
  `false`. No `Paint`/`Path`/`TextPainter` is built inside a `build()`.
- **`const`:** no gaps worth touching — the literal-widget hits
  (`Text('ALL')`, …) already sit inside `const` lists, and both
  ad-failure `SnackBar`s are `const` all the way down.
- **Ad fallbacks:** the Hub banner reserves a fixed slot and degrades to
  the placeholder (never a layout jump); rewarded flows have a 45s load
  watchdog, a Cancel, and `onAdFailedToShowFullScreenContent`
  completers, so no call site can spin forever.
- **Backgrounding:** `LiveAudioGateway.didChangeAppLifecycleState` stops
  the BGM bed on `inactive`/`paused` and only resumes it when a gameplay
  run is active.

### Safe fixes applied

1. **`TunnelBackground` paints in its own `RepaintBoundary`** with
   `isComplex: true, willChange: true`. It is the only surface that
   re-records every frame; without a boundary the whole route layer
   (HUD, briefing, answer grid) was re-rasterised at 60fps. The flags
   tell the raster cache not to try caching an always-changing layer.
2. **The merged repaint listenable is built once** in `initState`
   instead of `Listenable.merge([...])` inside `build` — the Hub
   rebuilds on every controller notification, so that allocated a fresh
   listenable and re-subscribed the `AnimatedBuilder` each time.
3. **`MainShell` wraps each `IndexedStack` child in `TickerMode`.**
   Every tab is intentionally kept mounted, so the Hub's repeating
   tunnel kept scheduling frames while the static Dossier/Rig tab was
   on screen. Muting the off-screen tickers lets the app actually go
   idle; the tunnel resumes mid-cycle on return because its offset is
   wall-clock based. (The Navigator already mutes a route once an opaque
   `RunScreen` covers it, so the Hub tunnel behind a run was never
   double-painted — this closes the tab-switch gap that Flutter leaves
   open for `IndexedStack`.)
4. **`AppController._save()` catches storage failures** and logs them
   instead of escaping as an unhandled async error. It is called
   unawaited from a dozen flows, and `FileStorageService.write`
   (protected `lib/core/`) has no internal guard, so the controller is
   the only place this can be caught without touching core.
5. **`LiveAudioGateway._startBgmInternal`/`_resumeBgmInternal` catch
   plugin exceptions.** Both are `unawaited` from `startBgm`/
   `crossfade`/`resumeBgm`; a failed start already degrades to silence,
   it just no longer throws into the zone.
6. **`AdMobGateway.dispose()`** releases both held ads and cancels both
   retry timers; `AppController.dispose()` calls it for the live
   gateway, matching the audio/billing disposal it already did. The
   method is added on the live adapter only — `lib/core/ad_service.dart`
   is untouched, so `NoOpAdGateway` is unchanged.

New guard test: `test/widgets/tunnel_background_layer_test.dart` pins
the boundary / `isComplex` / `willChange` contract and the TickerMode
behaviour (offsets advance only while the ticker is enabled).

### Flagged for manual review / profiling on device

- **`TunnelPainter.paint` allocates per frame:** one `RadialGradient`
  shader plus a `Paint` per ring, ~10 rings per frame. The shader cannot
  be hoisted as-is (it depends on `size`), but the paints can be reused
  and the ring count could drop on low-end devices. Profile the raster
  thread before changing anything — the painter is layer-isolated now.
- **Backgrounded mid-run:** the run's phase waits are plain `Timer`s and
  keep running while the app is backgrounded, so a notification shade
  pull can cost a heart or a recall window. Pausing on
  `AppLifecycleState.paused` changes scoring, so it is a product
  decision; `_pauseRunTimers()`/`_resumeRunTimers()` already exist and
  are the natural hook.
- **Rig price load at startup:** `RigScreen._loadPrices` runs from
  `initState` even if the player never opens the tab; loading on first
  build would trim one billing round-trip at launch.
- **`DateTime.now()` in `build`:** the Hub computes the crate-claim day
  inside its `ListenableBuilder`, and the Rig re-evaluates pass expiry
  per theme card per rebuild. Cheap, but it makes builds
  time-dependent; left alone.
- **Ad show path has no watchdog:** `showRewarded`/`showInterstitial`
  depend on AdMob always delivering a dismiss/fail callback (the *load*
  path does have the 45s timeout). Low risk; a
  `completer.future.timeout(...)` on the show path would close it.
- **Other `unawaited(...)` calls:** ~20 more fire without handlers in
  `ad_service.dart` / `audio_service.dart`. Each failure is cosmetic (a
  dropped preload, a missed fade), so only the two that can abort a
  start/resume sequence were hardened.
- **Verification not run here:** `flutter analyze lib`,
  `dart analyze test`, `dart run test/run_tests.dart` and
  `flutter test test/widgets` all need a Dart/Flutter SDK this sandbox
  does not have. Run the block under "Verification" on a machine with
  Flutter 3.35.1 before merging.

## Handoff-packet pass — P0/P1/P2 (this branch)

The `2SW_handoff_packet.md` items were applied against the tree as it
actually exists on `fffef13` + this branch. Three of them describe a
snapshot that has since moved, so the status column is the truth:

| Item | Status |
|---|---|
| **P0-1** Gradle wrapper → 8.11.1 | Already applied earlier on this branch (`gradle-8.11.1-all.zip`); AGP 8.9.1 requires it. Unbuilt — regenerate with `./gradlew wrapper --gradle-version 8.11.1 --distribution-type all` if the checksum-carrying wrapper JAR is refreshed. |
| **P0-2** `INTERNET` permission | **Was missing** → added to `android/app/src/main/AndroidManifest.xml`, together with `com.google.android.gms.permission.AD_ID` (play-services-ads merges the same permission; declaring it is documentation, not a second grant). Without `INTERNET` every AdMob request fails on device. |
| **P1** `buildToolsVersion = "34.0.0"` | **Was pinned** → removed; AGP now picks build-tools matching `compileSdk`. |
| **P1** `org.gradle.java.home` / `jvmargs` | **Was a hardcoded Windows JDK path** → removed (build with `JAVA_HOME`, or set it in `~/.gradle/gradle.properties`). `jvmargs` dialled from `-Xmx8G -XX:MaxMetaspaceSize=4G` to `-Xmx2G -XX:MaxMetaspaceSize=1G`. |
| **P1** `System.getenv()` reflection in `settings.gradle.kts` | **Was present** → removed. The old hack mutated the process environment map to delete `ANDROID_PREFS_ROOT`; it is unsupported, fails silently under JDK 17 strong encapsulation and hid the real error. Replaced with a printed warning that names the manual fix (`unset ANDROID_PREFS_ROOT`). |
| **P1** tracked `android/build/reports/problems/problems-report.html` | **Was tracked** → `git rm --cached` (file kept on disk), and `/android/build/` added to `.gitignore`. |
| **P1** recursive `assets/audio/` in `assets/pubspec_assets.yaml` | **Was present** in the mirror file (the real `pubspec.yaml` had already been fixed) → dropped, so the mirror matches `pubspec.yaml`: `assets/audio/bgm/` + the six named `.ogg` cues. |
| **P1** `.metadata` iOS entry | **Was dangling** (`ios/Runner.xcodeproj/project.pbxproj` in a repo with no `ios/`) → removed; `lib/main.dart` stays listed. |
| **P2** `_resolveSfxAsset` fallback | **Reviewed, no change needed.** It already resolves `.ogg` first, caches the hit per cue, logs the miss and returns null so the caller bails. The `.wav` candidate can never resolve today (no `.wav` ships), and that is deliberate: it stays as a fallback for the unbundled CC0 reference files. The only nit is a second `rootBundle.load` on the first play of each cue (probe then play), which is once per cue per session. |
| **P2** Lifecycle pause/resume in `run_screen.dart` | **Implemented** (was a flagged risk, now code + tests). Details below. |
| **P2** Docs: test baseline | The packet's **"49/10 widget test baseline" is stale** — it predates this branch. Reality: **70 cases across 15 files** (`test/run_tests.dart` core checks are separate). |

### Lifecycle pause/resume (P2)

`_RunScreenState` registers an `AppLifecycleListener` and freezes the round
when the OS takes the app out of the foreground (`inactive` / `hidden` /
`paused` / `detached`; it owns its own observer registration, so nothing can
outlive the screen):

- Not-foreground → `_pauseRunTimers()`.
  Every phase wait (`_PausableWait`: memorize, answer window, feedback,
  recall, transitions) stops with its elapsed time banked, so the answer
  window cannot time out behind the notification shade, the app switcher
  or an incoming call — previously a shield was lost on return.
- `resumed` → `_resumeRunTimers()`, so the round continues with exactly
  the time it had left. The away window is also discounted from
  `_questionShownAt` and `_bufferedAt`, so it is never billed as a slow
  response or burned through the 4 s input buffer.
- `_runToken` is captured at freeze time and re-checked on resume: if
  anything advanced the run while the app was away (exit, round
  transition, **RUN AGAIN**), the stale freeze is dropped instead of
  un-pausing a round that no longer exists. The token is deliberately
  **not** bumped on pause — cancelling the waits outright would abandon
  the live round's continuation chain and leave the screen stuck on a
  phase that never advances.
- The lifecycle freeze is a separate flag from the exit modal's freeze
  (`_timersPaused`), so neither can un-pause the other: the modal resumes
  the round on dismiss, the OS on `resumed`, and each no-ops if the other
  currently owns the freeze.
- Coverage: `test/widgets/run_lifecycle_pause_test.dart` (2 cases) —
  backgrounding mid-answer-window loses no heart and the question is
  still live on return; backgrounding during memorize does not advance
  to the question. Lifecycle events are delivered as real
  `flutter/lifecycle` platform messages, not by calling binding internals.

### Crashlytics / `google-services` status

**Not configured; Crashlytics is inert today.**

- `pubspec.yaml` depends on `firebase_core ^3.10.0` and
  `firebase_crashlytics ^4.3.0`, and `main()` awaits
  `CrashlyticsService.initialize()` before `runApp`.
- There is **no** `android/app/google-services.json` in the repo and
  **no** `com.google.gms.google-services` plugin in
  `android/app/build.gradle.kts` or `android/build.gradle.kts`.
- Consequence: `Firebase.initializeApp()` throws, the `try/catch` in
  `CrashlyticsService` logs `Crashlytics init deferred (...)`, and the
  error-boundary handlers (`FlutterError.onError`,
  `PlatformDispatcher.instance.onError`) are **never installed** — so a
  release build ships with default error handling and no crash
  reporting. The app still runs (the failure is caught), which is why it
  is easy to miss.
- Follow-up (needs credentials, cannot be done from this sandbox):
  drop the real `google-services.json` into `android/app/`, add
  `id("com.google.gms.google-services") version "4.4.x" apply false` to
  the plugins block, apply it in the app module, and re-run
  `flutter build apk --release` to confirm the init log line
  disappears. Do **not** commit the JSON if it contains the full
  `client_info` block for a private project.

## Terminology rule (Star Beans)

- **User-facing:** `STAR BEANS` (`+X Star Beans` + updated balance),
  `StarBeanIcon`. No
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

Passes on this branch touch `lib/**` outside `core/`, `test/widgets/**`,
`android/**`, `assets/pubspec_assets.yaml`, `.metadata`, `.gitignore`
and `docs/**` only; the guard above is empty after every pass.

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
flutter test test/widgets         # 70 widget cases across 15 files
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
| `run_exit_pause_test.dart` | 3 | Phase 1: pinned 420×1000 (run column under Ahem) |
| `hub_mode_framing_test.dart` | 6 | Phase 2: selector/label/gift/debrief copy |
| `dossier_rig_scope_test.dart` | 4 + 3 + 1 | Phase 3: pinned 420×1600–1800 (dossier) / 600×2400 (rig); +1 naming-drift guard |
| `tunnel_background_layer_test.dart` | 2 | perf guard: RepaintBoundary / `isComplex` / `willChange` + TickerMode muting |
| `run_lifecycle_pause_test.dart` | 2 | P1: OS background freezes the answer window and the memorize phase |

Total: **70 cases across 15 files** (50 `testWidgets` + 20 plain
`test`). Count the files, not this number, when adding tests.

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
2. Before merging, run the audit greps: user-facing `COIN` /
   `BEAN DELTA` / `STD` strings in `lib/` (outside core), `TODO/FIXME`
   in `lib/` + tests, stray `print(` in `lib/`, and the protected-path
   diff above. Every user-visible currency amount must name its
   currency (`Star Beans` / `DUST` / `XP`).
3. New case modes belong in `CaseMode` + the single-row selector;
   new currency/display terms belong in this Terminology section
   first, code second.
