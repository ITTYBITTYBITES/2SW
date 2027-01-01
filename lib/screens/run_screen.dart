// Phase 2: Active Run — full-screen takeover (docs/01 §3).
// ZERO banner. ZERO bottom nav. Drives the pure RunEngine; no timers
// or game math live here beyond sequencing its phases.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/ad_service.dart';
import '../core/audio_service.dart';
import '../core/daily_case.dart';
import '../core/round_factory.dart';
import '../core/run_engine.dart';
import '../data/audit_delta.dart';
import '../data/case_mode.dart';
import '../data/dead_drop.dart';
import '../data/operatives.dart';
import '../data/stroop_gauntlet.dart';
import '../services/analytics_service.dart';
import '../services/audio_service.dart' as live_audio;
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/gift_sheet.dart';
import '../widgets/stimulus_card.dart';
import '../widgets/tunnel_painter.dart';
import 'run_modals.dart';

/// A cancellable, pause-aware delay for ONE run phase.
///
/// Round pacing lives in awaited delays (memorize, answer window,
/// feedback, recall); a plain [Future.delayed] keeps running when a
/// modal opens on top of the run, which is how a heart could be lost
/// behind the exit-confirmation dialog. Every phase delay goes
/// through this helper instead, so the exit flow can freeze the round
/// the instant the modal opens and resume the exact remaining time
/// when the player decides to stay (no penalty for the paused window).
///
/// [cancel] stops the pending timer and deliberately never completes
/// the future: a cancelled phase belongs to a dying round, so its
/// continuation must not run at all.
class _PausableWait {
  _PausableWait(this.duration);

  final Duration duration;
  final Completer<void> _completer = Completer<void>();
  Duration _elapsed = Duration.zero;
  Stopwatch? _stopwatch;
  Timer? _timer;
  bool _finished = false;
  bool _cancelled = false;

  Future<void> get future => _completer.future;

  bool get isDone => _finished || _cancelled;

  /// Begin timing (or continue from the accumulated elapsed time).
  void start() {
    if (isDone || _timer != null) return;
    final remaining = duration - _elapsed;
    _stopwatch = Stopwatch()..start();
    _timer = Timer(remaining.isNegative ? Duration.zero : remaining, _complete);
  }

  void _complete() {
    if (isDone) return;
    _finished = true;
    _timer = null;
    _stopwatch?.stop();
    if (!_completer.isCompleted) _completer.complete();
  }

  /// Freeze the phase: the pending timer is dropped and the elapsed
  /// portion is remembered for [resume].
  void pause() {
    final timer = _timer;
    if (isDone || timer == null) return;
    timer.cancel();
    _timer = null;
    final watch = _stopwatch;
    if (watch != null) {
      watch.stop();
      _elapsed += watch.elapsed;
    }
  }

  /// Continue from the remaining time (never past [duration]).
  void resume() {
    if (isDone || _timer != null) return;
    start();
  }

  /// Drop the wait entirely; the awaiting continuation never resumes.
  void cancel() {
    if (isDone) return;
    _cancelled = true;
    _timer?.cancel();
    _timer = null;
    _stopwatch?.stop();
  }
}

/// Audit/Delta presentation phases (UI-layer only; see _playAuditRound).
enum _AuditPhase { showingBefore, showingAfter, question, feedback }

/// Stroop Gauntlet presentation phases (UI-layer only).
enum _StroopPhase { question, feedback }

/// Dead Drop presentation phases (UI-layer only).
enum _DeadDropPhase { showing, recall, feedback }

/// Immutable snapshot of a single presented engine round (H-01 / H-02).
///
/// Bundling [roundId], [prompt], [choices], [expectedAnswer], and
/// [targetStimulus] into one object swapped atomically in [setState]
/// ensures the prompt, choice grid, feedback card (at Depth 11+), and
/// tap grader always refer to the exact same round.
class _StampedRound {
  final int roundId;
  final Round round;
  final String prompt;
  final List<Choice> choices;
  final int expectedAnswer;
  final Stimulus targetStimulus;

  _StampedRound({
    required this.roundId,
    required this.round,
  })  : prompt = _buildPrompt(round),
        choices = List<Choice>.unmodifiable(round.choices),
        expectedAnswer = round.correctIndex,
        targetStimulus = round.stimuli[round.targetIndex];

  static String _buildPrompt(Round round) {
    final attrLabel = switch (round.questionAttribute) {
      Attribute.color => 'COLOUR',
      Attribute.shape => 'SHAPE',
      Attribute.direction => 'DIRECTION',
    };
    final target = round.targetIndex == 0
        ? '1ST'
        : round.targetIndex == 1
            ? '2ND'
            : '3RD';
    return 'WHAT $attrLabel WAS THE '
        '${round.stimuli.length == 1 ? '' : '$target '}CARD?';
  }
}

/// Immutable snapshot of one Audit/Delta round (M-05).
class _StampedAuditRound {
  final int roundId;
  final AuditDeltaRound round;
  final Attribute expectedAnswer;

  _StampedAuditRound({
    required this.roundId,
    required this.round,
  }) : expectedAnswer = round.changedAttribute;
}

/// Default round count for UI-layer sprint sessions (Audit Δ, Stroop
/// Gauntlet, Dead Drop): 10-round Sprint.
const int defaultSprintRoundCount = 10;

/// Maximum configurable round count for UI-layer sprint sessions.
const int maxSprintRoundCount = 30;

class RunScreen extends StatefulWidget {
  final AppController controller;
  final bool isCaseRun;

  /// Phase 4 case mode. [CaseMode.standard] (default) keeps the
  /// legacy engine-driven run; [CaseMode.dailyCase] marks a case run
  /// (also implied by [isCaseRun] for existing call sites);
  /// [CaseMode.auditDelta] swaps in the UI-layer Audit/Delta round
  /// flow (see _playAuditRound) without touching the core engine.
  final CaseMode caseMode;

  /// Audit/Delta only: seed for the round generator (tests pin it
  /// for deterministic before/after pairs; null = device-random).
  final int? auditRandomSeed;

  /// Audit/Delta only: rounds per session before debrief routing.
  final int auditRoundCount;

  /// Stroop Gauntlet only: seed for the round generator (tests pin
  /// it; null = device-random) and rounds per session.
  final int? stroopRandomSeed;
  final int stroopRoundCount;

  /// Dead Drop only: seed for the sequence generator (tests pin
  /// it; null = device-random) and rounds per session.
  final int? deadDropRandomSeed;
  final int deadDropRoundCount;

  /// Standard / Daily engine runs only: seed for the round generator
  /// (tests pin it for deterministic rounds; null = device-random).
  /// UI-layer modes use their own seed parameters above.
  final int? runRandomSeed;

  /// Phase 3 flagged presentation channels (border-state frame +
  /// hollow/filled polarity). Null means the production flags
  /// (off by default), so existing runs render the legacy card;
  /// tests inject an explicit config to exercise the enabled paths.
  final StimulusChannelConfig? stimulusChannels;

