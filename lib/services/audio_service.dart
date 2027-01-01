// Phase 3 + seamless-loop polish: Live Audio Gateway (AudioPlayers).
// BGM bed lives on a DEDICATED looping player (mediaPlayer, native
// ReleaseMode.loop) completely separate from the one-shot SFX pool
// (lowLatency voices). The looping source is loaded once and then
// pause()/resume()'d across run transitions — never stopped, rebuilt,
// or re-decoded between runs — so the loop continues seamlessly.
// updateSettings() only adjusts volumes on the live players.
// 440Hz procedural tone is strictly restricted to manual debug invocation only.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import '../core/audio_service.dart';
import '../core/game_state.dart';

Uint8List generate440HzWav({double durationSeconds = 0.5, int sampleRate = 44100}) {
  final numSamples = (durationSeconds * sampleRate).round();
  final dataSize = numSamples * 2; // 16-bit mono
  final fileSize = 36 + dataSize;
  final bytes = Uint8List(44 + dataSize);
  final bd = ByteData.sublistView(bytes);

  // RIFF header
  bd.setUint8(0, 0x52); bd.setUint8(1, 0x49); bd.setUint8(2, 0x46); bd.setUint8(3, 0x46); // 'RIFF'
  bd.setUint32(4, fileSize, Endian.little);
  bd.setUint8(8, 0x57); bd.setUint8(9, 0x41); bd.setUint8(10, 0x56); bd.setUint8(11, 0x45); // 'WAVE'

  // fmt chunk
  bd.setUint8(12, 0x66); bd.setUint8(13, 0x6d); bd.setUint8(14, 0x74); bd.setUint8(15, 0x20); // 'fmt '
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, 1, Endian.little); // Mono
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);

  // data chunk
  bd.setUint8(36, 0x64); bd.setUint8(37, 0x61); bd.setUint8(38, 0x74); bd.setUint8(39, 0x61); // 'data'
  bd.setUint32(40, dataSize, Endian.little);

  // 440Hz sine wave
  const double frequency = 440.0;
  for (var i = 0; i < numSamples; i++) {
    final double t = i / sampleRate;
    final double sample = math.sin(2 * math.pi * frequency * t);
    final int pcm = (sample * 28000).round().clamp(-32768, 32767);
    bd.setInt16(44 + i * 2, pcm, Endian.little);
  }

  return bytes;
}

class LiveAudioGateway with WidgetsBindingObserver implements AudioGateway {
  AppSettings _settings = const AppSettings();
  final int _currentSlot = 0; // fixed slot 0: seamless loop, never rotates
  bool _isPlayingBgm = false;
  bool _isInActiveRun = false;
  bool _bgmDuckedForAd = false;
  bool _disposed = false;

  /// Track currently loaded on the dedicated BGM player (its native
  /// loop is continuous; run transitions pause/resume this source).
  String? _loadedBgmTrack;

  /// Brief fade used ONLY on run start/stop transitions (120ms) to mask
  /// any encoder-padding seam the native loop may expose. The loop
  /// itself is never restarted to achieve this.
  static const Duration _loopCrossfade = Duration(milliseconds: 120);

  AudioPlayer? _bgmPlayerPrimary;
  AudioPlayer? _testSynthPlayer;
  Timer? _fadeTimer;

  final List<AudioPlayer> _sfxPool = [];

  /// F2: SFX pool voice indices currently reserved by an in-flight
  /// cue. _playSfxOnVoice/_playPitchedCue await asset resolution
  /// before the voice starts sounding, so player.state alone cannot
  /// stop two rapid cues claiming the same voice — the reservation
  /// is taken synchronously in _claimSfxVoice() and released when
  /// the cue attempt finishes.
  final Set<int> _reservedVoices = {};

  /// F2: SFX voice indices whose playback rate was pitched away
  /// from 1.0 by playStreakChime. Ordinary cues restore 1.0 before
  /// playing on such a voice (see _playSfxOnVoice) — no timer-based
  /// rate restore, which could fire mid-cue or after disposal.
  final Set<int> _pitchedVoiceIndices = {};

  // All stream subscriptions, cancelled in dispose().
  StreamSubscription<String>? _globalLogSub;
  StreamSubscription<String>? _bgmLogSub;
  StreamSubscription<PlayerState>? _bgmStateSub;
  final List<StreamSubscription<String>> _voiceLogSubs = [];
  final List<StreamSubscription<PlayerState>> _voiceStateSubs = [];

