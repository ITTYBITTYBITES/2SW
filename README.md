# second_witness

**The 2-Second Witness** — a Flutter memory-speed game: memorize the
stimulus sequence, then answer under time pressure as depth ramps up.
Pure-Dart game core in `lib/core/`, Flutter UI/services around it.

This is an **Android-only** repository: there is no `ios/` directory
and no buildable `web/` platform directory (web code paths such as
`kIsWeb` storage/no-op gateways exist, but no web scaffold — do not
run `flutter create .`).

Design and architecture specs live in `docs/` (`01` screens/modals,
`02` roster/cosmetics, `03` progression/seasonal, `04` monetization/
state, `05` tech architecture, `06` art asset brief).
`docs/DRIFT_AUDIT.md` is the reconciliation layer: it records what
actually shipped per phase, the canonical terminology/flags/test
inventory, and where the older spec docs lag the code. When README,
the specs, and this file disagree, the code (then this repo's
verification commands) wins — and the drift should be fixed in the
same PR.

## Bonus: `slingshot/` (standalone browser game)

`slingshot/` holds **Slingshot Solar**, a separate HTML5 canvas arcade game
that has nothing to do with the Flutter app: no build step, no dependencies,
no web scaffold for the Dart project. Pull the sling, ricochet for combos,
clear 12 levels and then the endless waves. Serve the folder with any static
server (`python3 -m http.server 8000 --directory slingshot`) or open
`slingshot/index.html` directly. Details, controls and scoring are in
`slingshot/README.md`.

## Current state (main through PR #8 / Phase 4c, plus the Phase 1–3 polish pass)

