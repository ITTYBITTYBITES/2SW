# 05 — Tech Architecture & Implementation Status

Status: **IMPLEMENTATION COMPLETE (PHASE 1, 2, 3)**. Target stack: **Flutter / Dart**, Android (primary package `com.ittybittybites.the2secondwitness`) + Web mirror from the same codebase. The Godot app is replaced, not ported.

## 1. Visual tokens (from the mockup, locked)

The mockup is the north star for colour and feel: near-black blue canvas,
glowing cyan/violet tunnel rings, one bright primary action, editorial
headers. The old "bordered box around every stat" style is superseded:
open canvas, hairline dividers, generous negative space, typographic
hierarchy doing the work.

| Token | Value | Use |
|---|---|---|
| Canvas | `#05070A` | App background |
| Surface | `#0D1320` | Idle screens, sheets |
| Hairline | `rgba(232,246,255,0.12)` | Dividers, not boxes |
| Text primary | `#F2F7FA` | Headings, values |
| Text secondary | `#8A9BA8` | Captions, labels |
| Volt | `#CCFF00` | Theme VOLT |
| Cyan | `#00E5FF` | Theme CYAN |
| Gold | `#FFB703` | Theme GOLD, Director highlight |
| Crimson | `#FF2A55` | Theme CRIMSON |
| Violet | `#9D4EDD` | Theme VIOLET |
| Solaris | `#FF8C42` | Season skin |
| Chronos | `#E03A8A` | Season skin |
| Ice | `#E8F6FF` | Season skin / stimulus ICE |

Typography (Inter, weights only 500 / 700 / 800):

| Role | Size / weight |
|---|---|
| Display (Hub title) | 44 / 800, tight tracking |
| H1 (view title) | 28 / 800 |
| H2 (section) | 16 / 700, uppercase, letterspaced |
| Body | 15 / 500 |
| Caption / HUD | 12 / 700, uppercase |
| Big numerals (XP ring, depth) | 32 / 800, tabular figures |

Spacing on a 4-point grid: 4, 8, 12, 16, 24, 32, 48, 64. Corner radius is
used sparingly (sheets and the primary CTA); stats are separated by
hairlines and whitespace, not by bordered cards.

## 2. Fake-3D tunnel painter specification

A `CustomPainter` warp tunnel — **not** a real 3D engine, no strobing.
Perspective grid, converging rings, speed lines, and glow, tinted by
the active theme / palette. Inputs only:

- `speedFactor` — derived from depth (clamped, 0.2 at rest to 1.0 deep)
- `lastResult` — idle / correct / wrong / breach / over

States:
- **Idle (Hub):** slow drift, rings breathe. Behind the Hub title.
- **Memorize:** steady speed, stimulus card floats centred over the ring.
  The direction arrow is drawn **inside** the shape with a dark keyline
  (geometry in `06_...` §3).
- **Question:** tunnel locks to a held frame while the timer drains.
- **Correct:** brief speed burst + light flash, then settle.
- **Wrong:** red vignette flash + small shake, then settle.
- **Breach:** tunnel freezes and dims behind the modal.
- **Results:** calm idle drift behind the Debrief sheet.

Reduced-motion: if the OS requests reduced motion, speed lines and
shake are disabled; rings still draw statically. No flashing sequences
at any depth. Web and Android use the identical painter.

Layering: `TunnelBackground` paints inside its own `RepaintBoundary`
(`isComplex: true`, `willChange: true`) and merges its two controllers
once in `initState`. It is the only surface in the app that re-records
every frame, so the boundary keeps the HUD / briefing / answer grid out
of the 60fps repaint. Its tickers obey `TickerMode`: the Navigator mutes
the route under an opaque `RunScreen`, and `MainShell` mutes the
off-screen Hub tab explicitly (see §13).

## 3. Module layout & Completed Code Base

