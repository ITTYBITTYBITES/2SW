// PR-F regressions: Persistence Serialization, Atomic Writes & Zero-Answer
// Daily-Double Hygiene.
//
// Covers:
//  - H-07: AppController serializes concurrent `_save()` and metadata writes
//          via FIFO `_writeQueue` so overlapping mutations never interleave,
//          never clobber newer state with older snapshots, and never poison
//          the queue after a transient write failure.
//  - AtomicFileStorageService: temp-file flush + `.bak` rotation, no `.tmp`
//    residue, corrupt/truncated primary recovers last-good `.bak` instead of
//    wiping progress, and double-corrupt falls back safely to default state.
//  - SerializedStorageService: FIFO serialization & `.bak` recovery for
//    key-value backends (web localStorage / memory).
//  - Deferred PR-A edge case: immediate zero-answer `← EXIT` refunds an
//    unused `dailyDoubleNextRun`, whereas exiting after >= 1 answer keeps it
//    consumed so it cannot be farmed.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/core/storage_service.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/services/storage_service.dart';
import 'package:second_witness/state/app_controller.dart';

class _ControlledStorage implements StorageService {
  final Map<String, String> data = {};
  final List<String> writeLog = [];
  int activeWrites = 0;
  int maxConcurrentWrites = 0;
  Completer<void>? gateFirstWrite;
  bool failNextWrite = false;

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    activeWrites++;
    if (activeWrites > maxConcurrentWrites) {
      maxConcurrentWrites = activeWrites;
    }
    try {
      final gate = gateFirstWrite;
      if (gate != null && !gate.isCompleted) {
        gateFirstWrite = null;
        await gate.future;
      }
      if (failNextWrite) {
        failNextWrite = false;
        throw const FileSystemException('simulated disk full');
      }
      data[key] = value;
      writeLog.add(key);
    } finally {
      activeWrites--;
    }
  }
}

AppController _testController({
  GameState state = const GameState(),
  StorageService? storage,
}) {
  final controller = AppController()
    ..testState = state
    ..adGateway = NoOpAdGateway()
    ..leaderboardGateway = NoOpLeaderboardGateway();
  if (storage != null) {
    controller.testStorage = storage;
  }
  return controller;
}

Future<void> _setSurface(WidgetTester tester,
    [Size size = const Size(420, 950)]) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int maxSteps = 80,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsWidgets, reason: 'timed out waiting for $finder');
}

String _questionPrompt(Round round) {
  final label = switch (round.questionAttribute) {
    Attribute.color => 'COLOUR',
    Attribute.shape => 'SHAPE',
    Attribute.direction => 'DIRECTION',
  };
  return 'WHAT $label WAS THE CARD?';
}