  static const int _maxSfxVoices = 4;
  final Map<AudioCue, DateTime> _lastCueTimes = {};
  final Map<AudioCue, String> _resolvedSfxPaths = {};
  final Map<String, String> _cachedTempFiles = {};
  static const Duration _sfxRateFloor = Duration(milliseconds: 80);

  // Canonical 6-track corridor playlist order
  static const List<String> _bgmTracks = [
    'audio/bgm/gameplay_01_observing.ogg',
    'audio/bgm/gameplay_02_transmission.ogg',
    'audio/bgm/gameplay_03_observing.ogg',
    'audio/bgm/gameplay_04_transmission.ogg',
    'audio/bgm/gameplay_05_observing.ogg',
    'audio/bgm/gameplay_06_transmission.ogg',
  ];

  // Isolated audio contexts: BGM holds focus; SFX never steals BGM focus.
  static final AudioContext _bgmAudioContext = AudioContext(
    android: const AudioContextAndroid(
      isSpeakerphoneOn: true,
      stayAwake: true,
      contentType: AndroidContentType.music,
      usageType: AndroidUsageType.game,
      audioFocus: AndroidAudioFocus.gain,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
      options: const {AVAudioSessionOptions.mixWithOthers},
    ),
  );

  static final AudioContext _sfxAudioContext = AudioContext(
    android: const AudioContextAndroid(
      isSpeakerphoneOn: true,
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.game,
      audioFocus: AndroidAudioFocus.none,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
      options: const {AVAudioSessionOptions.mixWithOthers},
    ),
  );

