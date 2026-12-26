// Phase 1 core: audio / haptics intent only. Pure Dart, no platform calls.
// Phase 3: AudioGateway interface & NoOp default stub.

import 'game_state.dart';

enum AudioCue { click, correct, wrong, breach, caseCleared, gift }

abstract class AudioGateway {
  Future<void> initialize();
  void updateSettings(AppSettings settings);
  void startGameplayBgm();
  void stopGameplayBgm();
  void playSfx(AudioCue cue);
  void vibrate();
}

class NoOpAudioGateway implements AudioGateway {
  AppSettings settings = const AppSettings();
  final List<AudioCue> playedCues = [];
  int bgmSlotIndex = 0;
  bool isBgmPlaying = false;

  @override
  Future<void> initialize() async {}

  @override
  void updateSettings(AppSettings settings) {
    this.settings = settings;
  }

  @override
  void startGameplayBgm() {
    isBgmPlaying = true;
    bgmSlotIndex = (bgmSlotIndex % 6) + 1;
  }

  @override
  void stopGameplayBgm() {
    isBgmPlaying = false;
  }

  @override
  void playSfx(AudioCue cue) {
    playedCues.add(cue);
  }

  @override
  void vibrate() {}
}

class AudioService {
  final AppSettings settings;
  final List<AudioCue> playedCues = [];
  final List<int> hapticMs = [];

  AudioService(this.settings);

  bool play(AudioCue cue) {
    if (cue == AudioCue.click || cue == AudioCue.gift) {
      if (!settings.soundFx) return false;
    } else if (!settings.music && cue == AudioCue.caseCleared) {
      return false;
    }
    playedCues.add(cue);
    return true;
  }

  void vibrate({required bool isWeb}) {
    if (isWeb || !settings.vibration) return;
    hapticMs.add(30);
  }
}