  const RunScreen({
    super.key,
    required this.controller,
    required this.isCaseRun,
    this.caseMode = CaseMode.standard,
    this.auditRandomSeed,
    this.auditRoundCount = defaultSprintRoundCount,
    this.stroopRandomSeed,
    this.stroopRoundCount = defaultSprintRoundCount,
    this.deadDropRandomSeed,
    this.deadDropRoundCount = defaultSprintRoundCount,
    this.runRandomSeed,
    this.stimulusChannels,
  });

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen> with TickerProviderStateMixin {
  // Mutable (not final): RUN AGAIN builds a fresh engine so a newly
  // armed daily-double / changed entitlements apply to the replay.
  late RunEngine _engine;
  bool _activeCaseRun = false;
  int _runMultiplier = 1;

  /// True when THIS run (or current replay) consumed `dailyDoubleNextRun`
  /// in `runConfig()`. Refunded ONLY if the player exits with zero
  /// answered attempts (PR-F zero-answer EXIT hygiene).
  bool _consumedDailyDouble = false;
  TunnelState _tunnelState = TunnelState.idle;
  int _stimulusIndex = 0;
  int _runToken = 0;
  int _nextRoundId = 0;
  _StampedRound? _activeRound;
  bool _inputLocked = true;
  int? _breachCountdownSeconds;
  int? _selectedChoice;
  bool _finishing = false;

  // --- Run-flow pause / exit (Phase 1 freeze fix) ---
  /// Every in-flight phase delay of the current round (memorize, answer
  /// window, feedback, recall). Paused as a set when the exit
  /// confirmation modal opens.
  final Set<_PausableWait> _activeWaits = {};
  bool _timersPaused = false;

  // --- OS lifecycle freeze (P1: backgrounding must not cost a heart) ---
  /// True while the OS has the app out of the foreground. Deliberately a
  /// separate flag from [_timersPaused] so the exit modal and the OS can
  /// never un-freeze each other's round: each owner resumes only what it
  /// paused (see [_resumeAfterLifecyclePause]).
  bool _lifecyclePaused = false;

  /// Completed when [_resumeAfterLifecyclePause] (or [dispose]) runs so
  /// post-ad transitions (Debrief / GiftSheet / Replay) never present
  /// underneath an active fullscreen ad (H-06).
  Completer<void>? _foregroundCompleter;

  // --- Route-coverage freeze (H-04: covered route must not tick/mutate) ---
  /// True while another route (dialog, sheet, or pushed page) sits above
  /// this RunScreen (`ModalRoute.of(context)?.isCurrent == false`). Kept
  /// separate from [_exitConfirming] and [_lifecyclePaused] so each pause
  /// owner releases only its own freeze.
  bool _routeCovered = false;

  /// True once focus loss freezes an active round; cleared only when the
  /// player taps RESUME (or the run ends/exits), so returning from OS
  /// focus loss keeps the PAUSED overlay up instead of auto-resuming.
  bool _explicitlyPaused = false;
  bool _resumeTapGuarded = false;
  Timer? _resumeTapGuardTimer;
  DateTime? _pauseOwnerStartedAt;
  int _pauseOwnerToken = 0;

  bool get _hasPauseOwner =>
      _exitConfirming ||
      _lifecyclePaused ||
      _routeCovered ||
      _explicitlyPaused;

  bool get _isTapLocked =>
      _inputLocked ||
      _exitConfirming ||
      _exited ||
      _routeCovered ||
      _lifecyclePaused ||
      _explicitlyPaused ||
      _resumeTapGuarded ||
      _finishing ||
      _breachCountdownSeconds != null;

  bool get _isInActiveRound {
    if (_exited || _finishing || _exitConfirming || _routeCovered) {
      return false;
    }
    if (widget.controller.isAdPresenting) return false;
    if (_isAuditMode) return _activeAuditRound != null;
    if (_isStroopMode) return _stroopRound != null;
    if (_isDeadDropMode) return _deadDropSequence.isNotEmpty;
    if (_breachCountdownSeconds != null) return true;
    return _activeRound != null &&
        (_engine.state == RunState.showing ||
            _engine.state == RunState.question ||
            _engine.state == RunState.feedback);
  }

  /// Registered in [initState], disposed with the screen. `AppLifecycleListener`
  /// rather than a raw `WidgetsBindingObserver`: it owns the observer
  /// registration itself, so there is nothing to leak.
  late final AppLifecycleListener _lifecycleListener;

  /// True once the player confirmed exit: every late callback from the
  /// dying round is ignored and the screen pops exactly once.
  bool _exited = false;

  // --- Game-feel animations (visual only; engine timing untouched) ---
  /// 55ms scale-pulse on correct taps (spec: 40–60ms shutter snap).
  late final AnimationController _pulseController;
  /// Tight horizontal shake on wrong taps.
  late final AnimationController _shakeController;
  /// Inter-round transition lock progress bar (drives _TransitionLockBar).
  late final AnimationController _lockBarController;

  // --- Pacing hooks (local to this screen; no core changes) ---
  /// Phase-shift banner text + its 0.6s dismiss timer.
  String? _bannerText;
  Timer? _bannerTimer;
  int _maxDepthSeenThisRun = 1;

  /// Response-time / miss tracking for the ONE debrief callout.
  DateTime? _questionShownAt;
  final List<Duration> _responseTimes = [];
  final Map<String, int> _missedByAttribute = {};
  final Map<String, int> _missedInk = {}; // colour label -> wrong/timeout count
  int _timeoutCount = 0;

  /// Decoy-rhythm cue for the current round (presentation only):
  /// set when the target flips direction vs the previous round, or
  /// the correct value echoes the previous round's (autopilot trap).
  String? _decoyCue;
  Stimulus? _prevTarget;
  String? _prevCorrectValue;
  Attribute? _prevQuestionAttribute;

  // --- Audit/Delta session (UI-layer; core engine untouched) ---
  _AuditPhase _auditPhase = _AuditPhase.showingBefore;
  _StampedAuditRound? _activeAuditRound;
  late final math.Random _auditRng;
  int _auditTotal = defaultSprintRoundCount;
  int _auditRoundIndex = 0;
  int _auditCorrect = 0;
  int _auditAnswered = 0;
  int _auditStreak = 0;
  int _auditBestStreak = 0;
  int? _auditSelectedIndex;
  bool _auditOutcomeCorrect = false;
  final Map<String, List<bool>> _auditOutcomes = {};

  static const Duration _auditExposure = Duration(milliseconds: 1000);
  static const Duration _auditAnswerWindow = Duration(seconds: 3);
  static const Duration _auditFeedback = Duration(milliseconds: 650);
  static const Duration _roundFeedback = Duration(milliseconds: 650);

  // --- Stroop Gauntlet session (UI-layer; core engine untouched) ---
  _StroopPhase _stroopPhase = _StroopPhase.question;
  StroopRound? _stroopRound;
  int _stroopRoundId = 0;
  late final math.Random _stroopRng;
  int _stroopTotal = defaultSprintRoundCount;
  int _stroopRoundIndex = 0;
  int _stroopCorrect = 0;
  int _stroopAnswered = 0;
  int _stroopStreak = 0;
  int _stroopBestStreak = 0;
  StimulusColor? _stroopSelected;
  bool _stroopOutcomeCorrect = false;
  final Map<String, List<bool>> _stroopOutcomes = {};

  static const Duration _stroopAnswerWindow = Duration(seconds: 3);

  /// Star Bean burst: +5 per correct ink call, banked through
  /// AppController.finishRun's bonusCoins (GiftSheet Star Beans).
  int get _stroopBonusBeans => _stroopCorrect * 5;

  // --- Dead Drop session (UI-layer; core engine untouched) ---
  _DeadDropPhase _deadDropPhase = _DeadDropPhase.showing;
  List<int> _deadDropSequence = const [];
  int _deadDropRoundId = 0;
  late final math.Random _deadDropRng;
  int _deadDropTotal = defaultSprintRoundCount;
  int _deadDropRoundIndex = 0;
  int _deadDropCompleted = 0;
  int _deadDropAttempted = 0;
  int _deadDropProgress = 0;
  int? _deadDropFlashIndex;
  int _deadDropStreak = 0;
  int _deadDropBestStreak = 0;
  bool _deadDropOutcomeCorrect = false;
  int _deadDropUnlockedLogs = 0;
  String? _deadDropUnlockedLogTitle;
  final Map<String, List<bool>> _deadDropOutcomes = {};

  static const Duration _deadDropFlashStep = Duration(milliseconds: 450);
  static const Duration _deadDropFlashGap = Duration(milliseconds: 180);
  static const Duration _deadDropRecallWindow = Duration(seconds: 4);
  static const Duration _deadDropFeedback = Duration(milliseconds: 900);

  /// Dead Drop lore targets the player's current operative profile
  /// (same resolution as the Dossier screen).
  OperativeProfile get _deadDropProfile =>
      OperativesCatalog.profileFor(widget.controller.avatarId) ??
      OperativesCatalog.seeded.operatives.first;

  /// Currently presented audit stimulus (before, then after).
  Stimulus? get _auditStimulus {
    final round = _activeAuditRound?.round;
    if (round == null) return null;
    return _auditPhase == _AuditPhase.showingBefore
        ? round.before
        : round.after;
  }

  /// Whether the caller requested a Daily Case run. Explicit non-case
  /// modes never arm the case evaluator, and explicit `isCaseRun: false`
  /// cannot be overridden by `caseMode: CaseMode.dailyCase`.
  bool get _requestedCaseRun =>
      widget.isCaseRun &&
      (widget.caseMode == CaseMode.dailyCase ||
          widget.caseMode == CaseMode.standard);

  /// Effective mode for the currently active run. Once today's Daily
  /// Case is claimed (or when `isCaseRun` is false), Daily Case resolves
  /// to [CaseMode.standard] so RUN AGAIN and re-entry cannot re-arm or
  /// mislabel a standard run as a Daily Case.
  CaseMode get _effectiveMode {
    if (widget.caseMode == CaseMode.dailyCase) {
      return _activeCaseRun ? CaseMode.dailyCase : CaseMode.standard;
    }
    if (widget.caseMode != CaseMode.standard) return widget.caseMode;
    return _activeCaseRun ? CaseMode.dailyCase : CaseMode.standard;
  }

  bool get _isAuditMode => _effectiveMode == CaseMode.auditDelta;
  bool get _isStroopMode => _effectiveMode == CaseMode.stroopGauntlet;
  bool get _isDeadDropMode => _effectiveMode == CaseMode.deadDrop;

  /// UI-layer sessions (core RunEngine never started): their
  /// completion banks through the shared _finishRun tail with a
  /// locally built RunResult instead.
  bool get _isUiLayerMode => _isAuditMode || _isStroopMode || _isDeadDropMode;
  bool get _isCaseModeRun => _activeCaseRun;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      // Any state that is not the foreground freezes the round; whatever
      // order the platform reports them in, the guard makes repeats a
      // no-op (see _pauseForLifecycle). Resume only on onResume (not
      // onRestart, which fires while still hidden during AdActivity exit).
      onInactive: _pauseForLifecycle,
      onHide: _pauseForLifecycle,
      onPause: _pauseForLifecycle,
      onDetach: _pauseForLifecycle,
      onResume: _resumeAfterLifecyclePause,
    );
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 55),
      vsync: this,
    );
    _shakeController = AnimationController(
      duration: const Duration(milliseconds: 220),
      vsync: this,
    );
    _lockBarController = AnimationController(
      duration: _roundFeedback,
      vsync: this,
    );
    widget.controller.audioGateway.startGameplayBgm();
    final config = widget.controller.runConfig(isCaseRun: _requestedCaseRun);
    _activeCaseRun = config.isCaseRun;
    _runMultiplier = config.multiplier;
    _consumedDailyDouble = config.consumedDailyDouble;
    _engine = RunEngine(
      rng: widget.runRandomSeed == null
          ? null
          : math.Random(widget.runRandomSeed),
      startingShields: config.shields,
      xpMultiplier: config.multiplier,
      rankSpeedOffset: config.speedOffset,
      isCaseRun: config.isCaseRun,
      caseCheck: config.caseCheck,
    );
    AnalyticsService.logRunStart(_engine.depth);
    if (_isAuditMode) {
      _auditTotal = widget.auditRoundCount.clamp(1, maxSprintRoundCount);
      _auditRng = math.Random(widget.auditRandomSeed);
      _playAuditRound();
    } else if (_isStroopMode) {
      _stroopTotal = widget.stroopRoundCount.clamp(1, maxSprintRoundCount);
      _stroopRng = math.Random(widget.stroopRandomSeed);
      _playStroopRound();
    } else if (_isDeadDropMode) {
      _deadDropTotal =
          widget.deadDropRoundCount.clamp(1, maxSprintRoundCount);
      _deadDropRng = math.Random(widget.deadDropRandomSeed);
      _playDeadDropRound();
    } else {
      _playRound(_engine.start());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (!isCurrent) {
      _pauseForRouteCovered();
    } else {
      _resumeAfterRouteCovered();
    }
  }

  @override
  void dispose() {
    _exited = true;
    _inputLocked = true;
    _completeForegroundWaiter();
    _lifecycleListener.dispose();
    _runToken++;
    _cancelRunTimers();
    _bannerTimer?.cancel();
    _pulseController.dispose();
    _shakeController.dispose();
    _lockBarController.dispose();
    widget.controller.audioGateway.stopGameplayBgm();
    super.dispose();
  }

  /// Pause-aware replacement for `Future.delayed` in every phase flow.
  /// Registered so the exit modal can freeze (or drop) it.
  Future<void> _wait(Duration duration) {
    final wait = _PausableWait(duration);
    _activeWaits.add(wait);
    wait.future.whenComplete(() => _activeWaits.remove(wait));
    wait.start();
    if (_timersPaused) wait.pause();
    return wait.future;
  }

  /// Cancel superseded phase waits (e.g. a pending answer-window timer
  /// once an answer lands) without altering pause ownership.
  void _clearPendingWaits() {
    for (final wait in List<_PausableWait>.of(_activeWaits)) {
      wait.cancel();
    }
    _activeWaits.clear();
  }

  /// Freeze every pending round timer (called the moment the exit
  /// confirmation modal opens, so no heart can be lost behind it).
  void _pauseRunTimers() {
    if (_timersPaused) return;
    _timersPaused = true;
    for (final wait in List<_PausableWait>.of(_activeWaits)) {
      wait.pause();
    }
    if (_lockBarController.isAnimating) {
      _lockBarController.stop(canceled: false);
    }
  }

  /// Resume the frozen timers with their remaining time: the paused
  /// window never counts against the player.
  void _resumeRunTimers() {
    if (!_timersPaused) return;
    _timersPaused = false;
    for (final wait in List<_PausableWait>.of(_activeWaits)) {
      wait.resume();
    }
    final inFeedback = (!_isUiLayerMode && _engine.state == RunState.feedback) ||
        (_isAuditMode && _auditPhase == _AuditPhase.feedback);
    if (inFeedback &&
        _lockBarController.value > 0 &&
        _lockBarController.value < 1) {
      _lockBarController.forward();
    }
  }

  /// Drop every pending round timer for good (exit / dispose).
  void _cancelRunTimers() {
    _timersPaused = false;
    _resumeTapGuardTimer?.cancel();
    _resumeTapGuardTimer = null;
    _resumeTapGuarded = false;
    _clearPendingWaits();
    _lockBarController.stop();
    _lockBarController.value = 0;
  }

  void _completeForegroundWaiter() {
    final waiter = _foregroundCompleter;
    _foregroundCompleter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete();
    }
  }

  void _markPauseOwnerEntered() {
    if (_pauseOwnerStartedAt == null) {
      _pauseOwnerStartedAt = DateTime.now();
      _pauseOwnerToken = _runToken;
    }
  }

  /// Enforce the invariant `_timersPaused == _hasPauseOwner` whenever
  /// starting a phase/run or releasing a pause owner, and reconcile
  /// lifecycle/route tokens to the current [_runToken] once all pause
  /// owners have cleared (H-06).
  void _reconcileTimerPauseState() {
    if (_exited || _finishing) return;
    if (_hasPauseOwner) {
      _markPauseOwnerEntered();
      _pauseRunTimers();
    } else {
      final startedAt = _pauseOwnerStartedAt;
      _pauseOwnerStartedAt = null;
      if (startedAt != null && _pauseOwnerToken == _runToken) {
        // The away/paused window is not thinking time: shift the
        // response-time anchor once all pause owners clear.
        final away = DateTime.now().difference(startedAt);
        final shownAt = _questionShownAt;
        if (shownAt != null) _questionShownAt = shownAt.add(away);
      }
      _pauseOwnerToken = _runToken;
      _resumeRunTimers();
    }
  }

  /// Wait until any fullscreen ad has dismissed and the app has returned
  /// to the foreground before presenting post-ad UI (Debrief / GiftSheet)
  /// or launching a replayed run (C-03 / H-06). Unwinds immediately on
  /// dispose so nothing can hang.
  Future<void> _waitForAdAndForeground() async {
    while (mounted && !_exited) {
      if (widget.controller.isAdPresenting) {
        await widget.controller.whenAdDismissed;
        continue;
      }
      if (_lifecyclePaused) {
        final waiter = _foregroundCompleter ??= Completer<void>();
        await waiter.future;
        continue;
      }
      break;
    }
  }

  // --- OS lifecycle: freeze the round, never the score ---------------
  /// Freeze every phase wait (memorize, answer window, feedback, recall,
  /// or post-breach countdown) the moment the app leaves the foreground
  /// or loses focus (`inactive`, `hidden`, `paused`, `detached`).
  /// Track [_lifecyclePaused] even during [_finishing] so post-ad
  /// debrief/gift/replay flows know when a fullscreen ad still covers
  /// the Flutter Activity (H-06).
  void _pauseForLifecycle() {
    if (_exited) return;
    _lifecyclePaused = true;
    if (_finishing || _exitConfirming || widget.controller.isAdPresenting) {
      if (!_finishing) _reconcileTimerPauseState();
      return;
    }
    if (_isInActiveRound && !_explicitlyPaused) {
      _explicitlyPaused = true;
      _resumeTapGuardTimer?.cancel();
      _resumeTapGuardTimer = null;
      _resumeTapGuarded = false;
    }
    _reconcileTimerPauseState();
    if (mounted) setState(() {});
    debugPrint(
        '[RunScreen] lifecycle freeze (timers paused, explicitPaused=$_explicitlyPaused)');
  }

  /// Clear [_lifecyclePaused] on return and unblock any post-ad foreground
  /// waiter (H-06). If [_explicitlyPaused] was armed by active-round
  /// focus loss, keep timers frozen and keep the PAUSED overlay visible
  /// until the player taps RESUME.
  void _resumeAfterLifecyclePause() {
    final wasPaused = _lifecyclePaused;
    _lifecyclePaused = false;
    _completeForegroundWaiter();
    _reconcileTimerPauseState();
    if (mounted && !_finishing) setState(() {});
    if (wasPaused && !_exited && !_finishing && !_hasPauseOwner) {
      debugPrint('[RunScreen] lifecycle resume (timers unpaused)');
    }
  }

  /// Dismiss the PAUSED overlay, restore round timers without counting
  /// the paused duration, and arm a ~350 ms post-resume tap guard so
  /// tapping RESUME or dismissing a banner never registers as a guess.
  void _onExplicitResume() {
    if (!_explicitlyPaused || _exited || _finishing) return;
    _explicitlyPaused = false;
    _resumeTapGuardTimer?.cancel();
    _resumeTapGuarded = true;
    _resumeTapGuardTimer = Timer(const Duration(milliseconds: 350), () {
      _resumeTapGuardTimer = null;
      if (!mounted || _exited) return;
      setState(() => _resumeTapGuarded = false);
    });
    _reconcileTimerPauseState();
    if (mounted && !_finishing) setState(() {});
    debugPrint('[RunScreen] explicit resume tapped (tap guard armed for 350ms)');
  }

  /// Freeze every phase wait when another route covers this RunScreen
  /// (H-04) so a covered route cannot tick timers or mutate run state.
  /// Track [_routeCovered] even while [_finishing] so replay transitions
  /// never inherit a stale [_timersPaused] flag (H-06).
  void _pauseForRouteCovered() {
    if (_exited) return;
    _routeCovered = true;
    if (_finishing) return;
    _reconcileTimerPauseState();
    debugPrint('[RunScreen] route covered (timers paused)');
  }

  /// Un-freeze when this RunScreen becomes the current route again,
  /// reconciling pause state once all pause owners clear (H-06).
  void _resumeAfterRouteCovered() {
    final wasCovered = _routeCovered;
    _routeCovered = false;
    _reconcileTimerPauseState();
    if (mounted && !_finishing) setState(() {});
    if (wasCovered && !_exited && !_finishing && !_hasPauseOwner) {
      debugPrint('[RunScreen] route uncovered (timers unpaused)');
    }
  }

  static const List<int> _shiftTiers = [10, 15, 20, 30, 40, 50];

  void _maybeShowShiftBanner(int newDepth) {
    if (newDepth <= _maxDepthSeenThisRun) return;
    _maxDepthSeenThisRun = newDepth;
    if (!_shiftTiers.contains(newDepth)) return;
    _bannerTimer?.cancel();
    setState(() => _bannerText = 'DEPTH $newDepth — SIGNAL SHIFT');
    _bannerTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _bannerText = null);
    });
  }

  /// Presentation-only decoy telegraph (depth >= 10): warns when the
  /// target direction flips vs last round or the answer echoes the
  /// previous round's correct value — breaking muscle-memory taps.
  /// F5: DIRECTION FLIP only fires when BOTH consecutive rounds asked
  /// about direction (same colour+shape with a flipped direction is
  /// only a direction trap when direction was actually being read).
  void _updateDecoyCue(Round round) {
    String? cue;
    if (round.depth >= 10) {
      final target = round.stimuli[round.targetIndex];
      final prev = _prevTarget;
      if (prev != null &&
          round.questionAttribute == Attribute.direction &&
          _prevQuestionAttribute == Attribute.direction &&
          target.color == prev.color &&
          target.shape == prev.shape &&
          target.direction != prev.direction) {
        cue = 'DIRECTION FLIP — RE-READ';
      } else if (_prevCorrectValue != null &&
          round.correctValue == _prevCorrectValue) {
        cue = 'ECHO DECOY — RE-READ';
      }
    }
    final target = round.stimuli[round.targetIndex];
    _prevTarget = target;
    _prevCorrectValue = round.correctValue;
    _prevQuestionAttribute = round.questionAttribute;
    if (_decoyCue != cue) {
      setState(() => _decoyCue = cue);
    }
  }

  Future<void> _playRound(Round round) async {
    if (!mounted || _exited || _finishing) return;
    final token = ++_runToken;
    _reconcileTimerPauseState();
    _clearPendingWaits();
    final stamped = _StampedRound(roundId: ++_nextRoundId, round: round);
    _inputLocked = true;
    _breachCountdownSeconds = null;
    setState(() {
      _activeRound = stamped;
      _stimulusIndex = 0;
      _selectedChoice = null;
      _tunnelState = TunnelState.memorize;
    });
    _maybeShowShiftBanner(round.depth);
    _updateDecoyCue(round);
    // Serial memorize: each stimulus for memorizeSeconds, 180 ms gap.
    for (var i = 0; i < round.stimuli.length; i++) {
      if (token != _runToken ||
          !mounted ||
          _exited ||
          _activeRound?.roundId != stamped.roundId) {
        return;
      }
      setState(() => _stimulusIndex = i);
      await _wait(
          Duration(milliseconds: (round.memorizeSeconds * 1000).round()));
      if (token != _runToken ||
          !mounted ||
          _exited ||
          _activeRound?.roundId != stamped.roundId) {
        return;
      }
      if (i < round.stimuli.length - 1) {
        await _wait(const Duration(milliseconds: 180));
      }
    }
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _activeRound?.roundId != stamped.roundId) {
      return;
    }
    _engine.showComplete();
    _questionShownAt = DateTime.now();
    _inputLocked = false;
    setState(() => _tunnelState = TunnelState.question);
    // Answer window: timeout counts as wrong. Cross-round buffered taps
    // are intentionally removed (H-02) so stale taps can never auto-grade
    // against a newly shuffled choice grid.
    await _wait(
        Duration(milliseconds: (round.answerWindowSeconds * 1000).round()));
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _activeRound?.roundId != stamped.roundId) {
      return;
    }
    if (_engine.state == RunState.question && !_inputLocked) {
      await _onAnswer(-1, roundId: stamped.roundId); // timeout
    }
  }

  /// Pause-aware 3-second countdown after a SIGNAL LOST breach repair so
  /// the resumed stimulus never flashes unexpectedly before the player is
  /// ready (Known Issue #2).
  Future<void> _runBreachCountdown(Round resumedRound) async {
    if (!mounted || _exited || _finishing) return;
    final token = ++_runToken;
    _reconcileTimerPauseState();
    _clearPendingWaits();
    _inputLocked = true;
    for (var remaining = 3; remaining >= 1; remaining--) {
      if (token != _runToken || !mounted || _exited || _finishing) return;
      setState(() {
        _breachCountdownSeconds = remaining;
        _tunnelState = TunnelState.breach;
      });
      await _wait(const Duration(seconds: 1));
      if (token != _runToken || !mounted || _exited || _finishing) return;
    }
    setState(() => _breachCountdownSeconds = null);
    _playRound(resumedRound);
  }

  /// Phase 4 Audit/Delta: two rapid stimulus states back-to-back
  /// (before, gap, after), then a "what changed?" call. UI-layer
  /// only — the core RunEngine is never started in this mode, and
  /// completion banks through the shared _finishRun debrief tail
  /// with a locally built RunResult.
  Future<void> _playAuditRound() async {
    if (!mounted || _exited || _finishing) return;
    final token = ++_runToken;
    _reconcileTimerPauseState();
    _clearPendingWaits();
    final stamped = _StampedAuditRound(
      roundId: ++_nextRoundId,
      round: generateAuditDeltaRound(_auditRng),
    );
    _inputLocked = true;
    setState(() {
      _activeAuditRound = stamped;
      _auditSelectedIndex = null;
      _auditOutcomeCorrect = false;
      _auditPhase = _AuditPhase.showingBefore;
      _tunnelState = TunnelState.memorize;
    });
    await _wait(_auditExposure);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _activeAuditRound?.roundId != stamped.roundId) {
      return;
    }
    setState(() => _auditPhase = _AuditPhase.showingAfter);
    await _wait(_auditExposure);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _activeAuditRound?.roundId != stamped.roundId) {
      return;
    }
    _questionShownAt = DateTime.now();
    _inputLocked = false;
    setState(() {
      _auditPhase = _AuditPhase.question;
      _tunnelState = TunnelState.question;
    });
    await _wait(_auditAnswerWindow);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _activeAuditRound?.roundId != stamped.roundId) {
      return;
    }
    if (_auditPhase == _AuditPhase.question && !_inputLocked) {
      await _onAuditAnswer(null, roundId: stamped.roundId); // timeout
    }
  }

  void _handleAuditPick(Attribute attribute, {required int roundId}) {
    if (_isTapLocked) return;
    final active = _activeAuditRound;
    if (active == null || active.roundId != roundId) return;
    if (_auditPhase == _AuditPhase.question) {
      _onAuditAnswer(attribute, roundId: roundId);
    }
  }

  Future<void> _onAuditAnswer(Attribute? picked, {required int roundId}) async {
    final active = _activeAuditRound;
    final isTimeout = picked == null;
    if ((isTimeout && (_inputLocked || _hasPauseOwner)) ||
        (!isTimeout && _isTapLocked) ||
        active == null ||
        active.roundId != roundId ||
        _auditPhase != _AuditPhase.question ||
        _exited ||
        _finishing) {
      return;
    }
    // Lock input synchronously and drop the pending answer-window wait so
    // duplicate taps or late timeouts can never double-grade this round.
    _inputLocked = true;
    final token = ++_runToken;
    _clearPendingWaits();
    final round = active.round;
    final correct = !isTimeout && picked == active.expectedAnswer;
    widget.controller.audioGateway.playSfx(
      correct ? AudioCue.correct : AudioCue.wrong,
    );
    _auditAnswered++;
    if (correct) {
      _auditCorrect++;
      _auditStreak++;
      if (_auditStreak > _auditBestStreak) {
        _auditBestStreak = _auditStreak;
      }
      // Same streak-tier chime/haptic ladder as engine runs.
      final streakTier = _auditStreak == 6
          ? 1
          : _auditStreak == 10
              ? 2
              : (_auditStreak >= 15 && _auditStreak % 5 == 0)
                  ? 3
                  : 0;
      if (streakTier > 0) {
        widget.controller.triggerHapticMedium();
        final gw = widget.controller.audioGateway;
        if (gw is live_audio.LiveAudioGateway) {
          gw.playStreakChime(streakTier);
        }
      } else {
        widget.controller.triggerHapticLight();
      }
    } else {
      _auditStreak = 0;
      widget.controller.triggerHapticHeavy();
    }
    final shownAt = _questionShownAt;
    _questionShownAt = null;
    if (isTimeout) {
      _timeoutCount++;
    } else if (shownAt != null) {
      _responseTimes.add(DateTime.now().difference(shownAt));
    }
    if (!correct) {
      final attr = round.changedAttribute;
      _missedByAttribute[attr.name] = (_missedByAttribute[attr.name] ?? 0) + 1;
      if (attr == Attribute.color) {
        final ink = round.before.color.label;
        _missedInk[ink] = (_missedInk[ink] ?? 0) + 1;
      }
    }
    (_auditOutcomes[round.changedAttribute.name] ??= []).add(correct);
    if (!mounted || _exited) return;
    setState(() {
      _auditSelectedIndex = picked?.index;
      _auditOutcomeCorrect = correct;
      _auditPhase = _AuditPhase.feedback;
      _tunnelState = correct ? TunnelState.correct : TunnelState.wrong;
    });
    _lockBarController.duration = _auditFeedback;
    _lockBarController.forward(from: 0);
    if (correct) {
      _pulseController.forward(from: 0);
    } else {
      _shakeController.forward(from: 0);
    }
    await _wait(_auditFeedback);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _activeAuditRound?.roundId != active.roundId) {
      return;
    }
    if (_auditRoundIndex + 1 >= _auditTotal) {
      await _finishRun();
      return;
    }
    _auditRoundIndex++;
    _playAuditRound();
  }

  /// Shared-debrief result for a finished Audit/Delta session:
  /// XP/distance mirror the core per-correct constants, and attribute
  /// outcomes feed the same bankRun persistence as engine runs.
  /// H-05: Fixed-round sprints never contribute tunnel depth (`maxDepth: 0`),
  /// preventing Audit Δ answered counts from polluting `bestDepth`.
  RunResult _auditResult() => RunResult(
        maxDepth: 0,
        correct: _auditCorrect,
        shown: _auditAnswered,
        bestStreak: _auditBestStreak,
        distance: _auditCorrect * 100,
        xpEarned: _auditCorrect * 10 * _runMultiplier,
        zeroBlink: _auditAnswered >= 15 && _auditCorrect == _auditAnswered,
        caseCleared: false,
        attributeOutcomes: {
          for (final entry in _auditOutcomes.entries)
            entry.key: List<bool>.from(entry.value),
        },
      );

  /// Phase 4c Stroop Gauntlet: a colour WORD printed in a
  /// conflicting INK; the player must override the word meaning
  /// and call the ink within the answer window (timeout = miss).
  /// UI-layer only — completion banks through the shared
  /// _finishRun tail with a locally built RunResult plus a Star
  /// Bean burst bonus (+5 per correct call).
  Future<void> _playStroopRound() async {
    if (!mounted || _exited || _finishing) return;
    final token = ++_runToken;
    _reconcileTimerPauseState();
    _clearPendingWaits();
    final roundId = ++_nextRoundId;
    _stroopRoundId = roundId;
    _stroopRound = generateStroopRound(_stroopRng);
    _stroopSelected = null;
    _stroopOutcomeCorrect = false;
    _questionShownAt = DateTime.now();
    _inputLocked = false;
    setState(() {
      _stroopPhase = _StroopPhase.question;
      _tunnelState = TunnelState.question;
    });
    await _wait(_stroopAnswerWindow);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _stroopRoundId != roundId) {
      return;
    }
    if (_stroopPhase == _StroopPhase.question && !_inputLocked) {
      await _onStroopAnswer(null, roundId: roundId); // timeout counts as a miss
    }
  }

  void _handleStroopPick(StimulusColor color) {
    if (_isTapLocked) return;
    if (_stroopPhase == _StroopPhase.question) {
      _onStroopAnswer(color, roundId: _stroopRoundId);
    }
  }

  Future<void> _onStroopAnswer(
    StimulusColor? picked, {
    required int roundId,
  }) async {
    final round = _stroopRound;
    final isTimeout = picked == null;
    if ((isTimeout && (_inputLocked || _hasPauseOwner)) ||
        (!isTimeout && _isTapLocked) ||
        round == null ||
        _stroopRoundId != roundId ||
        _stroopPhase != _StroopPhase.question ||
        _exited ||
        _finishing) {
      return;
    }
    // Lock input synchronously and drop the pending answer-window timer so
    // duplicate taps or late timeouts can never double-grade this round.
    _inputLocked = true;
    final token = ++_runToken;
    _clearPendingWaits();
    final correct = !isTimeout && round.isCorrectPick(picked);
    widget.controller.audioGateway.playSfx(
      correct ? AudioCue.correct : AudioCue.wrong,
    );
    _stroopAnswered++;
    if (correct) {
      _stroopCorrect++;
      _stroopStreak++;
      if (_stroopStreak > _stroopBestStreak) {
        _stroopBestStreak = _stroopStreak;
      }
      // Same streak-tier chime/haptic ladder as engine runs.
      final streakTier = _stroopStreak == 6
          ? 1
          : _stroopStreak == 10
              ? 2
              : (_stroopStreak >= 15 && _stroopStreak % 5 == 0)
                  ? 3
                  : 0;
      if (streakTier > 0) {
        widget.controller.triggerHapticMedium();
        final gw = widget.controller.audioGateway;
        if (gw is live_audio.LiveAudioGateway) {
          gw.playStreakChime(streakTier);
        }
      } else {
        widget.controller.triggerHapticLight();
      }
    } else {
      _stroopStreak = 0;
      widget.controller.triggerHapticHeavy();
    }
    final shownAt = _questionShownAt;
    _questionShownAt = null;
    if (isTimeout) {
      _timeoutCount++;
    } else if (shownAt != null) {
      _responseTimes.add(DateTime.now().difference(shownAt));
    }
    if (!correct) {
      _missedByAttribute[Attribute.color.name] =
          (_missedByAttribute[Attribute.color.name] ?? 0) + 1;
      final ink = round.ink.label;
      _missedInk[ink] = (_missedInk[ink] ?? 0) + 1;
    }
    (_stroopOutcomes[Attribute.color.name] ??= []).add(correct);
    if (!mounted) return;
    setState(() {
      _stroopSelected = picked;
      _stroopOutcomeCorrect = correct;
      _stroopPhase = _StroopPhase.feedback;
      _tunnelState = correct ? TunnelState.correct : TunnelState.wrong;
    });
    if (correct) {
      _pulseController.forward(from: 0);
    } else {
      _shakeController.forward(from: 0);
    }
    await _wait(const Duration(milliseconds: 650));
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _stroopRoundId != roundId) {
      return;
    }
    if (_stroopRoundIndex + 1 >= _stroopTotal) {
      await _finishRun();
      return;
    }
    _stroopRoundIndex++;
    _playStroopRound();
  }

  /// Shared-debrief result for a finished Stroop Gauntlet session:
  /// colour outcomes feed the same bankRun persistence as engine
  /// runs; the Star Bean burst rides finishRun's bonusCoins.
  /// H-05: Fixed-round sprints never contribute tunnel depth (`maxDepth: 0`),
  /// preventing Stroop answered counts from polluting `bestDepth`.
  RunResult _stroopResult() => RunResult(
        maxDepth: 0,
        correct: _stroopCorrect,
        shown: _stroopAnswered,
        bestStreak: _stroopBestStreak,
        distance: _stroopCorrect * 100,
        xpEarned: _stroopCorrect * 10 * _runMultiplier,
        zeroBlink:
            _stroopAnswered >= 15 && _stroopCorrect == _stroopAnswered,
        caseCleared: false,
        attributeOutcomes: {
          for (final entry in _stroopOutcomes.entries)
            entry.key: List<bool>.from(entry.value),
        },
      );

  void _resetStroopSession() {
    _stroopRoundIndex = 0;
    _stroopRoundId = 0;
    _stroopCorrect = 0;
    _stroopAnswered = 0;
    _stroopStreak = 0;
    _stroopBestStreak = 0;
    _stroopOutcomes.clear();
    _stroopRound = null;
    _stroopSelected = null;
    _stroopOutcomeCorrect = false;
    _stroopPhase = _StroopPhase.question;
    _inputLocked = true;
  }

  /// Phase 4c Dead Drop: a short pad sequence (2–4 steps) flashes,
  /// then the player repeats it from memory on the pad grid.
  /// Completing a sequence attempts a free dossier-log unlock for
  /// the current operative (see unlockNextLogFromDeadDrop).
  /// UI-layer only — completion banks through _finishRun.
  Future<void> _playDeadDropRound() async {
    if (!mounted || _exited || _finishing) return;
    final token = ++_runToken;
    _reconcileTimerPauseState();
    _clearPendingWaits();
    final roundId = ++_nextRoundId;
    _deadDropRoundId = roundId;
    _inputLocked = true;
    _deadDropSequence = generateDeadDropSequence(
      _deadDropRng,
      deadDropLengthForRound(_deadDropRoundIndex),
    );
    _deadDropProgress = 0;
    _deadDropFlashIndex = null;
    _deadDropOutcomeCorrect = false;
    setState(() {
      _deadDropPhase = _DeadDropPhase.showing;
      _tunnelState = TunnelState.memorize;
    });
    await _wait(const Duration(milliseconds: 350));
    for (var i = 0; i < _deadDropSequence.length; i++) {
      if (token != _runToken ||
          !mounted ||
          _exited ||
          _finishing ||
          _deadDropRoundId != roundId) {
        return;
      }
      setState(() => _deadDropFlashIndex = _deadDropSequence[i]);
      await _wait(_deadDropFlashStep);
      if (token != _runToken ||
          !mounted ||
          _exited ||
          _finishing ||
          _deadDropRoundId != roundId) {
        return;
      }
      setState(() => _deadDropFlashIndex = null);
      await _wait(_deadDropFlashGap);
    }
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _deadDropRoundId != roundId) {
      return;
    }
    _questionShownAt = DateTime.now();
    _inputLocked = false;
    setState(() {
      _deadDropPhase = _DeadDropPhase.recall;
      _tunnelState = TunnelState.question;
    });
    await _wait(_deadDropRecallWindow);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _deadDropRoundId != roundId) {
      return;
    }
    if (_deadDropPhase == _DeadDropPhase.recall && !_inputLocked) {
      // Recall window expired: the sequence counts as missed.
      await _finishDeadDropRound(false, timedOut: true, roundId: roundId);
    }
  }

  void _handleDeadDropPad(int index) {
    if (_isTapLocked) return;
    if (_deadDropPhase != _DeadDropPhase.recall ||
        _deadDropProgress >= _deadDropSequence.length) {
      return;
    }
    final roundId = _deadDropRoundId;
    final expected = _deadDropSequence[_deadDropProgress];
    if (index == expected) {
      widget.controller.audioGateway.playSfx(AudioCue.correct);
      widget.controller.triggerHapticLight();
      _deadDropProgress++;
      if (_deadDropProgress >= _deadDropSequence.length) {
        _finishDeadDropRound(true, roundId: roundId);
      } else {
        setState(() {});
      }
    } else {
      widget.controller.audioGateway.playSfx(AudioCue.wrong);
      _finishDeadDropRound(false, roundId: roundId);
    }
  }

  Future<void> _finishDeadDropRound(
    bool correct, {
    bool timedOut = false,
    required int roundId,
  }) async {
    if ((timedOut && (_inputLocked || _hasPauseOwner)) ||
        (!timedOut && _isTapLocked) ||
        _deadDropRoundId != roundId ||
        _deadDropPhase != _DeadDropPhase.recall ||
        _exited ||
        _finishing) {
      return;
    }
    // Lock input synchronously and cancel the pending recall-window wait
    // so late taps or timeout callbacks can never double-grade this round.
    _inputLocked = true;
    final token = ++_runToken;
    _clearPendingWaits();
    final shownAt = _questionShownAt;
    _questionShownAt = null;
    _deadDropAttempted++;
    if (correct) {
      _deadDropCompleted++;
      _deadDropStreak++;
      if (_deadDropStreak > _deadDropBestStreak) {
        _deadDropBestStreak = _deadDropStreak;
      }
      // Same streak-tier chime/haptic ladder as engine runs.
      final streakTier = _deadDropStreak == 6
          ? 1
          : _deadDropStreak == 10
              ? 2
              : (_deadDropStreak >= 15 && _deadDropStreak % 5 == 0)
                  ? 3
                  : 0;
      if (streakTier > 0) {
        widget.controller.triggerHapticMedium();
        final gw = widget.controller.audioGateway;
        if (gw is live_audio.LiveAudioGateway) {
          gw.playStreakChime(streakTier);
        }
      }
      // Free dossier progression: declassify the next eligible log.
      final unlocked =
          widget.controller.unlockNextLogFromDeadDrop(_deadDropProfile);
      if (unlocked != null) {
        _deadDropUnlockedLogs++;
        _deadDropUnlockedLogTitle = unlocked.title;
      }
    } else {
      _deadDropStreak = 0;
      widget.controller.triggerHapticHeavy();
      _missedByAttribute[Attribute.direction.name] =
          (_missedByAttribute[Attribute.direction.name] ?? 0) + 1;
      if (timedOut) {
        _timeoutCount++;
        widget.controller.audioGateway.playSfx(AudioCue.wrong);
      }
    }
    if (!timedOut && shownAt != null) {
      _responseTimes.add(DateTime.now().difference(shownAt));
    }
    (_deadDropOutcomes[Attribute.direction.name] ??= []).add(correct);
    if (!mounted) return;
    setState(() {
      _deadDropOutcomeCorrect = correct;
      _deadDropPhase = _DeadDropPhase.feedback;
      _deadDropFlashIndex = null;
      _tunnelState = correct ? TunnelState.correct : TunnelState.wrong;
    });
    if (correct) {
      _pulseController.forward(from: 0);
    } else {
      _shakeController.forward(from: 0);
    }
    await _wait(_deadDropFeedback);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _deadDropRoundId != roundId) {
      return;
    }
    if (_deadDropRoundIndex + 1 >= _deadDropTotal) {
      await _finishRun();
      return;
    }
    _deadDropRoundIndex++;
    _playDeadDropRound();
  }

  /// Shared-debrief result for a finished Dead Drop session:
  /// completed sequences are the session depth (maxDepth feeds
  /// best-depth persistence, which gates dossier log milestones);
  /// direction outcomes feed bankRun like engine runs.
  RunResult _deadDropResult() => RunResult(
        maxDepth: _deadDropCompleted,
        correct: _deadDropCompleted,
        shown: _deadDropAttempted,
        bestStreak: _deadDropBestStreak,
        distance: _deadDropCompleted * 100,
        xpEarned: _deadDropCompleted * 10 * _runMultiplier,
        zeroBlink: _deadDropAttempted >= 15 &&
            _deadDropCompleted == _deadDropAttempted,
        caseCleared: false,
        attributeOutcomes: {
          for (final entry in _deadDropOutcomes.entries)
            entry.key: List<bool>.from(entry.value),
        },
      );

  void _resetDeadDropSession() {
    _deadDropRoundIndex = 0;
    _deadDropRoundId = 0;
    _deadDropCompleted = 0;
    _deadDropAttempted = 0;
    _deadDropProgress = 0;
    _deadDropFlashIndex = null;
    _deadDropStreak = 0;
    _deadDropBestStreak = 0;
    _deadDropOutcomes.clear();
    _deadDropSequence = const [];
    _deadDropOutcomeCorrect = false;
    _deadDropUnlockedLogs = 0;
    _deadDropUnlockedLogTitle = null;
    _deadDropPhase = _DeadDropPhase.showing;
    _inputLocked = true;
  }

  void _resetAuditSession() {
    _auditRoundIndex = 0;
    _auditCorrect = 0;
    _auditAnswered = 0;
    _auditStreak = 0;
    _auditBestStreak = 0;
    _auditOutcomes.clear();
    _activeAuditRound = null;
    _auditSelectedIndex = null;
    _auditOutcomeCorrect = false;
    _auditPhase = _AuditPhase.showingBefore;
    _inputLocked = true;
  }

  Future<void> _onAnswer(int choiceIndex, {required int roundId}) async {
    final active = _activeRound;
    final isTimeout = choiceIndex < 0;
    if ((isTimeout && (_inputLocked || _hasPauseOwner)) ||
        (!isTimeout && _isTapLocked) ||
        active == null ||
        active.roundId != roundId ||
        _engine.state != RunState.question ||
        _exited ||
        _finishing) {
      return;
    }
    // Lock input synchronously and drop the pending answer-window timer so
    // duplicate taps, timeouts, or ghost callbacks can never double-grade.
    _inputLocked = true;
    final token = ++_runToken;
    _clearPendingWaits();
    final answerRound = active.round;
    final shownAt = _questionShownAt;
    _questionShownAt = null;
    final outcome =
        isTimeout ? _engine.handleTimeout() : _engine.submitAnswer(choiceIndex);
    widget.controller.audioGateway.playSfx(
      outcome == AnswerOutcome.correct ? AudioCue.correct : AudioCue.wrong,
    );
    // Streak tiers (visual/audio only): 6 -> tier 1, 10 -> tier 2,
    // 15+ every 5 -> tier 3.
    final streak = _engine.streak;
    final streakTier = outcome != AnswerOutcome.correct
        ? 0
        : streak == 6
            ? 1
            : streak == 10
                ? 2
                : (streak >= 15 && streak % 5 == 0)
                    ? 3
                    : 0;
    if (outcome == AnswerOutcome.correct) {
      if (streakTier > 0) {
        widget.controller.triggerHapticMedium();
        final gw = widget.controller.audioGateway;
        if (gw is live_audio.LiveAudioGateway) {
          gw.playStreakChime(streakTier);
        }
      } else {
        widget.controller.triggerHapticLight();
      }
    } else {
      widget.controller.triggerHapticHeavy();
    }
    if (!mounted || _exited) return;
    setState(() {
      _selectedChoice = choiceIndex;
      _tunnelState = outcome == AnswerOutcome.correct
          ? TunnelState.correct
          : TunnelState.wrong;
    });
    _lockBarController.duration = _roundFeedback;
    _lockBarController.forward(from: 0);
    if (outcome == AnswerOutcome.correct) {
      _pulseController.forward(from: 0);
    } else {
      _shakeController.forward(from: 0);
    }
    if (isTimeout) {
      _timeoutCount++;
    } else if (shownAt != null) {
      _responseTimes.add(DateTime.now().difference(shownAt));
    }
    if (outcome != AnswerOutcome.correct) {
      final attr = answerRound.questionAttribute;
      _missedByAttribute[attr.name] = (_missedByAttribute[attr.name] ?? 0) + 1;
      if (attr == Attribute.color) {
        final ink = active.targetStimulus.color.label;
        _missedInk[ink] = (_missedInk[ink] ?? 0) + 1;
      }
    }
    // 650 ms locked feedback window, then advance / breach / over.
    await _wait(_roundFeedback);
    if (token != _runToken ||
        !mounted ||
        _exited ||
        _finishing ||
        _activeRound?.roundId != active.roundId) {
      return;
    }
    final next = _engine.advanceAfterFeedback();
    if (!mounted || _exited) return;
    if (next != null) {
      _playRound(next);
      return;
    }
    if (_engine.state == RunState.breach) {
      widget.controller.audioGateway.playSfx(AudioCue.breach);
      widget.controller.triggerHapticHeavy();
      AnalyticsService.logBreach(_engine.depth);
      final continued =
          await showBreachRepair(context, controller: widget.controller);
      if (token != _runToken || !mounted || _exited) return;
      if (continued && _engine.breachContinue()) {
        await _runBreachCountdown(_engine.currentRound!);
      } else {
        if (_engine.state == RunState.breach) _engine.breachDecline();
        await _finishRun();
      }
      return;
    }
    await _finishRun();
  }

  Future<void> _finishRun() async {
    if (_finishing) return;
    _finishing = true;
    _inputLocked = true;
    _explicitlyPaused = false;
    _resumeTapGuardTimer?.cancel();
    _resumeTapGuardTimer = null;
    _resumeTapGuarded = false;
    _pauseOwnerStartedAt = null;
    _breachCountdownSeconds = null;
    final result = _isAuditMode
        ? _auditResult()
        : _isStroopMode
            ? _stroopResult()
            : _isDeadDropMode
                ? _deadDropResult()
                : _engine.result();
    // C-02 defense-in-depth: never bank, reward, or debrief a run with
    // zero valid attempts (and preserve any unused dailyDoubleNextRun).
    if (result.shown <= 0) {
      if (_consumedDailyDouble) {
        _consumedDailyDouble = false;
        widget.controller.restoreUnusedDailyDouble();
      }
      _exited = true;
      _runToken++;
      _cancelRunTimers();
      widget.controller.audioGateway.stopGameplayBgm();
      if (mounted) {
        Navigator.of(context).pop(false);
      }
      return;
    }
    _consumedDailyDouble = false;
    if (result.caseCleared) {
      widget.controller.audioGateway.playSfx(AudioCue.caseCleared);
      widget.controller.triggerHapticMedium();
    }
    AnalyticsService.logRunFinish(
      result.maxDepth,
      result.shown,
      result.shown > 0 ? result.correct / result.shown : 0.0,
    );
    final gift = await widget.controller.finishRun(
      result,
      bonusCoins: _isStroopMode ? _stroopBonusBeans : 0,
      // H-05: Audit Δ and Stroop Gauntlet are fixed-round sprint drills,
      // not endless tunnel runs — never pollute bestDepth with their
      // answered counts.
      countsTowardBestDepth: !_isAuditMode && !_isStroopMode,
    );
    if (!mounted || _exited) return;
    // H-06: Never present Debrief underneath an active/dismissing ad
    // (e.g. if the player declined breach while the OS was still paused).
    await _waitForAdAndForeground();
    if (!mounted || _exited) return;
    final String? primaryMetricLabel;
    final String? primaryMetricValue;
    if (_isAuditMode) {
      primaryMetricLabel = 'ROUNDS';
      primaryMetricValue = '$_auditCorrect / $_auditTotal';
    } else if (_isStroopMode) {
      primaryMetricLabel = 'ROUNDS';
      primaryMetricValue = '$_stroopCorrect / $_stroopTotal';
    } else if (_isDeadDropMode) {
      primaryMetricLabel = 'SEQUENCES';
      primaryMetricValue = '$_deadDropCompleted / $_deadDropTotal';
    } else {
      primaryMetricLabel = null;
      primaryMetricValue = null;
    }
    var usedDoubleXpFlow = false;
    final action = await showDebrief(
      context,
      controller: widget.controller,
      result: result,
      runMultiplier: _runMultiplier,
      isCaseRun: _isCaseModeRun,
      callout: _runCallout(),
      modeLabel: _effectiveMode.label,
      modeFraming: _effectiveMode.debriefFraming,
      onRewardedAdShown: () => usedDoubleXpFlow = true,
      onDoubleXpFlow: () => usedDoubleXpFlow = true,
      primaryMetricLabel: primaryMetricLabel,
      primaryMetricValue: primaryMetricValue,
    );
    if (!mounted || _exited) return;
    // Post-dismiss interstitial gate hook (docs/01 §7, C-04). Never
    // chain a post-run interstitial after any Double-XP flow (rewarded
    // ad or Director's Access free tap).
    await _postRunAdGate(
      result.shown,
      usedDoubleXpFlow: usedDoubleXpFlow,
    );
    if (!mounted || _exited) return;
    // C-03 / H-06: Ensure any Double-XP rewarded ad or post-run
    // interstitial has dismissed AND the Flutter Activity is back in
    // the foreground before opening GiftSheet or starting a replay.
    await _waitForAdAndForeground();
    if (!mounted || _exited) return;
    var openRigRequested = false;
    if (gift != null) {
      widget.controller.audioGateway.playSfx(AudioCue.gift);
      widget.controller.triggerHapticMedium();
      await showGiftSheet(
        context,
        gift,
        onEquip: widget.controller.equipOutfit,
        onOpenRig: () => openRigRequested = true,
        modeLabel: _effectiveMode.label,
        modeFraming: _effectiveMode.debriefFraming,
      );
      if (!mounted || _exited) return;
    }
    if (openRigRequested) {
      Navigator.of(context).pop(true);
    } else if (action == DebriefAction.runAgain) {
      await _waitForAdAndForeground();
      if (!mounted || _exited) return;
      _finishing = false;
      _reconcileTimerPauseState();
      _resetRunTracking();
      // Recompute config for the replay: consume a just-armed daily
      // double (set when the finished run cleared the case), drop the
      // Daily Case wrapper once claimed today (C-01), and pick up
      // current shields/multiplier instead of reusing stale finals.
      final config =
          widget.controller.runConfig(isCaseRun: _requestedCaseRun);
      _activeCaseRun = config.isCaseRun;
      _runMultiplier = config.multiplier;
      _consumedDailyDouble = config.consumedDailyDouble;
      if (_isAuditMode) {
        _resetAuditSession();
        _playAuditRound();
      } else if (_isStroopMode) {
        _resetStroopSession();
        _playStroopRound();
      } else if (_isDeadDropMode) {
        _resetDeadDropSession();
        _playDeadDropRound();
      } else {
        _engine = RunEngine(
          rng: widget.runRandomSeed == null
              ? null
              : math.Random(widget.runRandomSeed),
          startingShields: config.shields,
          xpMultiplier: config.multiplier,
          rankSpeedOffset: config.speedOffset,
          isCaseRun: config.isCaseRun,
          caseCheck: config.caseCheck,
        );
        _playRound(_engine.start());
      }
    } else {
      Navigator.of(context).pop(false);
    }
  }

  Future<void> _postRunAdGate(
    int answeredThisRun, {
    bool usedDoubleXpFlow = false,
  }) async {
    // C-04 calm monetization invariant: Double-XP flows (rewarded ad or
    // Director free tap) must never chain into a post-run interstitial.
    if (usedDoubleXpFlow) return;
    final now = DateTime.now();
    final state = widget.controller.state;
    final gate = InterstitialGate(
      isAdFree: state.isAdFree,
      isSeasonPassActive: state.isSeasonPassActive(now),
      hasSeenTraining: state.hasSeenTraining,
      runsCompleted: state.runsCompleted,
      lastInterstitialAt: state.lastInterstitialAt == null
          ? null
          : DateTime.tryParse(state.lastInterstitialAt!),
      answeredThisRun: answeredThisRun,
      interstitialReady: widget.controller.adGateway.interstitialPreloaded,
      now: now,
    );
    if (!shouldShowInterstitial(gate)) return;
    final shown = await widget.controller.withBgmDuckedForAd(
        widget.controller.adGateway.showInterstitial);
    if (shown) {
      await widget.controller.recordInterstitialShown(now);
    }
  }

  /// True while a confirmation/result modal owns the screen: taps are
  /// ignored and the round clock is frozen.
  bool _exitConfirming = false;

  Future<void> _onExit() async {
    if (_finishing || _exitConfirming || _exited || _routeCovered) return;
    // UI-layer sessions (Audit/Delta, Stroop, Dead Drop) run with
    // the core engine idle: exit pops straight back to the Hub
    // without banking a debrief.
    if (_isUiLayerMode) {
      _exitToHub(bankRun: false);
      return;
    }
    // Docs/01 §3: confirm before abandoning a progressed run that has
    // already lost shields.
    final needsConfirm = _engine.depth > 1 && _engine.shieldsLost > 0;
    if (needsConfirm) {
      _exitConfirming = true;
      // Freeze the round the moment the modal opens: the memorize /
      // answer-window / feedback timers stop, so no heart can be lost
      // behind the dialog. The rebuild keeps the run frame in sync
      // while the modal is on screen.
      _reconcileTimerPauseState();
      setState(() {});
      final confirmed = await showExitConfirmDialog(
        context,
        depth: _engine.depth,
        shieldsLost: _engine.shieldsLost,
      );
      if (!mounted) return;
      _exitConfirming = false;
      if (!confirmed) {
        // STAY: continue exactly where the round was paused (the time
        // spent in the dialog never counts against the player), once no
        // other pause owner (lifecycle / route coverage / explicit pause)
        // remains active.
        _reconcileTimerPauseState();
        setState(() {});
        return;
      }
      // ABANDON: one deterministic pop back to the Hub — no debrief or
      // gift sheet stacked on top of it.
      _exitToHub(bankRun: true);
      return;
    }
    // C-02: Zero-attempt exit returns straight to the Hub without
    // banking (+0 beans, no punchcard stamp, no runsCompleted or
    // streak-day credit) and without showing an empty debrief.
    if (_engine.shownThisRun <= 0) {
      _exitToHub(bankRun: false);
      return;
    }
    // Un-progressed exit (at least one attempt, no shields lost yet):
    // keep the banked-debrief flow, dropping the dying round's timers first.
    _runToken++;
    _cancelRunTimers();
    if (_engine.state != RunState.idle && _engine.state != RunState.over) {
      _engine.exitRun();
      _finishRun();
    } else if (mounted) {
      Navigator.of(context).pop(false);
    }
  }

  int get _currentSessionShown {
    if (_isAuditMode) return _auditAnswered;
    if (_isStroopMode) return _stroopAnswered;
    if (_isDeadDropMode) return _deadDropAttempted;
    return _engine.shownThisRun;
  }

  /// Deterministic exit used by ABANDON RUN and the Android system
  /// Back gesture: cancel every pending run timer, invalidate late
  /// callbacks from the dying round, clear all input/modal blockers,
  /// optionally bank the run silently, then pop exactly once.
  void _exitToHub({required bool bankRun}) {
    if (_exited) return;
    _exited = true;
    _inputLocked = true;
    _explicitlyPaused = false;
    _pauseOwnerStartedAt = null;
    _breachCountdownSeconds = null;
    _runToken++; // late callbacks from the dying round die here
    _cancelRunTimers();
    _exitConfirming = false;
    _finishing = true; // nothing else may start a round now
    _bannerTimer?.cancel();
    _bannerText = null;
    // PR-F hygiene: exiting with zero answered attempts refunds an unused
    // one-shot dailyDoubleNextRun so accidental immediate EXIT never burns
    // the player's Daily Case 2x boost. Once >= 1 answer is recorded, it
    // stays consumed (cannot be farmed by abandoning progressed runs).
    if (_consumedDailyDouble && _currentSessionShown <= 0) {
      _consumedDailyDouble = false;
      widget.controller.restoreUnusedDailyDouble();
    } else {
      _consumedDailyDouble = false;
    }
    if (bankRun) {
      // Stats still bank (the dialog says so) — just without a debrief
      // modal between the player and the Hub.
      _bankAbandonedRun();
    }
    widget.controller.audioGateway.stopGameplayBgm();
    if (!mounted) return;
    Navigator.of(context).pop(false);
  }

  /// Bank an abandoned run with no UI at all. Failures are logged, never
  /// surfaced: the single deterministic pop must not depend on a save.
  void _bankAbandonedRun() {
    final RunResult result;
    try {
      _engine.exitRun();
      result = _engine.result();
    } catch (e) {
      debugPrint('[Exit] run banking skipped: $e');
      return;
    }
    if (result.shown <= 0) return;
    unawaited(() async {
      try {
        await widget.controller.finishRun(result);
      } catch (e) {
        debugPrint('[Exit] run banking failed: $e');
      }
    }());
  }

  void _resetRunTracking() {
    _responseTimes.clear();
    _missedByAttribute.clear();
    _missedInk.clear();
    _timeoutCount = 0;
    _questionShownAt = null;
    _maxDepthSeenThisRun = 1;
    _breachCountdownSeconds = null;
    _inputLocked = true;
    _explicitlyPaused = false;
    _resumeTapGuardTimer?.cancel();
    _resumeTapGuardTimer = null;
    _resumeTapGuarded = false;
    _pauseOwnerStartedAt = null;
    _activeRound = null;
    _bannerTimer?.cancel();
    _bannerText = null;
    _decoyCue = null;
    _prevTarget = null;
    _prevCorrectValue = null;
    _prevQuestionAttribute = null;
  }

  /// ONE actionable debrief callout (docs-style) most-missed
  /// attribute/ink first, else fastest split, else timeout note.
  String? _runCallout() {
    if (_isDeadDropMode && _deadDropUnlockedLogTitle != null) {
      return 'DOSSIER LOG DECLASSIFIED: $_deadDropUnlockedLogTitle '
          '— read it in the Dossier.';
    }
    if (_missedInk.isNotEmpty) {
      final worstInk = _missedInk.entries
          .reduce((a, b) => a.value >= b.value ? a : b);
      if (worstInk.value >= 2) {
        return 'Most missed: ${worstInk.key} ink — slow down on colour reads next run.';
      }
    }
    if (_missedByAttribute.isNotEmpty) {
      final worst = _missedByAttribute.entries
          .reduce((a, b) => a.value >= b.value ? a : b);
      if (worst.value >= 2) {
        return 'Most missed: ${worst.key.toUpperCase()} reads (${worst.value}) — drill that attribute next run.';
      }
    }
    if (_responseTimes.isNotEmpty) {
      var fastest = _responseTimes.first;
      for (final t in _responseTimes) {
        if (t < fastest) fastest = t;
      }
      return 'Fastest split: ${(fastest.inMilliseconds / 1000).toStringAsFixed(2)}s — chase a new PB depth.';
    }
    if (_timeoutCount > 0) {
      return '$_timeoutCount timed out — answer sooner: trust the first read.';
    }
    return null;
  }

  /// Depth target of the active Daily Case (depth-based kinds only).
  int? get _caseDepthTarget {
    if (!_isCaseModeRun) return null;
    return switch (widget.controller.todaysCase.kind) {
      DailyChallengeKind.reachDepth12 => 12,
      DailyChallengeKind.reachDepth15 => 15,
      DailyChallengeKind.cleanDepth10 => 10,
      _ => null,
    };
  }

  /// Grid taps: accepted only for the currently stamped round while in
  /// the unlocked question phase (no cross-round buffered auto-grading).
  void _handlePick(int index, {required int roundId}) {
    if (_isTapLocked) return;
    final active = _activeRound;
    if (active == null || active.roundId != roundId) return;
    if (_engine.state != RunState.question) return;
    if (index < 0 || index >= active.choices.length) return;
    _onAnswer(index, roundId: roundId);
  }

  /// Streak heat level (visual only): 0 none, 1 >=6, 2 >=10, 3 >=15.
  int get _streakHeat {
    final streak = _engine.streak;
    if (streak >= 15) return 3;
    if (streak >= 10) return 2;
    if (streak >= 6) return 1;
    return 0;
  }

  Color _heatColor(int heat) => switch (heat) {
        1 => AppColors.gold,
        2 => AppColors.solaris,
        3 => AppColors.crimson,
        _ => AppColors.hairline,
      };

  /// Phase 3 flagged channels, resolved deterministically from the
  /// stimulus (+ round depth for the polarity gate) so the memorize
  /// and feedback phases render the identical card. With the
  /// production flags off this resolves to none/filled — the legacy
  /// card — and no audio/BGM/SFX path is touched either way.
  Widget _stimulusCard(Stimulus stimulus, {required int depth}) {
    final channels =
        widget.stimulusChannels ?? StimulusChannelConfig.production();
    return StimulusCard(
      stimulus: stimulus,
      borderState: channels.borderStateFor(stimulus),
      polarity: channels.polarityFor(stimulus, depth: depth),
    );
  }

  /// HUD centre line: depth + district for engine runs, MODE · ROUND
  /// for the UI-layer sessions.
  String _hudPrimaryLine(int depth) {
    if (_isAuditMode) {
      return 'AUDIT Δ · ROUND ${_auditRoundIndex + 1}/$_auditTotal';
    }
    if (_isStroopMode) {
      return 'STROOP · ROUND ${_stroopRoundIndex + 1}/$_stroopTotal';
    }
    if (_isDeadDropMode) {
      return 'DEAD DROP · ROUND ${_deadDropRoundIndex + 1}/$_deadDropTotal';
    }
    return 'DEPTH $depth · ${districtForDepth(depth)}';
  }

  String _hudPrimarySemantics(int depth) {
    if (_isAuditMode) {
      return 'Audit delta round ${_auditRoundIndex + 1} of $_auditTotal';
    }
    if (_isStroopMode) {
      return 'Stroop round ${_stroopRoundIndex + 1} of $_stroopTotal';
    }
    if (_isDeadDropMode) {
      return 'Dead drop round ${_deadDropRoundIndex + 1} of $_deadDropTotal';
    }
    return 'Depth $depth, ${districtForDepth(depth)}';
  }

  /// HUD score line: hearts for engine runs, ✓ correct/total for Audit Δ
  /// & Stroop, and explicit `DROPS ✓ completed/total` for Dead Drop so
  /// session drops are never confused with per-sequence `STEP x/y` (M-04).
  String get _hudScoreLine {
    if (_isAuditMode) return '✓ $_auditCorrect/$_auditTotal';
    if (_isStroopMode) return '✓ $_stroopCorrect/$_stroopTotal';
    if (_isDeadDropMode) return 'DROPS ✓ $_deadDropCompleted/$_deadDropTotal';
    final lost =
        math.max(0, _engine.startingShields - _engine.shields);
    return List.generate(_engine.shields, (_) => '♥').join(' ') +
        List.generate(lost, (_) => '♡').join(' ');
  }

  String get _hudScoreSemantics {
    if (_isAuditMode) {
      return '$_auditCorrect correct of $_auditTotal rounds';
    }
    if (_isStroopMode) {
      return '$_stroopCorrect correct of $_stroopTotal rounds';
    }
    if (_isDeadDropMode) {
      return '$_deadDropCompleted drops cleared of $_deadDropTotal rounds';
    }
    return 'Shields remaining: ${_engine.shields}';
  }

  int get _xpThisRun {
    if (_isAuditMode) return _auditCorrect * 10 * _runMultiplier;
    if (_isStroopMode) return _stroopCorrect * 10 * _runMultiplier;
    if (_isDeadDropMode) return _deadDropCompleted * 10 * _runMultiplier;
    return _engine.xpEarned;
  }

  @override
  Widget build(BuildContext context) {
    final theme = opticById(widget.controller.effectiveThemeId);
    final activeRound = _activeRound;
    final round = activeRound?.round ?? _engine.currentRound;
    final activeAudit = _activeAuditRound;
    final auditStimulus = _auditStimulus;
    final breachCountdown = _breachCountdownSeconds;
    final depth = round?.depth ?? _engine.depth;
    final speedFactor = (depth / 30).clamp(0.2, 1.0);
    final heat = _streakHeat;
    final heatColor = _heatColor(heat);
    // PB / Case chase marker: within 3 depth below the target (engine runs
    // only — UI-layer sprint drills never chase tunnel depth).
    final bestDepth = widget.controller.state.bestDepth;
    final caseTarget = _caseDepthTarget;
    final nearBest = !_isUiLayerMode &&
        bestDepth > 0 &&
        depth >= bestDepth - 3 &&
        depth < bestDepth;
    final nearCase = !_isUiLayerMode &&
        caseTarget != null &&
        depth >= caseTarget - 3 &&
        depth < caseTarget;
    final chaseMarker = [
      if (nearCase) 'CASE PUSH ★',
      if (nearBest) 'PB CHASE ★',
    ].join(' · ');

    final showPausedOverlay = _explicitlyPaused &&
        !_exited &&
        !_finishing &&
        !_exitConfirming &&
        !_routeCovered &&
        !widget.controller.isAdPresenting &&
        (_isUiLayerMode || _engine.state != RunState.breach);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        // Android system Back takes the exact same (single, guarded)
        // path as ← EXIT.
        if (didPop) return;
        _onExit();
      },
      child: Scaffold(
        backgroundColor: AppColors.canvas,
        body: Stack(
          children: [
            TickerMode(
              enabled: !_routeCovered &&
                  !_lifecyclePaused &&
                  !_explicitlyPaused &&
                  TickerMode.of(context),
              child: TunnelBackground(
                state: _tunnelState,
                speedFactor: speedFactor,
                theme: theme,
              ),
            ),
            // Rings stay a stimulus-area radar: this mask fades the
            // tunnel out before the answer deck so the concentric rings
            // never run behind / through HEXAGON · SQUARE · CIRCLE · BAR.
            const Positioned.fill(child: IgnorePointer(child: _RadarMask())),
            SafeArea(
              bottom: false,
              child: Padding(
                // Top breathing room so the status bar never crowds
                // the HUD/briefing card.
                padding: const EdgeInsets.only(top: AppSpacing.s8),
                child: AnimatedBuilder(
                  animation: _shakeController,
                  builder: (context, child) {
                    final t = _shakeController.value;
                    final dx = _shakeController.isAnimating
                        ? 8 * math.sin(t * math.pi * 6) * (1 - t)
                        : 0.0;
                    return Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    );
                  },
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Vertical rhythm: the stimulus and the answer deck
                      // share the leftover height so the play area reads
                      // as one anchored block instead of floating above
                      // a large empty bottom band. The deck height also
                      // drives the answer-card aspect ratio (see
                      // filledGridAspectRatio).
                      final viewportHeight = constraints.maxHeight;
                      final playGap =
                          (viewportHeight * 0.04).clamp(8.0, 32.0).toDouble();
                      final deckHeight =
                          (viewportHeight * 0.40).clamp(180.0, 400.0).toDouble();
                      final bottomGap =
                          (viewportHeight * 0.06).clamp(12.0, 48.0).toDouble();
                      return SingleChildScrollView(
                        // Scroll fallback for short/narrow screens:
                        // content can exceed the viewport instead of
                        // overflowing.
                        child: ConstrainedBox(
                          constraints:
                              BoxConstraints(minHeight: viewportHeight),
                          child: Column(
                            children: [
                              // HUD: EXIT · depth/mode · score · XP
                              // Streak heat: border glow escalates at
                              // streak 6/10/15+.
                              Container(
                                margin: const EdgeInsets.fromLTRB(
                                    AppSpacing.s8, AppSpacing.s8, AppSpacing.s8, 0),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.s8,
                                    vertical: AppSpacing.s4),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: heat == 0
                                        ? AppColors.hairline
                                        : heatColor,
                                    width: heat == 0 ? 1 : 1.5,
                                  ),
                                  boxShadow: heat == 0
                                      ? null
                                      : [
                                          BoxShadow(
                                            color: heatColor.withValues(
                                                alpha: 0.45),
                                            blurRadius: 8.0 + heat * 4,
                                          ),
                                        ],
                                ),
                                child: Row(
                                  children: [
                                    TextButton(
                                      onPressed: _onExit,
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(0, 28),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: AppSpacing.s4,
                                            vertical: AppSpacing.s4),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                        foregroundColor:
                                            AppColors.textPrimary,
                                      ),
                                      child: const Text(
                                        '← EXIT',
                                        semanticsLabel: 'Exit run',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.s4),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _hudPrimaryLine(depth),
                                            semanticsLabel:
                                                _hudPrimarySemantics(depth),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            // HUD numerals stay within
                                            // bounds at large system
                                            // font scales.
                                            textScaler: MediaQuery
                                                    .textScalerOf(context)
                                                .clamp(
                                                    minScaleFactor: 0.85,
                                                    maxScaleFactor: 1.15),
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelLarge,
                                          ),
                                          const SizedBox(height: 2),
                                          // Hearts / ✓ score: laid out at
                                          // intrinsic size and scaled
                                          // down, so they can never wrap
                                          // onto a second line.
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              _hudScoreLine,
                                              semanticsLabel:
                                                  _hudScoreSemantics,
                                              maxLines: 1,
                                              softWrap: false,
                                              textScaler: MediaQuery
                                                      .textScalerOf(context)
                                                  .clamp(
                                                      minScaleFactor: 0.85,
                                                      maxScaleFactor: 1.15),
                                              style: TextStyle(
                                                color: _isUiLayerMode
                                                    ? AppColors.gold
                                                    : AppColors.crimson,
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          if (chaseMarker.isNotEmpty)
                                            Text(
                                              chaseMarker,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              textScaler: MediaQuery
                                                      .textScalerOf(context)
                                                  .clamp(
                                                      minScaleFactor: 0.85,
                                                      maxScaleFactor: 1.15),
                                              style: TextStyle(
                                                color: AppColors.gold,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: 1.2,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.s4),
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 52),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          '+$_xpThisRun XP',
                                          semanticsLabel:
                                              '$_xpThisRun XP earned',
                                          maxLines: 1,
                                          softWrap: false,
                                          textScaler: MediaQuery
                                                  .textScalerOf(context)
                                              .clamp(
                                                  minScaleFactor: 0.85,
                                                  maxScaleFactor: 1.15),
                                          style: TextStyle(
                                            color: AppColors.gold,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_isCaseModeRun)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: AppSpacing.s16),
                                  child: Text(
                                    // todaysCase.id already carries the
                                    // "CASE #" prefix.
                                    '${widget.controller.todaysCase.id} — '
                                    '${widget.controller.todaysCase.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.labelLarge,
                                  ),
                                ),
                              SizedBox(height: playGap),
                              if (breachCountdown != null)
                                _BreachCountdownCard(
                                  secondsRemaining: breachCountdown,
                                  depth: _engine.depth,
                                ),
                              if (breachCountdown == null &&
                                  !_isUiLayerMode &&
                                  activeRound != null &&
                                  _engine.state == RunState.showing)
                                _stimulusCard(
                                    activeRound.round.stimuli[_stimulusIndex
                                        .clamp(
                                            0,
                                            activeRound.round.stimuli.length -
                                                1)],
                                    depth: activeRound.round.depth),
                              if (_isAuditMode &&
                                  auditStimulus != null &&
                                  (_auditPhase == _AuditPhase.showingBefore ||
                                      _auditPhase ==
                                          _AuditPhase.showingAfter))
                                _stimulusCard(auditStimulus,
                                    depth: _auditRoundIndex + 1),
                              if (_isStroopMode &&
                                  _stroopRound != null &&
                                  (_stroopPhase == _StroopPhase.question ||
                                      _stroopPhase ==
                                          _StroopPhase.feedback))
                                _StroopCard(round: _stroopRound!),
                              if (breachCountdown == null &&
                                  !_isUiLayerMode &&
                                  activeRound != null &&
                                  _engine.state == RunState.question)
                                _QuestionPrompt(prompt: activeRound.prompt),
                              if (_isAuditMode &&
                                  activeAudit != null &&
                                  (_auditPhase == _AuditPhase.question ||
                                      _auditPhase == _AuditPhase.feedback))
                                _AuditPrompt(
                                  round: activeAudit.round,
                                  reveal:
                                      _auditPhase == _AuditPhase.feedback,
                                ),
                              if (_isStroopMode &&
                                  _stroopRound != null &&
                                  (_stroopPhase == _StroopPhase.question ||
                                      _stroopPhase ==
                                          _StroopPhase.feedback))
                                _StroopPrompt(
                                  round: _stroopRound!,
                                  reveal:
                                      _stroopPhase == _StroopPhase.feedback,
                                ),
                              if (_isDeadDropMode)
                                _DeadDropPrompt(
                                  phase: _deadDropPhase,
                                  sequence: _deadDropSequence,
                                  outcomeCorrect: _deadDropOutcomeCorrect,
                                ),
                              // H-01: Feedback always reveals the graded
                              // target stimulus (stimuli[targetIndex]),
                              // never _stimulusIndex (last memorized card).
                              if (breachCountdown == null &&
                                  !_isUiLayerMode &&
                                  activeRound != null &&
                                  _engine.state == RunState.feedback)
                                AnimatedBuilder(
                                  animation: _pulseController,
                                  builder: (context, child) {
                                    final pulse = math.sin(
                                        _pulseController.value * math.pi);
                                    return Transform.scale(
                                      scale: 1 + 0.06 * pulse,
                                      child: child,
                                    );
                                  },
                                  child: _stimulusCard(
                                      activeRound.targetStimulus,
                                      depth: activeRound.round.depth),
                                ),
                              if (_isAuditMode &&
                                  auditStimulus != null &&
                                  _auditPhase == _AuditPhase.feedback)
                                AnimatedBuilder(
                                  animation: _pulseController,
                                  builder: (context, child) {
                                    final pulse = math.sin(
                                        _pulseController.value * math.pi);
                                    return Transform.scale(
                                      scale: 1 + 0.06 * pulse,
                                      child: child,
                                    );
                                  },
                                  child: _stimulusCard(auditStimulus,
                                      depth: _auditRoundIndex + 1),
                                ),
                              SizedBox(height: playGap),
                              // Timer caption (visual only; the round
                              // timing itself is owned by this screen).
                              if (breachCountdown == null &&
                                  activeRound != null &&
                                  !_isUiLayerMode)
                                Text(
                                  [
                                    if (_engine.state == RunState.showing)
                                      'MEMORIZE · ${activeRound.round.memorizeSeconds.toStringAsFixed(2)}s'
                                    else if (_engine.state == RunState.feedback)
                                      'LOCKED'
                                    else
                                      'ANSWER',
                                    if (_engine.streak > 0)
                                      'STREAK ×${_engine.streak}',
                                    if (heat > 0) 'HEAT ${'▲' * heat}',
                                  ].join(' · '),
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(
                                        color:
                                            heat == 0 ? null : heatColor,
                                      ),
                                ),
                              if (_isAuditMode)
                                Text(
                                  [
                                    switch (_auditPhase) {
                                      _AuditPhase.showingBefore =>
                                        'MEMORIZE',
                                      _AuditPhase.showingAfter => 'COMPARE',
                                      _AuditPhase.question => 'ANSWER',
                                      _AuditPhase.feedback =>
                                        _auditOutcomeCorrect
                                            ? 'CORRECT'
                                            : 'MISSED',
                                    },
                                    if (_auditStreak > 0)
                                      'STREAK ×$_auditStreak',
                                  ].join(' · '),
                                  textAlign: TextAlign.center,
                                  style:
                                      Theme.of(context).textTheme.labelLarge,
                                ),
                              if (_isStroopMode)
                                Text(
                                  [
                                    switch (_stroopPhase) {
                                      _StroopPhase.question => 'ANSWER',
                                      _StroopPhase.feedback =>
                                        _stroopOutcomeCorrect
                                            ? 'CORRECT'
                                            : 'MISSED',
                                    },
                                    if (_stroopStreak > 0)
                                      'STREAK ×$_stroopStreak',
                                    if (_stroopCorrect > 0)
                                      '+$_stroopBonusBeans BEAN BONUS',
                                  ].join(' · '),
                                  textAlign: TextAlign.center,
                                  style:
                                      Theme.of(context).textTheme.labelLarge,
                                ),
                              if (_isDeadDropMode)
                                Text(
                                  [
                                    switch (_deadDropPhase) {
                                      _DeadDropPhase.showing => 'MEMORIZE',
                                      _DeadDropPhase.recall =>
                                        'STEP $_deadDropProgress/${_deadDropSequence.length}',
                                      _DeadDropPhase.feedback =>
                                        _deadDropOutcomeCorrect
                                            ? 'CORRECT'
                                            : 'MISSED',
                                    },
                                    if (_deadDropStreak > 0)
                                      'STREAK ×$_deadDropStreak',
                                    if (_deadDropUnlockedLogs > 0)
                                      'LOGS +$_deadDropUnlockedLogs',
                                  ].join(' · '),
                                  textAlign: TextAlign.center,
                                  style:
                                      Theme.of(context).textTheme.labelLarge,
                                ),
                              if (_decoyCue != null)
                                Text(
                                  _decoyCue!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: AppColors.gold,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                              const SizedBox(height: AppSpacing.s12),
                              // Visual transition lock bar between normal
                              // rounds (H-02 / M-05).
                              if (breachCountdown == null &&
                                  ((!_isUiLayerMode &&
                                          activeRound != null &&
                                          _engine.state == RunState.feedback) ||
                                      (_isAuditMode &&
                                          activeAudit != null &&
                                          _auditPhase == _AuditPhase.feedback)))
                                _TransitionLockBar(
                                    animation: _lockBarController),
                              // Answer deck: opaque, framed, and painted
                              // ABOVE the tunnel mask so the radar rings
                              // and card labels never overlap.
                              if (breachCountdown == null &&
                                  !_isUiLayerMode &&
                                  activeRound != null &&
                                  (_engine.state == RunState.question ||
                                      _engine.state == RunState.feedback))
                                _AnswerDeck(
                                  child: _ChoiceGrid(
                                    key: ValueKey<int>(activeRound.roundId),
                                    stamped: activeRound,
                                    selected: _selectedChoice,
                                    enabled:
                                        _engine.state == RunState.question &&
                                            !_isTapLocked,
                                    revealed:
                                        _engine.state == RunState.feedback,
                                    maxHeight: deckHeight,
                                    onPick: (index) => _handlePick(index,
                                        roundId: activeRound.roundId),
                                  ),
                                ),
                              if (_isAuditMode &&
                                  activeAudit != null &&
                                  (_auditPhase == _AuditPhase.question ||
                                      _auditPhase == _AuditPhase.feedback))
                                _AnswerDeck(
                                  child: _AuditChoiceGrid(
                                    key: ValueKey<int>(activeAudit.roundId),
                                    round: activeAudit.round,
                                    selectedIndex: _auditSelectedIndex,
                                    enabled:
                                        _auditPhase == _AuditPhase.question &&
                                            !_isTapLocked,
                                    revealed:
                                        _auditPhase == _AuditPhase.feedback,
                                    maxHeight: deckHeight,
                                    onPick: (attr) => _handleAuditPick(attr,
                                        roundId: activeAudit.roundId),
                                  ),
                                ),
                              if (_isStroopMode &&
                                  _stroopRound != null &&
                                  (_stroopPhase == _StroopPhase.question ||
                                      _stroopPhase == _StroopPhase.feedback))
                                _AnswerDeck(
                                  child: _StroopChoiceGrid(
                                    key: ValueKey<int>(_stroopRoundId),
                                    round: _stroopRound!,
                                    selected: _stroopSelected,
                                    enabled:
                                        _stroopPhase == _StroopPhase.question &&
                                            !_isTapLocked,
                                    revealed: _stroopPhase ==
                                        _StroopPhase.feedback,
                                    maxHeight: deckHeight,
                                    onPick: _handleStroopPick,
                                  ),
                                ),
                              if (_isDeadDropMode)
                                _AnswerDeck(
                                  child: _DeadDropPadGrid(
                                    flashIndex: _deadDropFlashIndex,
                                    recall:
                                        _deadDropPhase == _DeadDropPhase.recall &&
                                            !_isTapLocked,
                                    maxHeight: deckHeight,
                                    onPad: _handleDeadDropPad,
                                  ),
                                ),
                              SizedBox(height: bottomGap),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (_bannerText != null)
              Positioned(
                top: 96,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.s16,
                          vertical: AppSpacing.s8),
                      decoration: BoxDecoration(
                        color: AppColors.canvas.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppColors.volt, width: 1),
                      ),
                      child: Text(
                        _bannerText!,
                        style: TextStyle(
                          color: AppColors.volt,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.6,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (showPausedOverlay)
              Positioned.fill(
                child: _PausedOverlay(
                  onResume: _onExplicitResume,
                  onExit: _onExit,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Lightweight overlay shown when OS focus loss pauses an active round.
/// Holds the round clock frozen until the player taps RESUME (or EXIT).
class _PausedOverlay extends StatelessWidget {
  final VoidCallback onResume;
  final VoidCallback onExit;

  const _PausedOverlay({
    required this.onResume,
    required this.onExit,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Run paused',
      child: Material(
        key: const ValueKey('run-paused-overlay'),
        color: AppColors.canvas.withValues(alpha: 0.90),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.s24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Container(
                  padding: const EdgeInsets.all(AppSpacing.s24),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.hairline),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'PAUSED',
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                      const SizedBox(height: AppSpacing.s12),
                      Text(
                        'Witness feed held. Tap RESUME when ready.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppSpacing.s24),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: AppSpacing.s8,
                        runSpacing: AppSpacing.s8,
                        children: [
                          TextButton(
                            key: const ValueKey('run-paused-exit'),
                            onPressed: onExit,
                            child: const Text('EXIT'),
                          ),
                          FilledButton(
                            key: const ValueKey('run-paused-resume'),
                            onPressed: onResume,
                            child: const Text('RESUME'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact visual input-lock bar shown during the inter-round feedback
/// window so players can see input is locked before the next round swaps.
class _TransitionLockBar extends StatelessWidget {
  final Animation<double> animation;
  const _TransitionLockBar({required this.animation});

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('round-transition-lock-bar'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s16,
        vertical: AppSpacing.s4,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'INPUT LOCKED · NEXT ROUND',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: AppSpacing.s4),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) => LinearProgressIndicator(
                value: (1.0 - animation.value).clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: AppColors.hairline,
                valueColor: AlwaysStoppedAnimation<Color>(AppColors.volt),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Post-breach 3-second resume countdown card (Known Issue #2).
/// Keeps input locked and holds the resumed stimulus until 3 → 2 → 1 completes.
class _BreachCountdownCard extends StatelessWidget {
  final int secondsRemaining;
  final int depth;

  const _BreachCountdownCard({
    required this.secondsRemaining,
    required this.depth,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('breach-resume-countdown'),
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.s24),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s24,
        vertical: AppSpacing.s24,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.volt, width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'SIGNAL RESTORED',
            style: TextStyle(
              color: AppColors.volt,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: AppSpacing.s12),
          Text(
            '$secondsRemaining',
            key: const ValueKey('breach-countdown-value'),
            style: Theme.of(context).textTheme.displayLarge?.copyWith(
                  color: AppColors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
          const SizedBox(height: AppSpacing.s8),
          Text(
            'RESUMING DEPTH $depth IN ${secondsRemaining}s',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ],
      ),
    );
  }
}

class _QuestionPrompt extends StatelessWidget {
  final String prompt;
  const _QuestionPrompt({required this.prompt});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.s16),
      child: Text(
        prompt,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.headlineLarge,
      ),
    );
  }
}

/// Screen-reader label for a choice button, e.g.
/// "Colour RED", "Shape CIRCLE", "Direction pointing LEFT" —
/// with the feedback state appended once revealed.
String choiceSemanticsLabel(
  Choice choice, {
  bool showCorrect = false,
  bool showWrong = false,
}) {
  final base = switch (choice.attribute) {
    Attribute.color => 'Colour ${choice.value}',
    Attribute.shape => 'Shape ${choice.value}',
    Attribute.direction => 'Direction pointing '
        '${StimulusDirection.values
            .firstWhere((d) => d.arrow == choice.value,
                orElse: () => StimulusDirection.up)
            .label}',
  };
  return [
    base,
    if (showCorrect) 'correct answer',
    if (showWrong) 'wrong answer',
  ].join(', ');
}

class _ChoiceGrid extends StatelessWidget {
  final _StampedRound stamped;
  final int? selected;
  final bool enabled;
  final bool revealed;

  /// Vertical budget from the answer deck; cells stretch to fill it
  /// (clamped) so the deck reads as anchored. Null = legacy ratio.
  final double? maxHeight;
  final void Function(int) onPick;

  const _ChoiceGrid({
    super.key,
    required this.stamped,
    required this.selected,
    required this.enabled,
    required this.revealed,
    this.maxHeight,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildGrid(context, constraints.maxWidth),
      );

  Widget _buildGrid(BuildContext context, double availableWidth) {
    final choices = stamped.choices;
    final columns = choices.length == 6 ? 3 : 2;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: filledGridAspectRatio(
          itemCount: choices.length,
          columns: columns,
          width: availableWidth,
          maxHeight: maxHeight,
          defaultRatio: 1.6,
          minRatio: 1.0,
          maxRatio: 2.2,
        ),
      ),
      itemCount: choices.length,
      itemBuilder: (context, index) {
        final choice = choices[index];
        final isSelected = selected == index;
        final showCorrect = revealed && index == stamped.expectedAnswer;
        final showWrong = revealed && isSelected && !showCorrect;
        return Semantics(
          container: true,
          button: true,
          enabled: enabled,
          selected: isSelected,
          label: choiceSemanticsLabel(choice,
              showCorrect: showCorrect, showWrong: showWrong),
          child: InkWell(
          onTap: enabled ? () => onPick(index) : null,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: showCorrect
                  ? AppColors.green.withValues(alpha: 0.25)
                  : (showWrong
                      ? AppColors.crimson.withValues(alpha: 0.25)
                      : AppColors.surface),
              borderRadius: BorderRadius.circular(10),
            ),
            child: choice.attribute == Attribute.color
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        color: hexColor(StimulusColor.values
                            .firstWhere((c) => c.label == choice.value)
                            .hex),
                      ),
                      const SizedBox(width: AppSpacing.s8),
                      Text(choice.value,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  )
                : Text(
                    choice.value,
                    style: TextStyle(
                      fontSize:
                          choice.attribute == Attribute.direction ? 26 : 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
          ),
        );
      },
    );
  }
}

/// Phase 4 (Audit/Delta): "WHAT CHANGED?" prompt. In feedback it
/// reveals the changed attribute and its before/after values.
class _AuditPrompt extends StatelessWidget {
  final AuditDeltaRound round;
  final bool reveal;

  const _AuditPrompt({required this.round, this.reveal = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.s16),
      child: Column(
        children: [
          Text(
            'WHAT CHANGED?',
            textAlign: TextAlign.center,
            semanticsLabel: 'What changed between the two cards?',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          if (reveal) ...[
            const SizedBox(height: AppSpacing.s8),
            Text(
              '${auditAttributeLabel(round.changedAttribute)}: '
              '${round.beforeValue} → ${round.afterValue}',
              textAlign: TextAlign.center,
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
              style: TextStyle(
                color: AppColors.gold,
                fontSize: 13,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Phase 4c (Stroop Gauntlet): "NAME THE INK" prompt. In feedback
/// it reveals the correct ink colour.
class _StroopPrompt extends StatelessWidget {
  final StroopRound round;
  final bool reveal;

  const _StroopPrompt({required this.round, this.reveal = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.s16),
      child: Column(
        children: [
          Text(
            'NAME THE INK',
            textAlign: TextAlign.center,
            semanticsLabel: 'Name the ink colour. Ignore the word.',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          if (reveal) ...[
            const SizedBox(height: AppSpacing.s8),
            Text(
              'INK: ${round.ink.label}',
              textAlign: TextAlign.center,
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
              style: TextStyle(
                color: hexColor(round.ink.hex),
                fontSize: 13,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Stroop stimulus: the colour WORD rendered in a conflicting ink.
/// The accessible label carries both words so the conflict is
/// conveyed without vision; the visual word itself is excluded
/// from semantics. FittedBox keeps long words (VIOLET) inside
/// phone-width rows at any clamped text scale.
class _StroopCard extends StatelessWidget {
  final StroopRound round;

  const _StroopCard({required this.round});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.s24, vertical: AppSpacing.s24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Semantics(
        container: true,
        label: 'Word ${round.word.label} printed in ${round.ink.label} ink',
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              round.word.label,
              maxLines: 1,
              style: TextStyle(
                color: hexColor(round.ink.hex),
                fontSize: 48,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Stroop answer grid (2×2): one button per option colour, each
/// rendered as an ink swatch plus its label. Mirrors _AuditChoiceGrid
/// feedback colouring and exact-label semantics.
class _StroopChoiceGrid extends StatelessWidget {
  final StroopRound round;
  final StimulusColor? selected;
  final bool enabled;
  final bool revealed;

  /// Vertical budget from the answer deck (see _ChoiceGrid).
  final double? maxHeight;
  final void Function(StimulusColor) onPick;

  const _StroopChoiceGrid({
    super.key,
    required this.round,
    required this.selected,
    required this.enabled,
    required this.revealed,
    this.maxHeight,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildGrid(context, constraints.maxWidth),
      );

  Widget _buildGrid(BuildContext context, double availableWidth) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: filledGridAspectRatio(
          itemCount: round.options.length,
          columns: 2,
          width: availableWidth,
          maxHeight: maxHeight,
          defaultRatio: 2.4,
          minRatio: 1.6,
          maxRatio: 2.8,
        ),
      ),
      itemCount: round.options.length,
      itemBuilder: (context, index) {
        final color = round.options[index];
        final isSelected = selected == color;
        final showCorrect = revealed && color == round.ink;
        final showWrong = revealed && isSelected && !showCorrect;
        return Semantics(
          container: true,
          button: true,
          enabled: enabled,
          selected: isSelected,
          label: stroopChoiceSemanticsLabel(color,
              showCorrect: showCorrect, showWrong: showWrong),
          onTap: enabled ? () => onPick(color) : null,
          // ExcludeSemantics keeps the choice label exact (the swatch
          // label below would otherwise merge into it); gestures
          // still hit the InkWell.
          child: ExcludeSemantics(
            child: InkWell(
              key: ValueKey('stroop-choice-${color.name}'),
              onTap: enabled ? () => onPick(color) : null,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: showCorrect
                      ? AppColors.green.withValues(alpha: 0.25)
                      : (showWrong
                          ? AppColors.crimson.withValues(alpha: 0.25)
                          : AppColors.surface),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: hexColor(color.hex),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s8),
                    Text(
                      color.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Phase 4c (Dead Drop): phase prompt. Feedback reveals the full
/// sequence so a miss is reviewable before the next drop.
class _DeadDropPrompt extends StatelessWidget {
  final _DeadDropPhase phase;
  final List<int> sequence;
  final bool outcomeCorrect;

  const _DeadDropPrompt({
    required this.phase,
    required this.sequence,
    required this.outcomeCorrect,
  });

  @override
  Widget build(BuildContext context) {
    final (text, semantics) = switch (phase) {
      _DeadDropPhase.showing =>
        ('WATCH THE SEQUENCE', 'Watch the flash sequence'),
      _DeadDropPhase.recall =>
        ('REPEAT THE SEQUENCE', 'Repeat the sequence from memory'),
      _DeadDropPhase.feedback => (
          outcomeCorrect ? 'DROP RECEIVED' : 'SIGNAL LOST',
          outcomeCorrect ? 'Sequence correct' : 'Sequence missed'
        ),
    };
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.s16),
      child: Column(
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            semanticsLabel: semantics,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          if (phase == _DeadDropPhase.feedback) ...[
            const SizedBox(height: AppSpacing.s8),
            Text(
              'SEQUENCE: ${deadDropSequenceLabel(sequence)}',
              textAlign: TextAlign.center,
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
              style: TextStyle(
                color: AppColors.gold,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Dead Drop pad grid (2×2): the four sequence pads. During the
/// showing phase the flashed pad lights up; during recall the pads
/// are tappable. Each pad shows its direction arrow + shape label
/// in its ink colour.
class _DeadDropPadGrid extends StatelessWidget {
  final int? flashIndex;
  final bool recall;

  /// Vertical budget from the answer deck (see _ChoiceGrid).
  final double? maxHeight;
  final void Function(int) onPad;

  const _DeadDropPadGrid({
    required this.flashIndex,
    required this.recall,
    this.maxHeight,
    required this.onPad,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildGrid(context, constraints.maxWidth),
      );

  Widget _buildGrid(BuildContext context, double availableWidth) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: filledGridAspectRatio(
          itemCount: deadDropPads.length,
          columns: 2,
          width: availableWidth,
          maxHeight: maxHeight,
          defaultRatio: 1.15,
          minRatio: 0.95,
          maxRatio: 1.6,
        ),
      ),
      itemCount: deadDropPads.length,
      itemBuilder: (context, index) {
        final pad = deadDropPads[index];
        final isFlash = flashIndex == index;
        return Semantics(
          container: true,
          button: true,
          enabled: recall,
          label: 'Pad ${pad.direction.label}',
          onTap: recall ? () => onPad(index) : null,
          // ExcludeSemantics keeps the pad label exact (the arrow /
          // shape texts below would otherwise merge into it);
          // gestures still hit the InkWell.
          child: ExcludeSemantics(
            child: InkWell(
              key: ValueKey('dead-drop-pad-$index'),
              onTap: recall ? () => onPad(index) : null,
              child: Container(
                decoration: BoxDecoration(
                  color: isFlash
                      ? AppColors.green.withValues(alpha: 0.3)
                      : AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isFlash ? AppColors.volt : AppColors.hairline,
                    width: isFlash ? 2 : 1,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      pad.direction.arrow,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                      style: TextStyle(
                        color: hexColor(pad.color.hex),
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s8),
                    Text(
                      pad.shape.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Audit/Delta answer grid: one button per attribute. Mirrors
/// _ChoiceGrid's feedback colouring and semantics wording.
class _AuditChoiceGrid extends StatelessWidget {
  final AuditDeltaRound round;
  final int? selectedIndex;
  final bool enabled;
  final bool revealed;

  /// Vertical budget from the answer deck (see _ChoiceGrid).
  final double? maxHeight;
  final void Function(Attribute) onPick;

  const _AuditChoiceGrid({
    super.key,
    required this.round,
    required this.selectedIndex,
    required this.enabled,
    required this.revealed,
    this.maxHeight,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildGrid(context, constraints.maxWidth),
      );

  Widget _buildGrid(BuildContext context, double availableWidth) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: filledGridAspectRatio(
          itemCount: Attribute.values.length,
          columns: 3,
          width: availableWidth,
          maxHeight: maxHeight,
          defaultRatio: 1.4,
          minRatio: 0.9,
          maxRatio: 1.8,
        ),
      ),
      itemCount: Attribute.values.length,
      itemBuilder: (context, index) {
        final attribute = Attribute.values[index];
        final isSelected = selectedIndex == index;
        final showCorrect = revealed && attribute == round.changedAttribute;
        final showWrong = revealed && isSelected && !showCorrect;
        return Semantics(
          container: true,
          button: true,
          enabled: enabled,
          selected: isSelected,
          label: auditChoiceSemanticsLabel(attribute,
              showCorrect: showCorrect, showWrong: showWrong),
          onTap: enabled ? () => onPick(attribute) : null,
          // ExcludeSemantics keeps the choice label exact (the Text
          // below would otherwise merge into it); gestures still
          // hit the InkWell.
          child: ExcludeSemantics(
            child: InkWell(
            onTap: enabled ? () => onPick(attribute) : null,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: showCorrect
                    ? AppColors.green.withValues(alpha: 0.25)
                    : (showWrong
                        ? AppColors.crimson.withValues(alpha: 0.25)
                        : AppColors.surface),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                auditAttributeLabel(attribute),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            ),
          ),
        );
      },
    );
  }
}

/// Aspect ratio that lets an answer grid fill [maxHeight] at [columns]
/// columns inside [width], clamped to readable cell proportions.
///
/// The run screen gives the answer deck a share of the viewport so the
/// stimulus + cards feel anchored instead of floating above an empty
/// band; the cells then stretch to that budget. Short screens keep the
/// legacy [defaultRatio] because the clamp keeps cells sane.
double filledGridAspectRatio({
  required int itemCount,
  required int columns,
  required double width,
  required double? maxHeight,
  required double defaultRatio,
  required double minRatio,
  required double maxRatio,
}) {
  if (maxHeight == null || columns <= 0 || itemCount <= 0) {
    return defaultRatio;
  }
  final rows = (itemCount / columns).ceil();
  final cellWidth = (width - AppSpacing.s8 * (columns - 1)) / columns;
  final cellHeight = (maxHeight - AppSpacing.s8 * (rows - 1)) / rows;
  if (rows <= 0 || cellWidth <= 0 || cellHeight <= 0) return defaultRatio;
  return (cellWidth / cellHeight).clamp(minRatio, maxRatio).toDouble();
}

/// Soft mask over the tunnel: transparent through the stimulus area,
/// then fading to the canvas before the answer deck. Keeps the
/// radar/ripple rings a stimulus-area effect so they never show
/// through (or crowd) the answer cards.
class _RadarMask extends StatelessWidget {
  const _RadarMask();

  /// Mirrors AppColors.canvas (#05070A) — gradient stops need consts.
  static const Color _canvas = Color(0xFF05070A);

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x0005070A),
            Color(0x0005070A),
            Color(0xD905070A),
            _canvas,
          ],
          stops: [0.0, 0.30, 0.46, 0.58],
        ),
      ),
    );
  }
}

/// Opaque, hairline-framed panel that owns the answer deck. Painting it
/// above the tunnel guarantees the rings can never overlap or muddy
/// HEXAGON / SQUARE / CIRCLE / BAR, and it anchors the grid block.
class _AnswerDeck extends StatelessWidget {
  final Widget child;

  const _AnswerDeck({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
      padding: const EdgeInsets.all(AppSpacing.s8),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.hairline),
      ),
      child: child,
    );
  }
}