void main() {
  group('H-07: AppController save serialization & error resilience', () {
    test(
        'concurrent saves never overlap and newer state is never clobbered by earlier writes',
        () async {
      final gate = Completer<void>();
      final storage = _ControlledStorage()..gateFirstWrite = gate;
      final controller = _testController(
        state: const GameState(xp: 100, hasSeenTraining: false),
        storage: storage,
      );

      // Kick off write #1 (blocked on gate), then immediately mutate & save #2 and #3.
      final f1 = controller.markTrainingSeen();
      final f2 = controller.updateAffinity(Affinity.shape);
      final f3 = controller.updateSettings(
        AppSettings(
          soundFx: controller.state.settings.soundFx,
          music: false,
          sfxVolume: controller.state.settings.sfxVolume,
          musicVolume: controller.state.settings.musicVolume,
          vibration: controller.state.settings.vibration,
        ),
      );

      await Future<void>.delayed(Duration.zero);
      expect(storage.activeWrites, 1);

      gate.complete();
      await Future.wait([f1, f2, f3]);
      await controller.flushPendingSaves();

      // Strictly serialized: never more than 1 concurrent write.
      expect(storage.maxConcurrentWrites, 1);

      // Final persisted snapshot contains ALL three mutations.
      final decoded = await loadGameState(storage);
      expect(decoded.hasSeenTraining, isTrue);
      expect(decoded.affinity, Affinity.shape);
      expect(decoded.settings.music, isFalse);
    });

    test('a transient write failure does not poison subsequent saves',
        () async {
      final storage = _ControlledStorage()..failNextWrite = true;
      final controller = _testController(
        state: const GameState(xp: 200),
        storage: storage,
      );

      // First save fails internally (caught & logged, never throws).
      await controller.markTrainingSeen();
      expect(storage.data[gameStateKey], isNull);

      // Next save succeeds and persists both mutations cleanly.
      await controller.updateAffinity(Affinity.direction);
      await controller.flushPendingSaves();

      final decoded = await loadGameState(storage);
      expect(decoded.hasSeenTraining, isTrue);
      expect(decoded.affinity, Affinity.direction);
    });
  });

  group('AtomicFileStorageService: atomic writes & corrupt-read recovery', () {
    test('rotates .bak cleanly, leaves no .tmp residue, and recovers corrupt primary',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('sw_pr_f_atomic_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final storage = AtomicFileStorageService(tempDir.path);
      const s1 = GameState(xp: 500, bestDepth: 12, callsign: 'WITNESS_1');
      const s2 = GameState(xp: 900, bestDepth: 18, callsign: 'WITNESS_2');

      await storage.write(gameStateKey, s1.encode());
      await storage.write(gameStateKey, s2.encode());
      await storage.flush();

      // No leftover temp files.
      expect(await File('${tempDir.path}/$gameStateKey.tmp').exists(), isFalse);
      expect(
        await File('${tempDir.path}/$gameStateKey.bak.tmp').exists(),
        isFalse,
      );
      // Primary holds S2; backup holds S1.
      final live = await loadGameState(storage);
      expect(live.xp, 900);
      expect(live.bestDepth, 18);
      expect(await File('${tempDir.path}/$gameStateKey.bak').exists(), isTrue);

      // Simulate truncated / corrupt primary file on disk.
      await File('${tempDir.path}/$gameStateKey').writeAsString('{"xp": 999');

      // Read must recover last-good S1 from .bak instead of wiping progress!
      final recovered = await loadGameState(storage);
      expect(recovered.xp, 500);
      expect(recovered.bestDepth, 12);
      expect(recovered.callsign, 'WITNESS_1');

      // Corrupt BOTH primary and backup -> safe fallback to fresh GameState.
      await File('${tempDir.path}/$gameStateKey').writeAsString('{broken');
      await File('${tempDir.path}/$gameStateKey.bak').writeAsString('{broken');
      final fresh = await loadGameState(storage);
      expect(fresh.xp, 0);
      expect(fresh.bestDepth, 0);
    });

    test('concurrent file writes serialize in order with no corruption',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('sw_pr_f_fifo_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final storage = AtomicFileStorageService(tempDir.path);
      final futures = <Future<void>>[];
      for (var i = 1; i <= 10; i++) {
        futures.add(
          storage.write(
            gameStateKey,
            GameState(xp: i * 100, bestDepth: i).encode(),
          ),
        );
      }
      await Future.wait(futures);
      await storage.flush();

      final loaded = await loadGameState(storage);
      expect(loaded.xp, 1000);
      expect(loaded.bestDepth, 10);
      expect(await File('${tempDir.path}/$gameStateKey.tmp').exists(), isFalse);
    });
  });

  group('SerializedStorageService: key-value backup recovery', () {
    test('recovers last-good GameState from .bak key when primary is corrupt',
        () async {
      final raw = MemoryStorageService();
      final storage = SerializedStorageService(raw);
      const s1 = GameState(xp: 350, bestDepth: 9);
      const s2 = GameState(xp: 700, bestDepth: 14);

      await storage.write(gameStateKey, s1.encode());
      await storage.write(gameStateKey, s2.encode());
      await storage.flush();

      // Corrupt primary directly in backing store.
      await raw.write(gameStateKey, 'truncated{');
      final recovered = await loadGameState(storage);
      expect(recovered.xp, 350);
      expect(recovered.bestDepth, 9);
    });
  });

  group('PR-F hygiene: dailyDoubleNextRun vs zero-answer EXIT', () {
    testWidgets(
        'immediate zero-answer EXIT refunds unused dailyDoubleNextRun and persists it',
        (tester) async {
      await _setSurface(tester);
      final storage = SerializedStorageService(MemoryStorageService());
      final controller = _testController(
        state: const GameState(dailyDoubleNextRun: true),
        storage: storage,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RunScreen(
                      controller: controller,
                      isCaseRun: false,
                      runRandomSeed: 101,
                    ),
                  ),
                ),
                child: const Text('LAUNCH'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('LAUNCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Consumed on run start while in progress.
      expect(controller.state.dailyDoubleNextRun, isFalse);

      // Immediate EXIT with 0 answers -> dailyDoubleNextRun restored!
      await tester.tap(find.text('← EXIT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await controller.flushPendingSaves();

      expect(controller.state.dailyDoubleNextRun, isTrue);
      final persisted = await loadGameState(storage);
      expect(persisted.dailyDoubleNextRun, isTrue);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'exiting after answering >= 1 card keeps dailyDoubleNextRun consumed (no farming)',
        (tester) async {
      await _setSurface(tester, const Size(480, 950));
      const seed = 20251229;
      final storage = SerializedStorageService(MemoryStorageService());
      final controller = _testController(
        state: const GameState(dailyDoubleNextRun: true, bestDepth: 50),
        storage: storage,
      );
      final mirror = RunEngine(
        rng: math.Random(seed),
        startingShields: controller.state.shieldCount,
        xpMultiplier: 2,
        rankSpeedOffset: controller.state.speedOffset,
      );
      final round1 = mirror.start();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RunScreen(
                      controller: controller,
                      isCaseRun: false,
                      runRandomSeed: seed,
                    ),
                  ),
                ),
                child: const Text('LAUNCH'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('LAUNCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Answer 1 card cleanly.
      await _pumpUntil(tester, find.text(_questionPrompt(round1)));
      final answer = find.text(round1.choices[round1.correctIndex].value);
      await tester.ensureVisible(answer);
      await tester.tap(answer);
      await tester.pump();

      // Exit after 1 answer -> opens debrief and keeps dailyDoubleNextRun false.
      await tester.tap(find.text('← EXIT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await controller.flushPendingSaves();

      expect(controller.state.dailyDoubleNextRun, isFalse);
      final persisted = await loadGameState(storage);
      expect(persisted.dailyDoubleNextRun, isFalse);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