```
lib/
  main.dart                 Entry point, bottom destinations, ad & crashlytics init
  core/
    app_config.dart         Centralized config & confirmed AdMob / Firebase / Play Games slots
    game_state.dart         Load/save, all derived getters
    round_factory.dart      Depth → round (stimuli, timing, question, foils)
    run_engine.dart         State machine: showing / question / feedback / breach / over
    storage_service.dart    File (Android) / localStorage (Web)
    ad_service.dart         Banner, interstitial gate, rewarded surfaces
    billing_service.dart    directors_access, remove_ads, season_pass
    leaderboard_service.dart Play Games leaderboard boundary
    audio_service.dart      SFX / music / haptics (no-op on Web)
    roster_catalog.dart     Manifest-driven operatives and outfits
    pack_engine.dart        Drop rolls, pity, set-bias, Dust forging
  services/
    ad_service.dart         Live AdMob gateway adapter
    audio_service.dart      LiveAudioGateway: seamless looping BGM bed + SFX pool
    billing_service.dart    Live Play Billing gateway adapter
    leaderboard_service.dart Live Play Games gateway adapter
    telemetry_service.dart  Typed analytics event logger
    crashlytics_service.dart Firebase Crashlytics error boundary
    web_storage.dart        Conditional-import factory (web impl / stub elsewhere)
    web_storage_web.dart    package:web localStorage StorageService (+ memory mirror)
    web_storage_stub.dart   Non-web stub (in-memory; Android never calls it)
  widgets/
    tunnel_painter.dart     Fake-3D warp tunnel
    stimulus_card.dart      Shape + colour + arrow inside shape, visual only
    gift_sheet.dart         Case Unseal / gift reveal sheet
  screens/
    hub_screen.dart         Tunnel Hub
    run_screen.dart         Active Run (NO banner on this screen)
    dossier_screen.dart     Field Dossier (+ settings)
    rig_screen.dart         System Rig (+ roster entry)
  theme/
    app_theme.dart          Colour tokens, typography, spacing
```

Rules: screens never compute rank, badges, or entitlements — they ask
`game_state.dart`. Ads never appear in `run_screen.dart`. Billing is
only ever called from `billing_service.dart`. Roster content comes only
from the manifest, never from hardcoded widget lists.

**Asset bundling:** `pubspec.yaml` lists only `assets/manifest.json`,
`assets/roster/`, `assets/seals/`, `assets/modals/` and
`assets/swatches/` (about 1.1 MB). The System Rig theme selector uses
`swatches/swatch_*.png`. The full-resolution optic plates live in
`assets/art_reference/` and must not be listed. Manifest `path` values
are relative to `assets/`; load them as `Image.asset('assets/$path')`
so they resolve under the Web `base-href`. Skip entries with
`bundled: false`.

## 4. Completed Implementation Status Checklist

- [x] **Workspace & Environment**: Cleaned & quarantined imported extras to `_workspace_junk`. Configured JDK 17 (`org.gradle.java.home`).
- [x] **Core Engine & Tests**: Pure Dart core (`lib/core/`) passes 88/88 unit tests with zero analyzer errors.
- [x] **Asset Bundling**: 46 shipped assets declared in `pubspec.yaml` (`roster/`, `seals/`, `modals/`, `swatches/`); `art_reference/` excluded from bundle.
- [x] **UI & Lenses**: TunnelPainter fake-3D warp tunnel, StimulusCard, GiftSheet, HubScreen, RunScreen, DossierScreen, RigScreen, and modals.
- [x] **Billing Adapter (`lib/services/billing_service.dart`)**: Play Billing implementation for `remove_ads` (`remove-ads-default`, one-time, USD 3.99 base), `season_pass` (`quarterly`, auto-renewing P3M, USD 2.99 base), and `directors_access` (`directors-access-default`, one-time, USD 14.99 base) with dynamic runtime pricing (no hardcoded store prices) and `directors_access` supersession.
- [x] **Ad Service (`lib/services/ad_service.dart`)**: AdMob integration with UMP consent, debug test IDs, release production IDs (`ca-app-pub-1566091161594729~3477752177`, banner `ca-app-pub-1566091161594729/8898589492`, rewarded `ca-app-pub-1566091161594729/8515446112`, interstitial `ca-app-pub-1566091161594729/4946532197`), and idle-hub-only banners.
- [x] **Crashlytics (`lib/services/crashlytics_service.dart`)**: Error boundary initialised in `main()`. `telemetry_service.dart` was **removed as dead code** in the Phase 4c audit (never imported; README already declared telemetry deferred) — the typed event log was never wired, so this line no longer lists it.
- [x] **Centralized Config (`lib/core/app_config.dart`)**: Single source of truth for AdMob, Firebase, and Play Games slots with `String.fromEnvironment` overrides.
- [x] **Play Games Gateway (`lib/services/leaderboard_service.dart`)**: Android-only `PlayGamesLeaderboardGateway` (`PlayGamesGateway`) adapter stub, no-op on Web.