  LiveAudioGateway() {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  Future<void> initialize() async {
    if (_disposed) return;
    await AudioPlayer.global.setAudioContext(_bgmAudioContext);

    _globalLogSub = AudioPlayer.global.onLog.listen((log) {
      debugPrint('[AudioPlayer Global Log] $log');
    });

    _bgmPlayerPrimary = AudioPlayer(playerId: 'bgm_primary');
    await _bgmPlayerPrimary!.setAudioContext(_bgmAudioContext);
    await _bgmPlayerPrimary!.setPlayerMode(PlayerMode.mediaPlayer);
    // Native gapless looping: the player loops the loaded source
    // itself — we never restart playback from completion callbacks.
    await _bgmPlayerPrimary!.setReleaseMode(ReleaseMode.loop);
    _bgmLogSub = _bgmPlayerPrimary!.onLog.listen((log) {
      debugPrint('[BGM Primary Log] $log');
    });
    _bgmStateSub = _bgmPlayerPrimary!.onPlayerStateChanged.listen((state) async {
      Duration? dur;
      try {
        dur = await _bgmPlayerPrimary?.getDuration();
      } catch (e) {
        debugPrint('[BGM Primary Duration Error] $e');
      }
      debugPrint(
        '[BGM Primary State] $state | volume: ${_bgmPlayerPrimary?.volume} | duration: $dur',
      );
    });

    for (var i = 0; i < _maxSfxVoices; i++) {
      final p = AudioPlayer(playerId: 'sfx_voice_$i');
      await p.setAudioContext(_sfxAudioContext);
      await p.setPlayerMode(PlayerMode.lowLatency);
      await p.setReleaseMode(ReleaseMode.stop);
      _voiceLogSubs.add(p.onLog.listen((log) {
        debugPrint('[SFX Voice $i Log] $log');
      }));
      _voiceStateSubs.add(p.onPlayerStateChanged.listen((state) {
        debugPrint('[SFX Voice $i State] $state | volume: ${p.volume}');
      }));
      _sfxPool.add(p);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _isPlayingBgm = false;
    _isInActiveRun = false;
    _reservedVoices.clear();
    _pitchedVoiceIndices.clear();
    _fadeTimer?.cancel();
    _fadeTimer = null;
    await _globalLogSub?.cancel();
    _globalLogSub = null;
    await _bgmLogSub?.cancel();
    _bgmLogSub = null;
    await _bgmStateSub?.cancel();
    _bgmStateSub = null;
    for (final sub in _voiceLogSubs) {
      await sub.cancel();
    }
    _voiceLogSubs.clear();
    for (final sub in _voiceStateSubs) {
      await sub.cancel();
    }
    _voiceStateSubs.clear();
    WidgetsBinding.instance.removeObserver(this);
    await _bgmPlayerPrimary?.dispose();
    _bgmPlayerPrimary = null;
    for (final p in _sfxPool) {
      await p.dispose();
    }
    _sfxPool.clear();
    await _testSynthPlayer?.dispose();
    _testSynthPlayer = null;
  }

  /// Explicit manual debug control ONLY. Never called from BGM/SFX playback paths.
  Future<void> playProcedural440HzTest() async {
    if (_disposed) return;
    debugPrint('[AudioTest] Manual procedural 440Hz PCM WAV tone requested...');
    try {
      final pcmBytes = generate440HzWav();
      _testSynthPlayer ??= AudioPlayer(playerId: 'debug_synth_440hz');
      await _testSynthPlayer!.setAudioContext(_sfxAudioContext);
      await _testSynthPlayer!.setPlayerMode(PlayerMode.mediaPlayer);
      await _testSynthPlayer!.setVolume(1.0);
      await _testSynthPlayer!.play(BytesSource(pcmBytes));
      final dur = await _testSynthPlayer!.getDuration();
      debugPrint(
        '[AudioTest] 440Hz tone started. State: ${_testSynthPlayer!.state}, duration: $dur',
      );
    } catch (e, st) {
      debugPrint('[AudioTest Error] Failed to play 440Hz tone: $e\n$st');
    }
  }

  Future<String?> _resolveSfxAsset(AudioCue cue) async {
    final cached = _resolvedSfxPaths[cue];
    if (cached != null) return cached;
    final candidates = [
      'audio/sfx/${cue.name}.ogg',
      'audio/sfx/${cue.name}.wav',
    ];
    for (final path in candidates) {
      try {
        await rootBundle.load('assets/$path');
        _resolvedSfxPaths[cue] = path;
        debugPrint('[AudioDecode SFX] Resolved ${cue.name} -> assets/$path');
        return path;
      } catch (_) {
        // Try next candidate extension.
      }
    }
    debugPrint('[AudioDecode SFX] No asset found for cue ${cue.name} (tried $candidates)');
    return null;
  }

  Future<bool> _playAssetBytes(
    AudioPlayer player,
    String assetPath,
    double volume, {
    required String channel,
    required bool supportsDuration,
  }) async {
    if (_disposed) return false;
    final fullAssetKey = 'assets/$assetPath';
    Uint8List? bytes;

    try {
      final byteData = await rootBundle.load(fullAssetKey);
      bytes = byteData.buffer.asUint8List();

      debugPrint(
        '[AudioDecode $channel] BytesSource attempt: $fullAssetKey (${bytes.length} bytes)',
      );
      await player.setVolume(volume);
      await player.play(BytesSource(bytes));
      Duration? dur;
      if (supportsDuration) {
        try {
          dur = await player.getDuration();
        } catch (durErr) {
          debugPrint('[AudioDecode $channel] getDuration skipped: $durErr');
        }
      }
      debugPrint(
        '[AudioDecode $channel] BytesSource OK: $fullAssetKey (${bytes.length} bytes${dur == null ? '' : ', duration: $dur'})',
      );
      return true;
    } catch (e, st) {
      debugPrint(
        '[AudioDecode $channel] BytesSource FAILED: $fullAssetKey\nError: $e\nStacktrace:\n$st',
      );
    }

    try {
      String? filePath = _cachedTempFiles[assetPath];
      if (filePath == null || !await File(filePath).exists()) {
        final tempDir = await getTemporaryDirectory();
        final fileName = assetPath.replaceAll('/', '_');
        final file = File('${tempDir.path}/$fileName');
        bytes ??= (await rootBundle.load(fullAssetKey)).buffer.asUint8List();
        await file.writeAsBytes(bytes, flush: true);
        filePath = file.path;
        _cachedTempFiles[assetPath] = filePath;
      }

      debugPrint(
        '[AudioDecode $channel] DeviceFileSource attempt: $filePath (${bytes?.length ?? 'cached'} bytes)',
      );
      await player.setVolume(volume);
      await player.play(DeviceFileSource(filePath));
      Duration? dur;
      if (supportsDuration) {
        try {
          dur = await player.getDuration();
        } catch (durErr) {
          debugPrint('[AudioDecode $channel] getDuration skipped: $durErr');
        }
      }
      debugPrint(
        '[AudioDecode $channel] DeviceFileSource OK: $filePath (asset: $fullAssetKey${dur == null ? '' : ', duration: $dur'})',
      );
      return true;
    } catch (fileErr, fileSt) {
      debugPrint(
        '[AudioDecode $channel] DeviceFileSource FAILED: $fullAssetKey\nError: $fileErr\nStacktrace:\n$fileSt',
      );
      return false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_isPlayingBgm) {
        _bgmPlayerPrimary?.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (!_bgmDuckedForAd &&
          _isInActiveRun &&
          _settings.music &&
          _settings.musicVolume > 0.0001) {
        if (_isPlayingBgm) {
          _bgmPlayerPrimary?.resume();
        } else {
          startGameplayBgm();
        }
      }
    }
  }

  @override
  void updateSettings(AppSettings settings) {
    _settings = settings;
    _syncVolumes();
  }

  void _syncVolumes() {
    final effectiveMusicVol =
        (_settings.music && _settings.musicVolume > 0.0001) ? _settings.musicVolume : 0.0;
    _bgmPlayerPrimary?.setVolume(effectiveMusicVol);

    final effectiveSfxVol =
        (_settings.soundFx && _settings.sfxVolume > 0.0001) ? _settings.sfxVolume : 0.0;
    for (final voice in _sfxPool) {
      voice.setVolume(effectiveSfxVol);
      if (effectiveSfxVol == 0.0 && voice.state == PlayerState.playing) {
        voice.stop();
      }
    }
  }

  @override
  void startGameplayBgm() {
    if (_disposed) return;
    _isInActiveRun = true;
    if (!_settings.music || _settings.musicVolume <= 0.0001) return;

    final player = _bgmPlayerPrimary;
    if (player == null) {
      debugPrint('[AudioGateway BGM] ERROR: _bgmPlayerPrimary is null (not initialized)');
      return;
    }

    // Already looping (e.g. re-entering a run, or settings toggled):
    // just re-sync volume on the live player — never restart/rebuild.
    if (_isPlayingBgm && player.state == PlayerState.playing) {
      _syncVolumes();
      return;
    }

    _fadeTimer?.cancel();
    final effectiveVol = _settings.musicVolume;

    // Same source still loaded from a previous run: resume() keeps the
    // native loop continuous with no re-decode gap.
    if (_loadedBgmTrack != null &&
        _loadedBgmTrack == _bgmTracks[_currentSlot]) {
      _isPlayingBgm = true;
      unawaited(_resumeBgmInternal(player, effectiveVol));
      return;
    }

    // First load only: decode+play once, with ReleaseMode.loop set so
    // the player loops natively from here on.
    _isPlayingBgm = true;
    final trackPath = _bgmTracks[_currentSlot];
    debugPrint(
      '[AudioGateway BGM] Loading Slot ${_currentSlot + 1} ($trackPath) at vol $effectiveVol (native loop)',
    );
    unawaited(_startBgmInternal(player, trackPath, effectiveVol));
  }

  Future<void> _startBgmInternal(
    AudioPlayer player,
    String trackPath,
    double effectiveVol,
  ) async {
    // Fire-and-forget from startBgm/crossfade: an audio plugin exception
    // must degrade to silence, not surface as an unhandled async error.
    try {
      // Idempotent: re-asserting the release mode is not a teardown.
      await player.setReleaseMode(ReleaseMode.loop);
      await player.setVolume(0.0);
      final ok = await _playAssetBytes(
        player,
        trackPath,
        0.0,
        channel: 'BGM',
        supportsDuration: true,
      );
      if (!ok) {
        _isPlayingBgm = false;
        _loadedBgmTrack = null;
        debugPrint(
          '[AudioGateway BGM] Aborted fade-in for $trackPath (decode/play failed; no 440Hz fallback)',
        );
        return;
      }
      _loadedBgmTrack = trackPath;
      if (!_isPlayingBgm || _disposed) {
        await player.pause();
        return;
      }
      _fadeBgmVolume(player, from: 0.0, to: effectiveVol);
    } catch (e, st) {
      _isPlayingBgm = false;
      debugPrint('[AudioGateway BGM] Start failed for $trackPath: $e\n$st');
    }
  }

  /// Resume the already-loaded looping source with the brief 120ms
  /// transition fade (no re-decode, no restart from position zero).
  Future<void> _resumeBgmInternal(
    AudioPlayer player,
    double effectiveVol,
  ) async {
    try {
      await player.setReleaseMode(ReleaseMode.loop);
      if (player.state != PlayerState.playing) {
        await player.resume();
      }
      if (!_isPlayingBgm || _disposed) {
        await player.pause();
        return;
      }
      final currentVol = player.volume;
      if ((currentVol - effectiveVol).abs() > 0.01) {
        _fadeBgmVolume(player, from: currentVol, to: effectiveVol);
      } else {
        await player.setVolume(effectiveVol);
      }
    } catch (e, st) {
      _isPlayingBgm = false;
      debugPrint('[AudioGateway BGM] Resume failed: $e\n$st');
    }
  }

  /// Shared short transition fade for start/resume/stop. Deliberately
  /// NOT used at the loop point — native ReleaseMode.loop owns that.
  void _fadeBgmVolume(
    AudioPlayer player, {
    required double from,
    required double to,
    VoidCallback? onDone,
  }) {
    _fadeTimer?.cancel();
    const steps = 4;
    final stepDuration = Duration(
      milliseconds: (_loopCrossfade.inMilliseconds / steps).round(),
    );
    var step = 0;
    _fadeTimer = Timer.periodic(stepDuration, (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      step++;
      final vol = from + (to - from) * (step / steps);
      player.setVolume(vol.clamp(0.0, 1.0));
      if (step >= steps) {
        timer.cancel();
        if (!_disposed && !_isInActiveRun && !_isPlayingBgm) {
          onDone?.call();
        }
      }
    });
  }

  /// Pause the BGM bed while a fullscreen ad (interstitial or
  /// rewarded) is on screen. No-op when nothing is sounding; the
  /// logical _isPlayingBgm/_isInActiveRun state is left untouched
  /// so stop/resume transitions behave exactly as before.
  Future<void> duckBgmForAd() async {
    if (_disposed || _bgmDuckedForAd) return;
    final player = _bgmPlayerPrimary;
    if (player == null || player.state != PlayerState.playing) return;
    _bgmDuckedForAd = true;
    await player.pause();
    debugPrint('[AudioGateway BGM] ducked for ad');
  }

  /// Resume the BGM bed ducked by duckBgmForAd(), if still in an
  /// active, music-enabled run.
  Future<void> restoreBgmAfterAd() async {
    if (_disposed || !_bgmDuckedForAd) return;
    _bgmDuckedForAd = false;
    if (!_isInActiveRun || !_settings.music || _settings.musicVolume <= 0.0001) {
      return;
    }
    await _bgmPlayerPrimary?.resume();
    debugPrint('[AudioGateway BGM] resumed after ad');
  }

  @override
  void stopGameplayBgm() {
    _isInActiveRun = false;
    if (!_isPlayingBgm) return;
    _isPlayingBgm = false;

    // Transition only: brief fade, then PAUSE (not stop). The loaded
    // looping source, its position and ReleaseMode.loop all survive
    // into the next run, which resume()s it seamlessly. The track no
    // longer rotates per run — continuity beats rotation here.
    debugPrint('[AudioGateway BGM] Run transition: 120ms fade + pause (loop source preserved)');
    final player = _bgmPlayerPrimary;
    if (player == null) return;
    _fadeBgmVolume(
      player,
      // Fade from the player's ACTUAL volume (0 when music is muted in
      // settings) so a muted bed never blips audible during fade-out.
      from: player.volume,
      to: 0.0,
      onDone: () {
        if (!_disposed && !_isInActiveRun && !_isPlayingBgm) {
          unawaited(player.pause());
        }
      },
    );
  }

  @override
  void playSfx(AudioCue cue) {
    if (_disposed || !_settings.soundFx || _settings.sfxVolume <= 0.0001) return;

    final now = DateTime.now();
    final lastTime = _lastCueTimes[cue];
    if (lastTime != null && now.difference(lastTime) < _sfxRateFloor) {
      return;
    }
    _lastCueTimes[cue] = now;

    if (_sfxPool.isEmpty) {
      debugPrint('[AudioGateway SFX] ERROR: _sfxPool is empty (not initialized)');
      return;
    }

    final voiceIndex = _claimSfxVoice();
    if (voiceIndex == null) {
      debugPrint('[AudioGateway SFX] All $_maxSfxVoices voices busy; dropped cue: ${cue.name}');
      return;
    }
    unawaited(
      _playSfxOnVoice(voiceIndex, _sfxPool[voiceIndex], cue, _settings.sfxVolume),
    );
  }

  /// F2: atomically claim a free SFX voice. Runs synchronously
  /// (no await between the state check and the reservation), so
  /// back-to-back cues can never both claim the same voice while
  /// the first is still awaiting asset resolution.
  int? _claimSfxVoice() {
    for (var i = 0; i < _sfxPool.length; i++) {
      if (_reservedVoices.contains(i)) continue;
      if (_sfxPool[i].state == PlayerState.playing) continue;
      _reservedVoices.add(i);
      return i;
    }
    return null;
  }

  Future<void> _playSfxOnVoice(
    int voiceIndex,
    AudioPlayer player,
    AudioCue cue,
    double volume,
  ) async {
    try {
      // F2: a voice previously pitched by playStreakChime gets its
      // unity rate back BEFORE this ordinary cue plays on it.
      if (_pitchedVoiceIndices.contains(voiceIndex)) {
        _pitchedVoiceIndices.remove(voiceIndex);
        try {
          await player.setPlaybackRate(1.0);
        } catch (e) {
          debugPrint('[AudioGateway SFX] Voice $voiceIndex rate restore unavailable: $e');
        }
      }
      if (_disposed) return;
      final sfxPath = await _resolveSfxAsset(cue);
      if (sfxPath == null || _disposed) return;
      debugPrint(
        '[AudioGateway SFX] Voice $voiceIndex playing cue: ${cue.name} ($sfxPath) at vol $volume',
      );
      final ok = await _playAssetBytes(
        player,
        sfxPath,
        volume,
        channel: 'SFX[$voiceIndex:${cue.name}]',
        supportsDuration: false,
      );
      if (!ok) {
        debugPrint(
          '[AudioGateway SFX] Voice $voiceIndex failed for $sfxPath (no 440Hz fallback)',
        );
      }
    } finally {
      _reservedVoices.remove(voiceIndex);
    }
  }

  /// Pitch-tiered streak chime (streak 6 / 10 / 15+), played on the
  /// SEPARATE SFX pool at an ascending playback rate per tier. The
  /// BGM bed is never paused, stopped, or restarted by this. The
  /// claimed voice is remembered in _pitchedVoiceIndices and gets
  /// its 1.0 rate restored before its next ordinary cue (F2).
  void playStreakChime(int tier) {
    if (_disposed || !_settings.soundFx || _settings.sfxVolume <= 0.0001) {
      return;
    }
    final clampedTier = tier.clamp(1, 3);
    const rates = [1.0, 1.12, 1.25, 1.38];
    final cue = switch (clampedTier) {
      1 => AudioCue.correct,
      2 => AudioCue.gift,
      _ => AudioCue.caseCleared,
    };
    final volume = (_settings.sfxVolume * (1.0 + clampedTier * 0.08))
        .clamp(0.0, 1.0);
    _lastCueTimes[cue] = DateTime.now();
    final voiceIndex = _claimSfxVoice();
    if (voiceIndex == null) {
      debugPrint('[AudioGateway Streak] all SFX voices busy; chime dropped');
      return;
    }
    unawaited(
      _playPitchedCue(
        voiceIndex,
        _sfxPool[voiceIndex],
        cue,
        rates[clampedTier],
        volume,
      ),
    );
    debugPrint(
      '[AudioGateway Streak] tier=$clampedTier cue=${cue.name} rate=${rates[clampedTier]}',
    );
  }

  Future<void> _playPitchedCue(
    int voiceIndex,
    AudioPlayer player,
    AudioCue cue,
    double rate,
    double volume,
  ) async {
    try {
      final sfxPath = await _resolveSfxAsset(cue);
      if (sfxPath == null) return;
      // F2: remember this voice as pitched. Its 1.0 rate is restored
      // by the next ordinary cue on it (see _playSfxOnVoice) — no
      // timer racing the cue or outliving dispose().
      _pitchedVoiceIndices.add(voiceIndex);
      try {
        await player.setPlaybackRate(rate);
      } catch (e) {
        debugPrint('[AudioGateway Streak] setPlaybackRate unavailable: $e');
      }
      final ok = await _playAssetBytes(
        player,
        sfxPath,
        volume,
        channel: 'Streak[$voiceIndex:tier]',
        supportsDuration: false,
      );
      if (!ok) {
        debugPrint('[AudioGateway Streak] voice $voiceIndex failed for $sfxPath');
      }
    } finally {
      _reservedVoices.remove(voiceIndex);
    }
  }

  @override
  void vibrate() {
    if (!_settings.vibration) return;
    debugPrint('[Haptic] mediumImpact (enabled=true)');
    unawaited(HapticFeedback.mediumImpact());
  }
}
