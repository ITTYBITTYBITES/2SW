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
    this.auditRoundCount = 10,
    this.stroopRandomSeed,
    this.stroopRoundCount = 10,
    this.deadDropRandomSeed,
    this.deadDropRoundCount = 10,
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
  int _runMultiplier = 1;
  TunnelState _tunnelState = TunnelState.idle;
  int _stimulusIndex = 0;
  int _runToken = 0;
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
  /// When the freeze started, so the away window can be discounted from
  /// response-time stats and the input-buffer window on return.
  DateTime? _lifecyclePausedAt;
  /// [_runToken] captured at freeze time. Anything that advanced the run
  /// while we were away bumped the token; a mismatch means the round the
  /// freeze belonged to is gone and must not be resumed.
  int _lifecycleToken = 0;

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

  // --- Input buffer ---
  /// A tap landing during the feedback/transition window, consumed by
  /// the next question (one-shot) — fast players don't drop inputs.
  int? _bufferedChoice;
  DateTime? _bufferedAt;

  /// Buffered taps are queued only during the short feedback/transition
  /// window, then consumed one-shot at the next question. The window
  /// must cover the remainder of feedback plus the next round's
  /// memorize phase (~1–3s), hence 4s rather than a frame-scale value.
  static const Duration _inputBufferWindow = Duration(seconds: 4);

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
  AuditDeltaRound? _auditRound;
  late final math.Random _auditRng;
  int _auditTotal = 10;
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

  // --- Stroop Gauntlet session (UI-layer; core engine untouched) ---
  _StroopPhase _stroopPhase = _StroopPhase.question;
  StroopRound? _stroopRound;
  late final math.Random _stroopRng;
  int _stroopTotal = 10;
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
  late final math.Random _deadDropRng;
  int _deadDropTotal = 10;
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
  Stimulus get _auditStimulus => _auditPhase == _AuditPhase.showingBefore
      ? _auditRound!.before
      : _auditRound!.after;

  /// Effective mode: explicit [RunScreen.caseMode] wins; legacy call
  /// sites that only pass isCaseRun map to dailyCase/standard.
  CaseMode get _effectiveMode {
    if (widget.caseMode != CaseMode.standard) return widget.caseMode;
    return widget.isCaseRun ? CaseMode.dailyCase : CaseMode.standard;
  }

  bool get _isAuditMode => _effectiveMode == CaseMode.auditDelta;
  bool get _isStroopMode => _effectiveMode == CaseMode.stroopGauntlet;
  bool get _isDeadDropMode => _effectiveMode == CaseMode.deadDrop;

  /// UI-layer sessions (core RunEngine never started): their
  /// completion banks through the shared _finishRun tail with a
  /// locally built RunResult instead.
  bool get _isUiLayerMode => _isAuditMode || _isStroopMode || _isDeadDropMode;
  bool get _isCaseModeRun => _effectiveMode == CaseMode.dailyCase;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      // Any state that is not the foreground freezes the round; whatever
      // order the platform reports them in, the guard makes repeats a
      // no-op (see _pauseForLifecycle).
      onInactive: _pauseForLifecycle,
      onHide: _pauseForLifecycle,
      onPause: _pauseForLifecycle,
      onDetach: _pauseForLifecycle,
      onRestart: _resumeAfterLifecyclePause,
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
    widget.controller.audioGateway.startGameplayBgm();
    final config = widget.controller.runConfig(isCaseRun: _isCaseModeRun);
    _runMultiplier = config.multiplier;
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
      _auditTotal = widget.auditRoundCount.clamp(1, 30);
      _auditRng = math.Random(widget.auditRandomSeed);
      _playAuditRound();
    } else if (_isStroopMode) {
      _stroopTotal = widget.stroopRoundCount.clamp(1, 30);
      _stroopRng = math.Random(widget.stroopRandomSeed);
      _playStroopRound();
    } else if (_isDeadDropMode) {
      _deadDropTotal = widget.deadDropRoundCount.clamp(1, 30);
      _deadDropRng = math.Random(widget.deadDropRandomSeed);
      _playDeadDropRound();
    } else {
      _playRound(_engine.start());
    }
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _runToken++;
    _cancelRunTimers();
    _bannerTimer?.cancel();
    _pulseController.dispose();
    _shakeController.dispose();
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

  /// Freeze every pending round timer (called the moment the exit
  /// confirmation modal opens, so no heart can be lost behind it).
  void _pauseRunTimers() {
    if (_timersPaused) return;
    _timersPaused = true;
    for (final wait in List<_PausableWait>.of(_activeWaits)) {
      wait.pause();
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
  }

  /// Drop every pending round timer for good (exit / dispose).
  void _cancelRunTimers() {
    _timersPaused = false;
    for (final wait in List<_PausableWait>.of(_activeWaits)) {
      wait.cancel();
    }
    _activeWaits.clear();
  }

  // --- OS lifecycle: freeze the round, never the score ---------------
  /// Freeze every phase wait (memorize, answer window, feedback, recall)
  /// the moment the app leaves the foreground. Without this the answer
  /// window kept counting down behind the notification shade or the app
  /// switcher and a heart was gone on return, through no fault of the
  /// player. No [_runToken] bump here: cancelling the waits outright
  /// would abandon the live round's continuation chain and leave the
  /// screen stuck on a phase that never advances.
  void _pauseForLifecycle() {
    if (_lifecyclePaused || _exited || _finishing) return;
    _lifecyclePaused = true;
    _lifecyclePausedAt = DateTime.now();
    _lifecycleToken = _runToken;
    _pauseRunTimers();
    debugPrint('[RunScreen] lifecycle freeze (timers paused)');
  }

  /// Un-freeze on return, provided nothing overtook the round while the
  /// app was away and the exit modal is not the current owner of the
  /// freeze (its dismiss path resumes the round itself).
  void _resumeAfterLifecyclePause() {
    if (!_lifecyclePaused) return;
    _lifecyclePaused = false;
    final pausedAt = _lifecyclePausedAt;
    _lifecyclePausedAt = null;
    if (pausedAt != null) {
      // The away window is not thinking time: shift the anchors so it is
      // never billed as a slow response or burned through the 4s input
      // buffer.
      final away = DateTime.now().difference(pausedAt);
      final shownAt = _questionShownAt;
      if (shownAt != null) _questionShownAt = shownAt.add(away);
      final bufferedAt = _bufferedAt;
      if (bufferedAt != null) _bufferedAt = bufferedAt.add(away);
    }
    if (_exited || _finishing || _exitConfirming) return;
    if (_lifecycleToken != _runToken) {
      debugPrint('[RunScreen] lifecycle resume skipped (run moved on)');
      return;
    }
    _resumeRunTimers();
    debugPrint('[RunScreen] lifecycle resume (timers unpaused)');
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
    final token = ++_runToken;
    setState(() {
      _stimulusIndex = 0;
      _selectedChoice = null;
      _tunnelState = TunnelState.memorize;
    });
    _maybeShowShiftBanner(round.depth);
    _updateDecoyCue(round);
    // Serial memorize: each stimulus for memorizeSeconds, 180 ms gap.
    for (var i = 0; i < round.stimuli.length; i++) {
      if (token != _runToken || !mounted) return;
      setState(() => _stimulusIndex = i);
      await _wait(
          Duration(milliseconds: (round.memorizeSeconds * 1000).round()));
      if (token != _runToken || !mounted) return;
      if (i < round.stimuli.length - 1) {
        await _wait(const Duration(milliseconds: 180));
      }
    }
    if (token != _runToken || !mounted) return;
    _engine.showComplete();
    _questionShownAt = DateTime.now();
    setState(() => _tunnelState = TunnelState.question);
    // Input buffer: a tap queued during the previous feedback window
    // is consumed immediately if still fresh.
    final buffered = _bufferedChoice;
    final bufferedAt = _bufferedAt;
    _bufferedChoice = null;
    _bufferedAt = null;
    if (buffered != null &&
        bufferedAt != null &&
        DateTime.now().difference(bufferedAt) <= _inputBufferWindow &&
        buffered >= 0 &&
        buffered < round.choices.length) {
      await _onAnswer(buffered, fromBuffer: true);
      return;
    }
    // Answer window: timeout counts as wrong.
    await _wait(
        Duration(milliseconds: (round.answerWindowSeconds * 1000).round()));
    if (token != _runToken || !mounted) return;
    if (_engine.state == RunState.question) {
      await _onAnswer(-1); // timeout
    }
  }

  /// Phase 4 Audit/Delta: two rapid stimulus states back-to-back
  /// (before, gap, after), then a "what changed?" call. UI-layer
  /// only — the core RunEngine is never started in this mode, and
  /// completion banks through the shared _finishRun debrief tail
  /// with a locally built RunResult.
  Future<void> _playAuditRound() async {
    final token = ++_runToken;
    _auditRound = generateAuditDeltaRound(_auditRng);
    _auditSelectedIndex = null;
    _auditOutcomeCorrect = false;
    setState(() {
      _auditPhase = _AuditPhase.showingBefore;
      _tunnelState = TunnelState.memorize;
    });
    await _wait(_auditExposure);
    if (token != _runToken || !mounted) return;
    setState(() => _auditPhase = _AuditPhase.showingAfter);
    await _wait(_auditExposure);
    if (token != _runToken || !mounted) return;
    _questionShownAt = DateTime.now();
    setState(() {
      _auditPhase = _AuditPhase.question;
      _tunnelState = TunnelState.question;
    });
    await _wait(_auditAnswerWindow);
    if (token != _runToken || !mounted) return;
    if (_auditPhase == _AuditPhase.question) {
      await _onAuditAnswer(null); // timeout counts as a miss
    }
  }

  void _handleAuditPick(Attribute attribute) {
    if (_exitConfirming || _exited) return;
    if (_auditPhase == _AuditPhase.question) {
      _onAuditAnswer(attribute);
    }
  }

  Future<void> _onAuditAnswer(Attribute? picked) async {
    if (_auditPhase != _AuditPhase.question) return;
    final round = _auditRound!;
    final isTimeout = picked == null;
    final correct = !isTimeout && round.isCorrectPick(picked);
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
    if (!mounted) return;
    setState(() {
      _auditSelectedIndex = picked?.index;
      _auditOutcomeCorrect = correct;
      _auditPhase = _AuditPhase.feedback;
      _tunnelState = correct ? TunnelState.correct : TunnelState.wrong;
    });
    if (correct) {
      _pulseController.forward(from: 0);
    } else {
      _shakeController.forward(from: 0);
    }
    await _wait(const Duration(milliseconds: 650));
    if (!mounted) return;
    if (_auditRoundIndex + 1 >= _auditTotal) {
      await _finishRun();
      return;
    }
    _auditRoundIndex++;
    _playAuditRound();
  }

  /// Shared-debrief result for a finished Audit/Delta session:
  /// XP/distance mirror the core per-correct constants, maxDepth is
  /// session progress, and attribute outcomes feed the same
  /// bankRun persistence as engine runs. No core changes.
  RunResult _auditResult() => RunResult(
        maxDepth: _auditAnswered,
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
    final token = ++_runToken;
    _stroopRound = generateStroopRound(_stroopRng);
    _stroopSelected = null;
    _stroopOutcomeCorrect = false;
    _questionShownAt = DateTime.now();
    setState(() {
      _stroopPhase = _StroopPhase.question;
      _tunnelState = TunnelState.question;
    });
    await _wait(_stroopAnswerWindow);
    if (token != _runToken || !mounted) return;
    if (_stroopPhase == _StroopPhase.question) {
      await _onStroopAnswer(null); // timeout counts as a miss
    }
  }

  void _handleStroopPick(StimulusColor color) {
    if (_exitConfirming || _exited) return;
    if (_stroopPhase == _StroopPhase.question) {
      _onStroopAnswer(color);
    }
  }

  Future<void> _onStroopAnswer(StimulusColor? picked) async {
    if (_stroopPhase != _StroopPhase.question) return;
    final round = _stroopRound!;
    final isTimeout = picked == null;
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
    if (!mounted) return;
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
  RunResult _stroopResult() => RunResult(
        maxDepth: _stroopAnswered,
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
    _stroopCorrect = 0;
    _stroopAnswered = 0;
    _stroopStreak = 0;
    _stroopBestStreak = 0;
    _stroopOutcomes.clear();
    _stroopRound = null;
    _stroopSelected = null;
    _stroopOutcomeCorrect = false;
    _stroopPhase = _StroopPhase.question;
  }

  /// Phase 4c Dead Drop: a short pad sequence (2–4 steps) flashes,
  /// then the player repeats it from memory on the pad grid.
  /// Completing a sequence attempts a free dossier-log unlock for
  /// the current operative (see unlockNextLogFromDeadDrop).
  /// UI-layer only — completion banks through _finishRun.
  Future<void> _playDeadDropRound() async {
    final token = ++_runToken;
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
      if (token != _runToken || !mounted) return;
      setState(() => _deadDropFlashIndex = _deadDropSequence[i]);
      await _wait(_deadDropFlashStep);
      if (token != _runToken || !mounted) return;
      setState(() => _deadDropFlashIndex = null);
      await _wait(_deadDropFlashGap);
    }
    if (token != _runToken || !mounted) return;
    _questionShownAt = DateTime.now();
    setState(() {
      _deadDropPhase = _DeadDropPhase.recall;
      _tunnelState = TunnelState.question;
    });
    await _wait(_deadDropRecallWindow);
    if (token != _runToken || !mounted) return;
    if (_deadDropPhase == _DeadDropPhase.recall) {
      // Recall window expired: the sequence counts as missed.
      await _finishDeadDropRound(false, timedOut: true);
    }
  }

  void _handleDeadDropPad(int index) {
    if (_exitConfirming || _exited) return;
    if (_deadDropPhase != _DeadDropPhase.recall) return;
    // Invalidate the pending recall-timeout continuation.
    _runToken++;
    final expected = _deadDropSequence[_deadDropProgress];
    if (index == expected) {
      widget.controller.audioGateway.playSfx(AudioCue.correct);
      widget.controller.triggerHapticLight();
      _deadDropProgress++;
      if (_deadDropProgress >= _deadDropSequence.length) {
        _finishDeadDropRound(true);
      } else {
        setState(() {});
      }
    } else {
      widget.controller.audioGateway.playSfx(AudioCue.wrong);
      _finishDeadDropRound(false);
    }
  }

  Future<void> _finishDeadDropRound(bool correct,
      {bool timedOut = false}) async {
    if (_deadDropPhase != _DeadDropPhase.recall) return;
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
    if (!mounted) return;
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
  }

  void _resetAuditSession() {
    _auditRoundIndex = 0;
    _auditCorrect = 0;
    _auditAnswered = 0;
    _auditStreak = 0;
    _auditBestStreak = 0;
    _auditOutcomes.clear();
    _auditRound = null;
    _auditSelectedIndex = null;
    _auditOutcomeCorrect = false;
    _auditPhase = _AuditPhase.showingBefore;
  }

  Future<void> _onAnswer(int choiceIndex, {bool fromBuffer = false}) async {
    if (_engine.state != RunState.question || _exited) return;
    final token = _runToken;
    final isTimeout = choiceIndex < 0;
    final answerRound = _engine.currentRound;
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
    if (!mounted) return;
    setState(() {
      _selectedChoice = choiceIndex;
      _tunnelState = outcome == AnswerOutcome.correct
          ? TunnelState.correct
          : TunnelState.wrong;
    });
    if (outcome == AnswerOutcome.correct) {
      _pulseController.forward(from: 0);
    } else {
      _shakeController.forward(from: 0);
    }
    // Local debrief stats (response times exclude buffered taps, whose
    // measured latency would be ~0 and meaningless).
    if (isTimeout) {
      _timeoutCount++;
    } else if (!fromBuffer && shownAt != null) {
      _responseTimes.add(DateTime.now().difference(shownAt));
    }
    if (outcome != AnswerOutcome.correct && answerRound != null) {
      final attr = answerRound.questionAttribute;
      _missedByAttribute[attr.name] = (_missedByAttribute[attr.name] ?? 0) + 1;
      if (attr == Attribute.color) {
        final ink = answerRound
            .stimuli[answerRound.targetIndex].color.label;
        _missedInk[ink] = (_missedInk[ink] ?? 0) + 1;
      }
    }
    // 650 ms feedback, then advance / breach / over.
    await _wait(const Duration(milliseconds: 650));
    if (token != _runToken || !mounted || _exited) return;
    final next = _engine.advanceAfterFeedback();
    if (!mounted) return;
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
      if (!mounted) return;
      if (continued && _engine.breachContinue()) {
        _playRound(_engine.currentRound!);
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
    _bufferedChoice = null;
    _bufferedAt = null;
    final result = _isAuditMode
        ? _auditResult()
        : _isStroopMode
            ? _stroopResult()
            : _isDeadDropMode
                ? _deadDropResult()
                : _engine.result();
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
    );
    if (!mounted) return;
    final action = await showDebrief(
      context,
      controller: widget.controller,
      result: result,
      runMultiplier: _runMultiplier,
      isCaseRun: _isCaseModeRun,
      callout: _runCallout(),
      modeLabel: _effectiveMode.label,
      modeFraming: _effectiveMode.debriefFraming,
    );
    if (!mounted) return;
    // Post-dismiss interstitial gate hook (docs/01 §7). NoOp in Phase 2.
    await _postRunAdGate(result.shown);
    if (!mounted) return;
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
      if (!mounted) return;
    }
    if (!mounted) return;
    if (openRigRequested) {
      Navigator.of(context).pop(true);
    } else if (action == DebriefAction.runAgain) {
      _finishing = false;
      _resetRunTracking();
      // Recompute config for the replay: consume a just-armed daily
      // double (set when the finished run cleared the case) and pick
      // up current shields/multiplier instead of reusing stale finals.
      final config = widget.controller.runConfig(isCaseRun: _isCaseModeRun);
      _runMultiplier = config.multiplier;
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

  Future<void> _postRunAdGate(int answeredThisRun) async {
    final now = DateTime.now();
    final state = widget.controller.state;
    final gate = InterstitialGate(
      isAdFree: state.isAdFree,
      isSeasonPassActive: state.isSeasonPassActive(now),
      hasSeenTraining: state.hasSeenTraining,
      runsCompleted: state.runsCompleted,
      lastInterstitialAt: state.lastInterstitialAt == null
          ? null
          : DateTime.parse(state.lastInterstitialAt!),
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
    if (_finishing || _exitConfirming || _exited) return;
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
      _pauseRunTimers();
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
        // spent in the dialog never counts against the player).
        _resumeRunTimers();
        setState(() {});
        return;
      }
      // ABANDON: one deterministic pop back to the Hub — no debrief or
      // gift sheet stacked on top of it.
      _exitToHub(bankRun: true);
      return;
    }
    // Un-progressed exit (no shields lost yet): keep the existing
    // banked-debrief flow, but drop the dying round's timers first.
    _runToken++;
    _cancelRunTimers();
    if (_engine.state != RunState.idle && _engine.state != RunState.over) {
      _engine.exitRun();
      _finishRun();
    } else if (mounted) {
      Navigator.of(context).pop(false);
    }
  }

  /// Deterministic exit used by ABANDON RUN and the Android system
  /// Back gesture: cancel every pending run timer, invalidate late
  /// callbacks from the dying round, clear all input/modal blockers,
  /// optionally bank the run silently, then pop exactly once.
  void _exitToHub({required bool bankRun}) {
    if (_exited) return;
    _exited = true;
    _runToken++; // late callbacks from the dying round die here
    _cancelRunTimers();
    _exitConfirming = false;
    _finishing = true; // nothing else may start a round now
    _bufferedChoice = null;
    _bufferedAt = null;
    _bannerTimer?.cancel();
    _bannerText = null;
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

  /// Grid taps: answer immediately in the question phase; queue
  /// (buffer) taps landing in the feedback/transition window.
  void _handlePick(int index) {
    if (_exitConfirming || _exited) return;
    if (_engine.state == RunState.question) {
      _onAnswer(index);
    } else if (_engine.state == RunState.feedback) {
      _bufferedChoice = index;
      _bufferedAt = DateTime.now();
    }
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

  /// HUD score line: hearts for engine runs, ✓ correct/total for the
  /// UI-layer sessions.
  String get _hudScoreLine {
    if (_isAuditMode) return '✓ $_auditCorrect/$_auditTotal';
    if (_isStroopMode) return '✓ $_stroopCorrect/$_stroopTotal';
    if (_isDeadDropMode) return '✓ $_deadDropCompleted/$_deadDropTotal';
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
      return '$_deadDropCompleted sequences of $_deadDropTotal rounds';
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
    final round = _engine.currentRound;
    final depth = round?.depth ?? _engine.depth;
    final speedFactor = (depth / 30).clamp(0.2, 1.0);
    final heat = _streakHeat;
    final heatColor = _heatColor(heat);
    // PB / Case chase marker: within 3 depth below the target.
    final bestDepth = widget.controller.state.bestDepth;
    final caseTarget = _caseDepthTarget;
    final nearBest =
        bestDepth > 0 && depth >= bestDepth - 3 && depth < bestDepth;
    final nearCase =
        caseTarget != null && depth >= caseTarget - 3 && depth < caseTarget;
    final chaseMarker = [
      if (nearCase) 'CASE PUSH ★',
      if (nearBest) 'PB CHASE ★',
    ].join(' · ');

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
            TunnelBackground(
              state: _tunnelState,
              speedFactor: speedFactor,
              theme: theme,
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
                                            horizontal: AppSpacing.s8,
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
                                    const SizedBox(width: AppSpacing.s8),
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
                                    const SizedBox(width: AppSpacing.s8),
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 92),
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
                              if (!_isUiLayerMode &&
                                  round != null &&
                                  _engine.state == RunState.showing)
                                _stimulusCard(round.stimuli[_stimulusIndex],
                                    depth: round.depth),
                              if (_isAuditMode &&
                                  (_auditPhase == _AuditPhase.showingBefore ||
                                      _auditPhase ==
                                          _AuditPhase.showingAfter))
                                _stimulusCard(_auditStimulus,
                                    depth: _auditRoundIndex + 1),
                              if (_isStroopMode &&
                                  (_stroopPhase == _StroopPhase.question ||
                                      _stroopPhase ==
                                          _StroopPhase.feedback))
                                _StroopCard(round: _stroopRound!),
                              if (!_isUiLayerMode &&
                                  round != null &&
                                  _engine.state == RunState.question)
                                _QuestionPrompt(round: round),
                              if (_isAuditMode &&
                                  (_auditPhase == _AuditPhase.question ||
                                      _auditPhase == _AuditPhase.feedback))
                                _AuditPrompt(
                                  round: _auditRound!,
                                  reveal:
                                      _auditPhase == _AuditPhase.feedback,
                                ),
                              if (_isStroopMode &&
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
                              if (!_isUiLayerMode &&
                                  round != null &&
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
                                      round.stimuli[_stimulusIndex],
                                      depth: round.depth),
                                ),
                              if (_isAuditMode &&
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
                                  child: _stimulusCard(_auditStimulus,
                                      depth: _auditRoundIndex + 1),
                                ),
                              SizedBox(height: playGap),
                              // Timer caption (visual only; the round
                              // timing itself is owned by this screen).
                              if (round != null && !_isUiLayerMode)
                                Text(
                                  [
                                    if (_engine.state == RunState.showing)
                                      'MEMORIZE · ${round.memorizeSeconds.toStringAsFixed(2)}s'
                                    else if (_bufferedChoice != null)
                                      'ANSWER BUFFERED'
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
                                        'REPEAT $_deadDropProgress/${_deadDropSequence.length}',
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
                              // Answer deck: opaque, framed, and painted
                              // ABOVE the tunnel mask so the radar rings
                              // and card labels never overlap.
                              if (!_isUiLayerMode &&
                                  round != null &&
                                  (_engine.state == RunState.question ||
                                      _engine.state == RunState.feedback))
                                _AnswerDeck(
                                  child: _ChoiceGrid(
                                    round: round,
                                    selected: _selectedChoice,
                                    enabled: _engine.state == RunState.question,
                                    bufferTaps: _engine.state == RunState.feedback,
                                    maxHeight: deckHeight,
                                    onPick: _handlePick,
                                  ),
                                ),
                              if (_isAuditMode &&
                                  (_auditPhase == _AuditPhase.question ||
                                      _auditPhase == _AuditPhase.feedback))
                                _AnswerDeck(
                                  child: _AuditChoiceGrid(
                                    round: _auditRound!,
                                    selectedIndex: _auditSelectedIndex,
                                    enabled: _auditPhase == _AuditPhase.question,
                                    revealed:
                                        _auditPhase == _AuditPhase.feedback,
                                    maxHeight: deckHeight,
                                    onPick: _handleAuditPick,
                                  ),
                                ),
                              if (_isStroopMode &&
                                  (_stroopPhase == _StroopPhase.question ||
                                      _stroopPhase == _StroopPhase.feedback))
                                _AnswerDeck(
                                  child: _StroopChoiceGrid(
                                    round: _stroopRound!,
                                    selected: _stroopSelected,
                                    enabled: _stroopPhase == _StroopPhase.question,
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
                                    recall: _deadDropPhase == _DeadDropPhase.recall,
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
          ],
        ),
      ),
    );
  }
}

class _QuestionPrompt extends StatelessWidget {
  final Round round;
  const _QuestionPrompt({required this.round});

  String get _attributeLabel => switch (round.questionAttribute) {
        Attribute.color => 'COLOUR',
        Attribute.shape => 'SHAPE',
        Attribute.direction => 'DIRECTION',
      };

  @override
  Widget build(BuildContext context) {
    final target = round.targetIndex == 0
        ? '1ST'
        : round.targetIndex == 1
            ? '2ND'
            : '3RD';
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.s16),
      child: Text(
        'WHAT $_attributeLabel WAS THE ${round.stimuli.length == 1 ? '' : '$target '}CARD?',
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
  final Round round;
  final int? selected;
  final bool enabled;

  /// When true (feedback window), taps are captured as buffered input
  /// by the parent instead of being dropped.
  final bool bufferTaps;

  /// Vertical budget from the answer deck; cells stretch to fill it
  /// (clamped) so the deck reads as anchored. Null = legacy ratio.
  final double? maxHeight;
  final void Function(int) onPick;

  const _ChoiceGrid({
    required this.round,
    required this.selected,
    required this.enabled,
    this.bufferTaps = false,
    this.maxHeight,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildGrid(context, constraints.maxWidth),
      );

  Widget _buildGrid(BuildContext context, double availableWidth) {
    final columns = round.choices.length == 6 ? 3 : 2;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: filledGridAspectRatio(
          itemCount: round.choices.length,
          columns: columns,
          width: availableWidth,
          maxHeight: maxHeight,
          defaultRatio: 1.6,
          minRatio: 1.0,
          maxRatio: 2.2,
        ),
      ),
      itemCount: round.choices.length,
      itemBuilder: (context, index) {
        final choice = round.choices[index];
        final isSelected = selected == index;
        final showCorrect = !enabled && index == round.correctIndex;
        final showWrong = !enabled && isSelected && !showCorrect;
        return Semantics(
          container: true,
          button: true,
          enabled: enabled || bufferTaps,
          selected: isSelected,
          label: choiceSemanticsLabel(choice,
              showCorrect: showCorrect, showWrong: showWrong),
          child: InkWell(
          onTap: (enabled || bufferTaps) ? () => onPick(index) : null,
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