## 5. Open Blockers & Pre-Release Checklist (UNSET_BEFORE_RELEASE)

- [x] **Firebase `google-services.json`**: Real `android/app/google-services.json` present locally on PC (`sw-53a01` / `com.ittybittybites.the2secondwitness`), gitignored, superseding placeholder `1:1061200241687:android:sw53a01gameapp`.
- [x] **AdMob Interstitial Unit ID**: Recorded `ca-app-pub-1566091161594729/4946532197` ready for `--dart-define=ADMOB_INTERSTITIAL_ID=...` (maintains post-Debrief fail-open behavior).
- [ ] **Play Console In-App Products & Pricing**: Reconciled Play Console state (`remove_ads` SKU `remove-ads-default`, one-time, USD 3.99 base across 176 regions; `directors_access` SKU `directors-access-default`, one-time, USD 14.99 base; `season_pass` SKU `quarterly`, auto-renewing P3M, USD 2.99 base).
- [ ] **Play Games Leaderboards**: Create and link Leaderboard ID in Play Console to populate `PLAY_GAMES_LEADERBOARD_DEPTH`.
- [ ] **Published UMP Consent & Release Testing**: Final published UMP consent flow verification and first local APK/AAB + device test pass.

## 6. R8/ProGuard Symbolication & Release Notes

- **R8 Mapping & Symbolication**:
  - Gradle R8 minification generates `build/app/outputs/mapping/release/mapping.txt`.
  - Native symbol files (`app.android-arm.symbols`, `app.android-arm64.symbols`, `app.android-x64.symbols`) are generated by Flutter in `build/app/outputs/native-debug-symbols/`.
  - Upload `mapping.txt` and native symbols to Google Play Console and Firebase Crashlytics for automated symbolicated stack traces.

## 7. Legacy App Migration & Store Continuity

- **Package Name**: Preserved strictly as `com.ittybittybites.the2secondwitness` across `android/app/build.gradle.kts`, `MainActivity.kt`, and `AndroidManifest.xml` to ensure seamless Play Store app update continuity.
- **VersionCode Bump**: Must be strictly higher than the prior Godot build `versionCode` (e.g., `400+` in `pubspec.yaml` / `versionCode = 400`).
- **Entitlement Restoration & Pricing**:
  - All product prices (`remove_ads`, `season_pass`, `directors_access`) are fetched dynamically at runtime from Play Billing with zero hardcoded price tables in Dart.
  - Legacy Godot buyers who purchased Director's Access regain their full `directors_access` entitlement via `restorePurchases()` (`applyRestore`), unlocking 4 starting shields and lifetime ad-free status.

## 8. 6-Track Gameplay BGM & SFX Audio System Specification

