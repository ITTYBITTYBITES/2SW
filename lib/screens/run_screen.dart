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
import '../services/audio_service.dart' as live_audio;
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/gift_sheet.dart';
import '../widgets/stimulus_card.dart';
import '../widgets/tunnel_painter.dart';
import 'run_modals.dart';

/// Audit/Delta presentation phases (UI-layer only; see _playAuditRound).
enum _AuditPhase { showingBefore, showingAfter, question, feedback }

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
  bool get _isCaseModeRun => _effectiveMode == CaseMode.dailyCase;

  @override
  void initState() {
    super.initState();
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
      startingShields: config.shields,
      xpMultiplier: config.multiplier,
      rankSpeedOffset: config.speedOffset,
      isCaseRun: config.isCaseRun,
      caseCheck: config.caseCheck,
    );
    if (_isAuditMode) {
      _auditTotal = widget.auditRoundCount.clamp(1, 30);
      _auditRng = math.Random(widget.auditRandomSeed);
      _playAuditRound();
    } else {
      _playRound(_engine.start());
    }
  }

  @override
  void dispose() {
    _runToken++;
    _bannerTimer?.cancel();
    _pulseController.dispose();
    _shakeController.dispose();
    widget.controller.audioGateway.stopGameplayBgm();
    super.dispose();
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
      await Future<void>.delayed(
          Duration(milliseconds: (round.memorizeSeconds * 1000).round()));
      if (token != _runToken || !mounted) return;
      if (i < round.stimuli.length - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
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
    await Future<void>.delayed(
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
    await Future<void>.delayed(_auditExposure);
    if (token != _runToken || !mounted) return;
    setState(() => _auditPhase = _AuditPhase.showingAfter);
    await Future<void>.delayed(_auditExposure);
    if (token != _runToken || !mounted) return;
    _questionShownAt = DateTime.now();
    setState(() {
      _auditPhase = _AuditPhase.question;
      _tunnelState = TunnelState.question;
    });
    await Future<void>.delayed(_auditAnswerWindow);
    if (token != _runToken || !mounted) return;
    if (_auditPhase == _AuditPhase.question) {
      await _onAuditAnswer(null); // timeout counts as a miss
    }
  }

  void _handleAuditPick(Attribute attribute) {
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
    await Future<void>.delayed(const Duration(milliseconds: 650));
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
    if (_engine.state != RunState.question) return;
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
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted) return;
    final next = _engine.advanceAfterFeedback();
    if (!mounted) return;
    if (next != null) {
      _playRound(next);
      return;
    }
    if (_engine.state == RunState.breach) {
      widget.controller.audioGateway.playSfx(AudioCue.breach);
      widget.controller.triggerHapticHeavy();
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
    final result = _isAuditMode ? _auditResult() : _engine.result();
    if (result.caseCleared) {
      widget.controller.audioGateway.playSfx(AudioCue.caseCleared);
      widget.controller.triggerHapticMedium();
    }
    final gift = await widget.controller.finishRun(result);
    if (!mounted) return;
    final action = await showDebrief(
      context,
      controller: widget.controller,
      result: result,
      runMultiplier: _runMultiplier,
      isCaseRun: _isCaseModeRun,
      callout: _runCallout(),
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
      } else {
        _engine = RunEngine(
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

  bool _exitConfirming = false;

  Future<void> _onExit() async {
    if (_finishing || _exitConfirming) return;
    // Audit/Delta sessions are UI-layer only (core engine idle):
    // exit pops straight back to the Hub without banking a debrief.
    if (_isAuditMode) {
      _runToken++;
      if (mounted) Navigator.of(context).pop(false);
      return;
    }
    // Docs/01 §3: confirm before abandoning a progressed run that has
    // already lost shields.
    if (_engine.depth > 1 && _engine.shieldsLost > 0) {
      _exitConfirming = true;
      final confirmed = await showExitConfirmDialog(
        context,
        depth: _engine.depth,
        shieldsLost: _engine.shieldsLost,
      );
      _exitConfirming = false;
      if (!confirmed || !mounted) return;
    }
    _runToken++;
    if (_engine.state != RunState.idle && _engine.state != RunState.over) {
      _engine.exitRun();
      _finishRun();
    } else if (mounted) {
      Navigator.of(context).pop(false);
    }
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
    final nearBest = bestDepth > 0 && depth >= bestDepth - 3 && depth < bestDepth;
    final nearCase =
        caseTarget != null && depth >= caseTarget - 3 && depth < caseTarget;
    final chaseMarker = [
      if (nearCase) 'CASE PUSH ★',
      if (nearBest) 'PB CHASE ★',
    ].join(' · ');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_finishing) {
          _onExit();
        }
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
          SafeArea(
            // Scroll fallback for short/narrow screens: content can
            // exceed the viewport height instead of overflowing.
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
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
              children: [
                // HUD: EXIT · DEPTH · DISTRICT · SHIELDS · XP
                // Streak heat: border glow escalates at streak 6/10/15+.
                Container(
                  margin: const EdgeInsets.fromLTRB(
                      AppSpacing.s8, AppSpacing.s8, AppSpacing.s8, 0),
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.s16, vertical: AppSpacing.s8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: heat == 0 ? AppColors.hairline : heatColor,
                      width: heat == 0 ? 1 : 1.5,
                    ),
                    boxShadow: heat == 0
                        ? null
                        : [
                            BoxShadow(
                              color: heatColor.withValues(alpha: 0.45),
                              blurRadius: 8.0 + heat * 4,
                            ),
                          ],
                  ),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: _onExit,
                        child: const Text('← EXIT', semanticsLabel: 'Exit run'),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              _isAuditMode
                                  ? 'AUDIT Δ · ROUND ${_auditRoundIndex + 1}/$_auditTotal'
                                  : 'DEPTH $depth · ${districtForDepth(depth)}',
                              semanticsLabel: _isAuditMode
                                  ? 'Audit delta round ${_auditRoundIndex + 1} of $_auditTotal'
                                  : 'Depth $depth, ${districtForDepth(depth)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              // HUD numerals stay within bounds at
                              // large system font scales.
                              textScaler: MediaQuery.textScalerOf(context)
                                  .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            if (_isAuditMode)
                              Text(
                                '✓ $_auditCorrect/$_auditTotal',
                                semanticsLabel:
                                    '$_auditCorrect correct of $_auditTotal rounds',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(
                                        minScaleFactor: 0.85,
                                        maxScaleFactor: 1.15),
                                style: TextStyle(
                                    color: AppColors.gold,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800),
                              )
                            else
                              Text(
                                List.generate(_engine.shields, (_) => '♥')
                                        .join(' ') +
                                    List.generate(
                                        (_engine.startingShields -
                                            _engine.shields),
                                        (_) => '♡').join(' '),
                                semanticsLabel:
                                    'Shields remaining: ${_engine.shields}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(
                                        minScaleFactor: 0.85,
                                        maxScaleFactor: 1.15),
                                style: TextStyle(
                                    color: AppColors.crimson, fontSize: 16),
                              ),
                            if (chaseMarker.isNotEmpty)
                              Text(
                                chaseMarker,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                      Flexible(
                        child: Text(
                          '+${_isAuditMode ? _auditCorrect * 10 * _runMultiplier : _engine.xpEarned} XP',
                          semanticsLabel:
                              '${_isAuditMode ? _auditCorrect * 10 * _runMultiplier : _engine.xpEarned} XP earned',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(minScaleFactor: 0.85, maxScaleFactor: 1.15),
                          style: TextStyle(
                              color: AppColors.gold,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_isCaseModeRun)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
                    child: Text(
                      // todaysCase.id already carries the "CASE #" prefix.
                      '${widget.controller.todaysCase.id} — '
                      '${widget.controller.todaysCase.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                const SizedBox(height: AppSpacing.s24),
                if (!_isAuditMode &&
                    round != null &&
                    _engine.state == RunState.showing)
                  _stimulusCard(round.stimuli[_stimulusIndex],
                      depth: round.depth),
                if (_isAuditMode &&
                    (_auditPhase == _AuditPhase.showingBefore ||
                        _auditPhase == _AuditPhase.showingAfter))
                  _stimulusCard(_auditStimulus, depth: _auditRoundIndex + 1),
                if (!_isAuditMode &&
                    round != null &&
                    _engine.state == RunState.question)
                  _QuestionPrompt(round: round),
                if (_isAuditMode &&
                    (_auditPhase == _AuditPhase.question ||
                        _auditPhase == _AuditPhase.feedback))
                  _AuditPrompt(
                    round: _auditRound!,
                    reveal: _auditPhase == _AuditPhase.feedback,
                  ),
                if (!_isAuditMode &&
                    round != null &&
                    _engine.state == RunState.feedback)
                  AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      final pulse =
                          math.sin(_pulseController.value * math.pi);
                      return Transform.scale(
                        scale: 1 + 0.06 * pulse,
                        child: child,
                      );
                    },
                    child: _stimulusCard(round.stimuli[_stimulusIndex],
                        depth: round.depth),
                  ),
                if (_isAuditMode && _auditPhase == _AuditPhase.feedback)
                  AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      final pulse =
                          math.sin(_pulseController.value * math.pi);
                      return Transform.scale(
                        scale: 1 + 0.06 * pulse,
                        child: child,
                      );
                    },
                    child: _stimulusCard(_auditStimulus,
                        depth: _auditRoundIndex + 1),
                  ),
                const SizedBox(height: AppSpacing.s24),
                // Timer caption (visual only; the engine owns timing).
                if (round != null)
                  Text(
                    [
                      if (_engine.state == RunState.showing)
                        'MEMORIZE · ${round.memorizeSeconds.toStringAsFixed(2)}s'
                      else if (_bufferedChoice != null)
                        'ANSWER BUFFERED'
                      else
                        'ANSWER',
                      if (_engine.streak > 0) 'STREAK ×${_engine.streak}',
                      if (heat > 0) 'HEAT ${'▲' * heat}',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: heat == 0 ? null : heatColor,
                        ),
                  ),
                if (_isAuditMode)
                  Text(
                    [
                      switch (_auditPhase) {
                        _AuditPhase.showingBefore => 'MEMORIZE',
                        _AuditPhase.showingAfter => 'COMPARE',
                        _AuditPhase.question => 'ANSWER',
                        _AuditPhase.feedback =>
                          _auditOutcomeCorrect ? 'CORRECT' : 'MISSED',
                      },
                      if (_auditStreak > 0) 'STREAK ×$_auditStreak',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                if (_decoyCue != null)
                  Text(
                    _decoyCue!,
                    style: TextStyle(
                      color: AppColors.gold,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.4,
                    ),
                  ),
                const SizedBox(height: AppSpacing.s16),
                if (!_isAuditMode &&
                    round != null &&
                    (_engine.state == RunState.question ||
                        _engine.state == RunState.feedback))
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
                    child: _ChoiceGrid(
                      round: round,
                      selected: _selectedChoice,
                      enabled: _engine.state == RunState.question,
                      bufferTaps: _engine.state == RunState.feedback,
                      onPick: _handlePick,
                    ),
                  ),
                if (_isAuditMode &&
                    (_auditPhase == _AuditPhase.question ||
                        _auditPhase == _AuditPhase.feedback))
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
                    child: _AuditChoiceGrid(
                      round: _auditRound!,
                      selectedIndex: _auditSelectedIndex,
                      enabled: _auditPhase == _AuditPhase.question,
                      revealed: _auditPhase == _AuditPhase.feedback,
                      onPick: _handleAuditPick,
                    ),
                  ),
                const SizedBox(height: AppSpacing.s24),
              ],
            ),
          ),
        ),
      ),
    ),
          ),
          if (_bannerText != null)
            Positioned(
              top: 92,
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
  final void Function(int) onPick;

  const _ChoiceGrid({
    required this.round,
    required this.selected,
    required this.enabled,
    this.bufferTaps = false,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final columns = round.choices.length == 6 ? 3 : 2;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: 1.6,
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

/// Audit/Delta answer grid: one button per attribute. Mirrors
/// _ChoiceGrid's feedback colouring and semantics wording.
class _AuditChoiceGrid extends StatelessWidget {
  final AuditDeltaRound round;
  final int? selectedIndex;
  final bool enabled;
  final bool revealed;
  final void Function(Attribute) onPick;

  const _AuditChoiceGrid({
    required this.round,
    required this.selectedIndex,
    required this.enabled,
    required this.revealed,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: AppSpacing.s8,
        crossAxisSpacing: AppSpacing.s8,
        childAspectRatio: 1.4,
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