- **Seamless BGM (PR #2):** one loaded track loops natively
  (`ReleaseMode.loop`) on a dedicated player; runs only fade 120ms and
  pause/resume it — never stop, rebuild, rotate or re-decode the loop.
  The SFX pool is completely separate.
- **Streak audio escalation (PR #3):** pitch-tiered chimes at streak
  6 / 10 / every 5th from 15, on the SFX pool only (BGM untouched),
  respecting sound-FX/haptic settings. Voices are claimed atomically
  and their playback rate is restored before their next ordinary cue
  (PR #4).
- **Decoy-rhythm cues (PR #3):** from depth 10 the HUD can warn
  `DIRECTION FLIP — RE-READ` (only when both consecutive rounds asked
  DIRECTION) or `ECHO DECOY — RE-READ`, presentation only.
- **Star Beans exactness (PR #3):** the gift sheet shows the exact
  Star Bean balance delta across run beans, return-streak cadence,
  every pack opened, any burst bonus, and any punchcard completion —
  display matches the balance. (The persisted serialization key is
  still `coins` in core — that is internal and must not change; all
  user-facing text says Star Beans, e.g. "+15 Star Beans" with the
  updated balance underneath.)
- **Web storage (PR #3/#4):** `package:web`-backed `localStorage`
  (same keys as Android files) behind conditional imports, probing at
  startup and mirroring/falling back to in-memory storage if
  localStorage throws (private browsing/quota). Android is unaffected.
- **Run lifecycle pause (this branch):** the run screen observes app
  lifecycle now — backgrounding (notification shade, app switcher, a
  call) freezes every phase wait with elapsed time banked and
  foregrounding continues the round where it stopped, so an away window
  can no longer time the answer window out and cost a shield. The freeze
  is `_runToken`-guarded and separate from the exit modal's freeze.
- **Android hygiene (this branch):** `INTERNET` + `AD_ID` declared in the
  main manifest (AdMob cannot load ads without the former),
  `buildToolsVersion` pin dropped, the hardcoded `org.gradle.java.home`
  removed, `jvmargs` down to `-Xmx2G`, the `System.getenv()` reflection
  hack in `settings.gradle.kts` replaced by a printed warning, and the
  generated `android/build/` report untracked.
- **Perf & memory hygiene (this branch):** `TunnelBackground` paints
  behind its own `RepaintBoundary` (`isComplex`/`willChange`) so the
  HUD and answer grid stop being re-recorded at 60fps; `MainShell`
  mutes the off-screen tab with `TickerMode` so the Hub tunnel does not
  keep scheduling frames while the static Dossier/Rig tab is shown;
  `AppController._save()` and the BGM start/resume paths catch and log
  instead of throwing into the zone; `AdMobGateway.dispose()` releases
  held ads and retry timers. Full report:
  `docs/DRIFT_AUDIT.md` → "Performance & memory hygiene audit".
- **AdMob preload (audit fix):** interstitial loads are single-flight
  guarded with bounded backoff retry; `interstitialPreloaded` requires
  a live ad object so the post-run gate is accurate; rewarded loads
  finishing after timeout are disposed, never shown late. Core ad
  gate rules unchanged.
- **Settings sheet (PR #5):** the Hub gear icon opens a real modal
  settings sheet (SFX/music on-off + volumes, haptics, Restore
  Purchases, version/credits), reusing the Dossier settings panel.
  Reset Progress is deferred (would need a core schema decision).
- **Accessibility (PR #5):** stimulus cards, choice buttons and HUD
  counters carry `Semantics` labels (colour/shape/direction, depth,
  shields, XP), and HUD numerals clamp text scaling so large system
  fonts cannot overflow the tunnel.
- **Ad UX (PR #5):** rewarded loads show a modal loading indicator
  with Cancel at the crate/trial call sites (45s load timeout,
  playback-safe once showing), the BGM bed ducks while an ad is on
  screen and resumes after, and the Hub banner reserves a fixed
  60dp slot so the nav bar never jumps on ad load/fail.
- **CI & tests (PR #5, pinned PR #6):** `.github/workflows/ci.yml`
  runs on PRs to `main` and pushes to `main`, pinned to Flutter
  **3.35.1** (do not float `channel: stable`): `flutter pub get`,
  `flutter analyze lib`, `dart analyze test`,
  `dart run test/run_tests.dart`, `flutter test test/widgets`
  (70 widget cases across 15 files in `test/widgets/`; count the
  files rather than trusting this number if it drifts).
- **Flagged stimulus channels (PR #6):** optional border-state frame
  and hollow/filled polarity rendering, off by default behind
  compile-time flags (see Build & verify). Production runs render the
  legacy card; the channels never touch engine timing or audio.
- **Case modes (PR #7/#8):** the Hub's single-row selector offers all
  five modes — STANDARD and DAILY CASE (core-engine runs), plus three
  UI-layer sessions that share the same debrief/Reward Briefcase tail:
  AUDIT Δ (spot the one changed attribute), STROOP GAUNTLET (call the
  ink, not the word; +5 Star Beans per correct call), and DEAD DROP
  (2–4 step sequence recall that declassifies the next eligible
  dossier log). Selector chips show short labels (`FIELD`, `DROP`, …)
  so five chips fit one phone-width row; assistive names use the
  full mode label, and one plain-language readout line under the row
  explains the selected mode. The observation path (FIELD / AUDIT Δ)
  reads brightest; specialist drills (STROOP / DROP) and the DAILY
  wrapper are set back a step without losing any function.
- **Transitions:** Hub -> Run fades/rises over the shared dark canvas;
  results/debrief keep Material dialog transitions.
- **Phase 1 — run flow & layout:** every phase delay in `RunScreen`
  goes through `_PausableWait` (`_wait`), so the "exit with 1 life
  left" modal freezes the round the instant it opens (`_pauseRunTimers`)
  and STAY resumes with the remaining time — no heart can be lost
  behind the dialog. ABANDON / Android Back run through one guarded
  `_exitToHub` path: `_runToken` invalidates late callbacks, every
  timer is cancelled, buffered input and modal flags are cleared, the
  run is banked silently, and exactly one `pop(false)` returns to the
  Hub. The radar/ripple rings are masked above the tunnel and the
  answer grid sits on an opaque `_AnswerDeck`, so polygons never bleed
  into HEXAGON / SQUARE / CIRCLE / BAR. The top HUD is one compact
  `SafeArea` row (`<- EXIT`, depth/mode + hearts, `+XP`, clamped text
  scaling) with proportional vertical rhythm below it.
- **Phase 2 — hub clarity & mode framing:** the old `STD` chip reads
  `FIELD`; one plain-language readout line under the five-pill selector
  explains the selected mode (`case-mode-readout`); modes carry a
  `CaseModeFamily` (observation / specialist / schedule) so FIELD and
  AUDIT Δ stay brightest while STROOP, DROP and DAILY sit one step
  back. The Reward Briefcase shows `+X Star Beans` and `NEW BALANCE`
  (no `BEAN DELTA` anywhere) and both the gift sheet and the debrief
  carry a mode-framing block above the next-action CTA.
- **Phase 3 — dossier & rig scope:** the Dossier leads with CAREER
  STATS and the `IDENTITY · ACTIVE PROFILE` card (callsign, affinity,
  clearance, single EDIT trigger); the archetype card is explicitly
  tagged `LORE` / `COSMETIC` with a "not an active stat modifier"
  note, and each classified log spells out both gates (`DEPTH 5`,
  `100 BEANS`). The Rig adds one currency legend (Star Beans / Dust /
  XP), a cosmetic-scope note, per-card ownership tags (EQUIPPED /
  OWNED / LOCKED), `COSMETIC · <set>` lines, `BUY <price>` with the
  Star Bean glyph, `SLOT: FIELD TAG` (never `FIELDTAG`) and
  `PACK DROP ONLY` for pack-only outfits. Presentation only — no
  economy, pricing or reward math changed.

## Protected boundaries

Do not modify `lib/core/**`, `test/run_tests.dart`, or
`android/key.properties` in feature/polish work. The Phase 1–3 polish
pass stayed outside these paths too (verified with
`git diff -- lib/core/ test/run_tests.dart android/key.properties`,
which must be empty).

## SFX assets (F3, resolved)

The six bundled `assets/audio/sfx/*.ogg` cues (`click`, `correct`,
`wrong`, `breach`, `caseCleared`, `gift`) were previously
byte-identical copies of the BGM track (~30s music excerpts that held
an SFX voice for their whole length). They are now short, distinct
synthesized cues (0.08–0.60s, generated deterministically by
`tools/generate_sfx_cues.py`); filenames and `pubspec.yaml` entries
are unchanged, and the BGM loop/SFX-pool isolation is untouched.
The unbundled reference `.wav` files in the same directory are left
as-is. BGM provenance: `assets/audio/sfx/CC0_SOURCES.md`.

## Build & verify

```sh
flutter pub get
flutter analyze lib            # expect 0 issues
dart analyze test
dart run test/run_tests.dart   # core checks; expect 0 failed
flutter test test/widgets      # 70 widget cases (15 files)
```

Use Flutter **3.35.1** locally to match CI (newer/older SDKs can
flag different lints).

Android toolchain as checked in: AGP **8.9.1** and Kotlin **2.1.0**
(`android/settings.gradle.kts`), JDK 17, Gradle wrapper
**`gradle-8.11.1-all.zip`** (`android/gradle/wrapper/gradle-wrapper.properties`).
The wrapper was bumped from `8.9-bin` in this pass because AGP 8.9
requires Gradle 8.11.1 (the previous pair was below AGP's minimum, so a
Gradle-driven Android build would fail its version check). The same pass
dropped the `buildToolsVersion` pin and the hardcoded
`org.gradle.java.home`, cut `jvmargs` to `-Xmx2G -XX:MaxMetaspaceSize=1G`,
replaced the `settings.gradle.kts` `System.getenv()` reflection with a
warning, and declared `INTERNET` + `AD_ID` in the main manifest (AdMob
cannot load an ad without `INTERNET`). The bump is
one line of wrapper config; regenerate with
`./gradlew wrapper --gradle-version 8.11.1 --distribution-type all` and
validate with a real `assembleDebug` on a machine with the SDK before
release (see `docs/DRIFT_AUDIT.md` → "Toolchain drift"). The five verification commands above are
exactly the CI steps; there is no separate local-only test list.
CI is the canonical verification path — run the commands locally
if you have the SDK, otherwise rely on the PR's CI `verify` job.

Compile-time flags (all default off/false; pass with
`--dart-define=NAME=true`):

- `STIMULUS_BORDER_CHANNEL` — flagged border-state frame on stimulus
  cards (`bool.fromEnvironment`, `lib/widgets/stimulus_card.dart`).
- `STIMULUS_POLARITY_CHANNEL` — hollow/filled polarity rendering.

AdMob/app IDs in `lib/core/app_config.dart` additionally accept
`String.fromEnvironment` overrides (core-owned; see that file).

Deferred post-v1 (not added): `firebase_analytics` and
`flutter_localizations`. (An unused `TelemetryService` scaffold was
removed as dead code in the Phase 4c audit; see
`docs/DRIFT_AUDIT.md`.)

No `flutter clean` or release builds are part of the normal audit
workflow; stage files by explicit path (never `git add -A`).