- **Gameplay-Only BGM (PR #2 seamless loop, supersedes earlier spec)**:
  - BGM plays ONLY during active gameplay (`startGameplayBgm()`).
  - On run end it fades 120ms and **pauses** (`stopGameplayBgm()`); the
    loaded looping source is preserved and `resume()`d next run, so the
    loop is continuous across runs with no stop/rebuild/re-decode.
  - `_currentSlot` is fixed at 0: the track does **not** rotate per run.
- **6-Track Alternating Playlist**:
  - Assets: `assets/audio/bgm/` slots 1..6 (`gameplay_01_observing.ogg` .. `gameplay_06_transmission.ogg`).
  - The loaded track loops natively (`ReleaseMode.loop`); there is no
    slot-to-slot crossfade during a run. The 120ms fade is used only on
    run start/stop transitions.
  - CC0 1.0 Provenance & Preparation Spec:
    - Slot 1 source: `ObservingTheStar.ogg` (SHA-256 `d208059cbe7b21154a9b7844d98ac9ad754617a5a321c5e507d203a907abe665`).
    - Slot 6 source: `transmission.ogg` (SHA-256 `5749841250bf836795f9f83334dc46bc1debf5cf13700a48ab3a873662f64d7e`).
    - Prep spec: RMS 0.075, peak 0.88 (-1.1 dBFS), 0.05s edge fades, 44.1kHz stereo OGG Vorbis.
- **SFX Safeguards & Persistence**:
  - 80 ms minimum per-cue rate floor (`_sfxRateFloor`) and duplicate trigger suppression.
  - Bounded voice pool (max 4 concurrent SFX players) with no voice stealing when saturated; voices are claimed synchronously via `_claimSfxVoice()` reservations (PR #4, F2).
  - Pitch-tiered streak chimes (PR #3) play on the SFX pool only; pitched voices are remembered and their 1.0 rate is restored before their next ordinary cue.
  - Independent Music and SFX volume channels persisted locally and synced with `AppSettings` state.

## 9. Do Not guardrails

- Do not write Flutter/Dart or Godot code during planning.
- Do not add a 5th view, a Sectors/Store/Settings tab, or a second
  source of truth for XP, rank, badges, or entitlements.
- Do not put ads between gates, during a run, or on `run_screen.dart`.
- Do not hardcode store prices or offer `directors_access` at $7.99.
- Do not make Season Pass fully ad-free; do not price `remove_ads`
  near `directors_access`; do not rename `directors_access`.
- Do not sell `remove_ads` after `directors_access`; do not gate any
  question, shield, speed, choice, or XP rate behind cosmetics.
- Do not add a third soft currency, a pay-to-win pack, or a hint that
  removes choices.
- Do not use strobe effects at high depth.
- Do not let `depth` decrease on a wrong answer.

## 10. Addendum — PR #2 / #3 / #4 state (2026-12-28 audit)

- **PR #2 (merged):** seamless BGM (single loaded `ReleaseMode.loop`
  source, 120ms run-transition fade, pause/resume — never rotated or
  re-decoded), run game-feel (pulse/shake/streak heat, input buffer),
  pacing hooks (SIGNAL SHIFT banners, debrief callout), Rig live optic
  previews and Hub flavour lines.
- **PR #3 (merged):** exact coin balance-delta gift display (run +
  cadence + all packs + punchcard), every earned pack opened;
  pitch-tiered streak chimes at 6/10/15+ on the SFX pool only;
  presentation-only decoy-rhythm cues at depth >= 10 (`DIRECTION FLIP`
  gated on consecutive DIRECTION rounds, `ECHO DECOY` on an echoed
  correct value); Hub -> Run fade/slide transition; web
  `localStorage`-backed storage behind conditional imports.
- **PR #4 (follow-up fixes):** F1 (`openOne` returns `PackResult`,
  `pack` assigned in `finishRun` scope), F7 (`final coinsGranted`, dead
  cadence top-up removed), F2 (atomic SFX voice claims via
  `_reservedVoices`/`_pitchedVoiceIndices`, no timer rate-restore,
  `final _currentSlot`), F4/F6 (`package:web` migration with an
  in-memory mirror on failure), F5 (`_prevQuestionAttribute` guard),
  and the direct `web` dependency in `pubspec.yaml`.
- **Audit follow-ups:** F8 (`run_modals.dart` unnecessary
  non-null assertion) fixed and re-confirmed. F9 fixed: the Hub
  daily-crate sheet surfaces the exact coin delta (incl. punchcard
  +200) via `claimCrate`, and `applyDoubleXp` / `grantTrial` now
  return the punchcard coins they landed so their callers surface a
  "Punchcard complete" snackbar instead of granting silently.
  F3 resolved: the six bundled `assets/audio/sfx/*.ogg` cues (formerly
  byte-identical copies of `gameplay_01_observing.ogg`, ~230 KB each)
  are regenerated short distinct cues (0.08–0.60 s) by
  `tools/generate_sfx_cues.py`; filenames/pubspec entries unchanged.
- **AdMob preload audit:** `lib/services/ad_service.dart` now guards
  interstitial loads single-flight (`_loadInFlight`), retries failed
  loads with bounded backoff (5s/15s/30s/60s/60s, max 5, reset on
  success or explicit preload), disposes any replaced ad, and makes
  `interstitialPreloaded` require a live ad object. `showInterstitial`
  fails open on throw, and rewarded loads finishing after the caller
  timeout are disposed instead of shown late (45s load timeout,
  playback-safe once showing). `removeAds`/`directorsAccess`/web
  guards verified: web uses NoOp gateways, the core gate checks
  `isAdFree` + season pass, banners stay hub-only. Core gate rules
  unchanged.
- **Protected boundaries:** `lib/core/**`, `test/run_tests.dart`, and
  `android/key.properties` are not modified by PR #2/#3/#4 work.
