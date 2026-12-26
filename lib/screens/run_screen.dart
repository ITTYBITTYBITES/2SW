// Phase 2: Active Run — full-screen takeover (docs/01 §3).
// ZERO banner. ZERO bottom nav. Drives the pure RunEngine; no timers
// or game math live here beyond sequencing its phases.

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/ad_service.dart';
import '../core/audio_service.dart';
import '../core/round_factory.dart';
import '../core/run_engine.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/gift_sheet.dart';
import '../widgets/stimulus_card.dart';
import '../widgets/tunnel_painter.dart';
import 'run_modals.dart';

class RunScreen extends StatefulWidget {
  final AppController controller;
  final bool isCaseRun;

  const RunScreen(
      {super.key, required this.controller, required this.isCaseRun});

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen> {
  // Mutable (not final): RUN AGAIN builds a fresh engine so a newly
  // armed daily-double / changed entitlements apply to the replay.
  late RunEngine _engine;
  int _runMultiplier = 1;
  TunnelState _tunnelState = TunnelState.idle;
  int _stimulusIndex = 0;
  int _runToken = 0;
  int? _selectedChoice;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    widget.controller.audioGateway.startGameplayBgm();
    final config = widget.controller.runConfig(isCaseRun: widget.isCaseRun);
    _runMultiplier = config.multiplier;
    _engine = RunEngine(
      startingShields: config.shields,
      xpMultiplier: config.multiplier,
      rankSpeedOffset: config.speedOffset,
      isCaseRun: config.isCaseRun,
      caseCheck: config.caseCheck,
    );
    _playRound(_engine.start());
  }

  @override
  void dispose() {
    _runToken++;
    widget.controller.audioGateway.stopGameplayBgm();
    super.dispose();
  }

  Future<void> _playRound(Round round) async {
    final token = ++_runToken;
    setState(() {
      _stimulusIndex = 0;
      _selectedChoice = null;
      _tunnelState = TunnelState.memorize;
    });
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
    setState(() => _tunnelState = TunnelState.question);
    // Answer window: timeout counts as wrong.
    await Future<void>.delayed(
        Duration(milliseconds: (round.answerWindowSeconds * 1000).round()));
    if (token != _runToken || !mounted) return;
    if (_engine.state == RunState.question) {
      await _onAnswer(-1); // timeout
    }
  }

  Future<void> _onAnswer(int choiceIndex) async {
    if (_engine.state != RunState.question) return;
    final isTimeout = choiceIndex < 0;
    final outcome =
        isTimeout ? _engine.handleTimeout() : _engine.submitAnswer(choiceIndex);
    widget.controller.audioGateway.playSfx(
      outcome == AnswerOutcome.correct ? AudioCue.correct : AudioCue.wrong,
    );
    if (outcome == AnswerOutcome.correct) {
      widget.controller.triggerHapticLight();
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
    final result = _engine.result();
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
      isCaseRun: widget.isCaseRun,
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
      // Recompute config for the replay: consume a just-armed daily
      // double (set when the finished run cleared the case) and pick
      // up current shields/multiplier instead of reusing stale finals.
      final config =
          widget.controller.runConfig(isCaseRun: widget.isCaseRun);
      _runMultiplier = config.multiplier;
      _engine = RunEngine(
        startingShields: config.shields,
        xpMultiplier: config.multiplier,
        rankSpeedOffset: config.speedOffset,
        isCaseRun: config.isCaseRun,
        caseCheck: config.caseCheck,
      );
      _playRound(_engine.start());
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
    final shown = await widget.controller.adGateway.showInterstitial();
    if (shown) {
      await widget.controller.recordInterstitialShown(now);
    }
  }

  bool _exitConfirming = false;

  Future<void> _onExit() async {
    if (_finishing || _exitConfirming) return;
    // Docs/01 §3: confirm before abandoning a progressed run that has
    // already lost shields.
    if (_engine.depth > 1 && _engine.shieldsLost > 0) {
      _exitConfirming = true;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('ABANDON RUN?'),
          content: Text(
            'You are at depth ${_engine.depth} and have lost '
            '${_engine.shieldsLost} shield${_engine.shieldsLost == 1 ? '' : 's'}. '
            'Exiting ends the run now (stats are banked).',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('STAY'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('ABANDON RUN'),
            ),
          ],
        ),
      );
      _exitConfirming = false;
      if (confirmed != true || !mounted) return;
    }
    _runToken++;
    if (_engine.state != RunState.idle && _engine.state != RunState.over) {
      _engine.exitRun();
      _finishRun();
    } else if (mounted) {
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = opticById(widget.controller.effectiveThemeId);
    final round = _engine.currentRound;
    final depth = round?.depth ?? _engine.depth;
    final speedFactor = (depth / 30).clamp(0.2, 1.0);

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
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
            child: Column(
              children: [
                // HUD: EXIT · DEPTH · DISTRICT · SHIELDS · XP
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.s16, vertical: AppSpacing.s8),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: _onExit,
                        child: const Text('← EXIT'),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              'DEPTH $depth · ${districtForDepth(depth)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            Text(
                              List.generate(_engine.shields, (_) => '♥')
                                      .join(' ') +
                                  List.generate(
                                      (_engine.startingShields -
                                          _engine.shields),
                                      (_) => '♡').join(' '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: AppColors.crimson, fontSize: 16),
                            ),
                          ],
                        ),
                      ),
                      Flexible(
                        child: Text(
                          '+${_engine.xpEarned} XP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                              color: AppColors.gold,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.isCaseRun)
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
                const Spacer(),
                if (round != null && _engine.state == RunState.showing)
                  StimulusCard(stimulus: round.stimuli[_stimulusIndex]),
                if (round != null && _engine.state == RunState.question)
                  _QuestionPrompt(round: round),
                if (round != null && _engine.state == RunState.feedback)
                  StimulusCard(stimulus: round.stimuli[_stimulusIndex]),
                const Spacer(),
                // Timer caption (visual only; the engine owns timing).
                if (round != null)
                  Text(
                    _engine.state == RunState.showing
                        ? 'MEMORIZE · ${round.memorizeSeconds.toStringAsFixed(2)}s'
                        : 'ANSWER',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                const SizedBox(height: AppSpacing.s16),
                if (round != null &&
                    (_engine.state == RunState.question ||
                        _engine.state == RunState.feedback))
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppSpacing.s16),
                    child: _ChoiceGrid(
                      round: round,
                      selected: _selectedChoice,
                      enabled: _engine.state == RunState.question,
                      onPick: _onAnswer,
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

class _ChoiceGrid extends StatelessWidget {
  final Round round;
  final int? selected;
  final bool enabled;
  final void Function(int) onPick;

  const _ChoiceGrid({
    required this.round,
    required this.selected,
    required this.enabled,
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
        return InkWell(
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
        );
      },
    );
  }
}