- **Verification limitation:** the analysis sandbox used for these PRs
  has no Flutter/Dart SDK (`flutter`/`dart`: command not found), so
  `flutter analyze` and `dart run test/run_tests.dart` were **not**
  run there. Run `flutter pub get`, `flutter analyze lib`, and
  `dart run test/run_tests.dart` (expect 0 analyzer errors and
  88 passed) on a machine with the SDK before release.

## 11. PR #5 launch polish (CI, a11y, settings, tests)

- **Android-only repo:** no `ios/` and no buildable `web/` platform
  directory exists (do not run `flutter create .`). `kIsWeb` code
  paths (localStorage storage, NoOp gateways) remain for the
  service layer only.
- **CI:** `.github/workflows/ci.yml` runs on pull requests and
  pushes to `main`: `flutter pub get`, `flutter analyze lib`,
  `dart analyze test`, `dart run test/run_tests.dart`, and
  `flutter test`.
- **Asset bundling:** `pubspec.yaml` ships `assets/audio/bgm/` plus
  the six explicit `assets/audio/sfx/*.ogg` cues only — no recursive
  `assets/audio/` entry, so the unbundled reference `.wav` files and
  `CC0_SOURCES.md` stay out of the APK.
- **Rewarded-ad loading UI:** crate/trial call sites run behind a
  modal loading indicator with Cancel (`withAdLoadingIndicator` in
  `ui_helpers.dart`); cancelling dismisses the indicator (the ad
  operation itself cannot be aborted mid-load). The rewarded timeout
  is 45s for loading; once the ad is showing, the caller waits for
  playback completion instead of failing mid-reward.
- **Audio focus & banner layout:** BGM ducks (pauses) while an
  interstitial/rewarded ad shows and resumes after
  (`duckBgmForAd`/`restoreBgmAfterAd`, via
  `AppController.withBgmDuckedForAd`). `BannerPlaceholder` reserves a
  fixed 60dp slot whenever a banner is eligible, so the Hub bottom
  nav never jumps on ad load/fail.
- **Settings sheet:** the Hub gear icon opens `showSettingsSheet`
  (Dossier screen file), reusing `_SettingsPanel` (SFX/music/haptics
  and volumes) plus Restore Purchases and a version/credits line.
  Reset Progress is deferred — it must not alter the `lib/core/`
  schema. The Dossier settings section remains as before.
- **Accessibility:** `StimulusCard` and choice buttons carry
  semantics labels (colour/shape/direction, correct/wrong state),
  HUD texts label depth/shields/XP, and HUD numerals clamp text
  scaling (`TextScaler.clamp` 0.85–1.15) to prevent overflow.
- **Widget tests:** `test/widgets/` covers stimulus/choice semantics,
  the debrief -> punchcard snackbar -> gift sheet flow, the settings
  sheet (toggle + restore), the exit-confirm dialog, the Hub crate
  coin delta, and the Rig trial message. `test/run_tests.dart` is
  untouched.
- **Deferred post-v1:** `TelemetryService` wiring,
  `firebase_analytics`, and `flutter_localizations` are deliberately
  not added in PR #5.

## 12. Phase 1–3 UI polish (branch `arena/8454b862-2sw`)

Canonical detail lives in `docs/DRIFT_AUDIT.md` ("Phase 1", "Phase 2",
"Phase 3", "Naming drift", "Toolchain drift"); this is the architecture
summary.

- **Run screen (`lib/screens/run_screen.dart`)**: `_PausableWait`
  replaces every `Future.delayed` in the phase flows. Waits register in
  `_activeWaits`; `_pauseRunTimers()` / `_resumeRunTimers()` freeze and
  continue them (elapsed time is banked, so a paused window never costs
  a heart), and `_cancelRunTimers()` drops them for good on exit or in
  `dispose`. `_onExit` → `_exitToHub` is the single exit path shared
  with `PopScope` (Android Back): it bumps `_runToken`, cancels timers,
  clears `_exitConfirming` / buffered input / banners, banks the run
  without UI, and pops exactly once. Layering is `TunnelBackground` →
  `_RadarMask` → opaque `_AnswerDeck`, so the ripple never reaches the
  cards. HUD helpers `_hudPrimaryLine` / `_hudScoreLine` keep depth,
  mode, hearts and XP on one row with clamped text scaling.
- **Hub (`lib/screens/hub_screen.dart`, `lib/data/case_mode.dart`)**:
  `CaseMode` gained `readout`, `debriefFraming` and `family`; the
  selector renders short labels + a single readout line, and
  `caseModeAccent(mode)` tints the row and the readout dot. Nothing is
  hidden: all five modes stay selectable.
- **Briefcase/debrief (`lib/widgets/gift_sheet.dart`,
  `lib/screens/run_modals.dart`)**: `GiftSheetData.beanBalanceAfter`
  carries the post-run total so the sheet can show `+X Star Beans` and
  `NEW BALANCE`; both surfaces append a mode-framing block from
  `CaseMode.debriefFraming`.
- **Dossier/Rig (`lib/screens/dossier_screen.dart`,
  `lib/screens/rig_screen.dart`)**: Phase 3 hierarchy and scope tags as
  described in `docs/01` §8–§9 and `docs/DRIFT_AUDIT.md`. New shared
  widgets: `ScopeTag` (outlined status tag) and
  `kPurchasesRestoredMessage` in `lib/widgets/ui_helpers.dart`.
- **Tests**: `test/widgets/` is 70 cases across 15 files
  (`run_exit_pause_test`, `hub_mode_framing_test`,
  `dossier_rig_scope_test`, `tunnel_background_layer_test`,
  `run_lifecycle_pause_test` are new on this branch).
- **Android toolchain:** AGP 8.9.1 (Kotlin 2.1.0) is declared in
  `android/settings.gradle.kts`; AGP 8.9 requires Gradle 8.11.1, so the
  wrapper was bumped from `gradle-8.9-bin.zip` to
  `gradle-8.11.1-all.zip`. Validate with a real `assembleDebug` before
  release (nothing Android-side was built in this pass).
- **Not verified in the analysis sandbox**: it has no Flutter/Dart SDK
  (`flutter` / `dart` not found), so `flutter analyze lib`,
  `dart analyze test`, `dart run test/run_tests.dart` and
  `flutter test test/widgets` must be run where the SDK exists (CI).

## 13. Performance & memory hygiene pass (branch `arena/8454b862-2sw`)

Full findings, including the items deliberately left alone, live in
`docs/DRIFT_AUDIT.md` ("Performance & memory hygiene audit"). Summary:

- **Repaint isolation:** `TunnelBackground` now paints behind a
  `RepaintBoundary` with `isComplex` / `willChange` set, and its merged
  repaint listenable is created once in `initState` instead of per
  `build`.
- **Off-screen tabs:** `MainShell` wraps each `IndexedStack` child in
  `TickerMode`. All tabs stay mounted by design; muting the tickers of
  the ones that are not selected is what lets the app go idle on the
  Dossier/Rig tabs instead of scheduling a frame every 16ms for the
  Hub's tunnel. (The Navigator already mutes the Hub's route while an
  opaque `RunScreen` covers it.)
- **Error containment:** `AppController._save()` and
  `LiveAudioGateway._startBgmInternal` / `_resumeBgmInternal` now catch
  and log instead of throwing into the zone — all three are
  `unawaited` fire-and-forget calls, and the storage/file adapter in
  `lib/core/` is intentionally unguarded.
- **Ad teardown:** `AdMobGateway.dispose()` releases both held ads and
  cancels both retry timers; `AppController.dispose()` calls it for the
  live gateway, alongside the existing audio and billing disposal.
- **Run lifecycle:** `_RunScreenState` registers an `AppLifecycleListener`
  (disposed with the screen). Leaving the foreground freezes every phase
  wait (`_pauseRunTimers()`), returning continues them, and the away
  window is discounted from `_questionShownAt` / `_bufferedAt`.
  Backgrounding can no longer time the answer window out; `_runToken` is
  captured at freeze time so a round that was overtaken while the app was
  away is never resumed. Covered by `run_lifecycle_pause_test`.
- **Android build hygiene:** manifest `INTERNET` + `AD_ID`, no
  `buildToolsVersion` pin, no hardcoded `org.gradle.java.home`,
  `-Xmx2G` daemon heap, no `System.getenv()` reflection in
  `settings.gradle.kts`, `android/build/` untracked. Unbuilt here — run
  `flutter build apk --debug` on JDK 17 before release.
- **Crashlytics:** dependencies and init code are in place but
  `google-services.json` and the `google-services` Gradle plugin are
  missing, so `Firebase.initializeApp()` throws into the existing
  `try/catch` and the error boundary is never installed (no crash
  reporting in release). See `docs/DRIFT_AUDIT.md`.
