import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:ringer_mode/ringer_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'bgm_transition.dart';
part 'effect_players.dart';

/// Why BGM is held back. BGM is audible only while none of these is active.
enum BgmSuspendReason { app, ad, pause, silent }

/// Central Audio Manager for BGM and Sound Effects (SFX)
class AudioManager extends ChangeNotifier with WidgetsBindingObserver {
  static final AudioManager _instance = AudioManager._internal();
  static AudioManager get instance => _instance;

  AudioManager._internal();

  AudioPlayer _bgmPlayer = AudioPlayer();
  AudioPlayer _bgmSpare = AudioPlayer(); // incoming player for BGM crossfades
  final List<AudioPlayer> _sfxPool = [];
  final _preparedEffects = <String, _PreparedEffect>{};
  static const _sliceLeftToRight = 'pop_rectangle_lr.mp3';
  static const _sliceRightToLeft = 'pop_rectangle_rl.mp3';
  static const _sliceTopToBottom = 'pop_rectangle_tb.mp3';
  static const _sliceBottomToTop = 'pop_rectangle_bt.flac';
  static const _shortAndroidEffects = [
    'pop_circle.mp3',
    'pop_circle_press.mp3',
    'pop_triangle.mp3',
    'pop_triangle_hit.mp3',
    _sliceLeftToRight,
    _sliceRightToLeft,
    _sliceTopToBottom,
    _sliceBottomToTop,
  ];
  int _poolIndex = 0;
  static const int _poolSize = 5;

  static const _preferencesKey = 'figureout.audio-preferences.v1';
  bool _allEnabled = true;
  bool _effectsEnabled = true;
  bool _bgmEnabled = true;
  bool _preferencesReady = false;
  bool _saving = false;
  Future<void>? _initialization;

  bool get isAllSoundEnabled => _allEnabled;
  bool get isSoundEnabled => _allEnabled && _effectsEnabled;
  bool get isBgmEnabled => _allEnabled && _bgmEnabled;
  bool get canChangePreferences => _preferencesReady && !_saving;

  bool _isBgmPlaying = false;
  bool _isBgmStarting = false;
  final Set<BgmSuspendReason> _bgmSuspended = {};
  Future<void> _bgmSuspension = Future<void>.value();

  /// Hold BGM (and looping SFX) until every reason is released with [resumeBgm].
  void suspendBgm(BgmSuspendReason reason) {
    if (!_bgmSuspended.add(reason)) return;
    if (reason != BgmSuspendReason.pause) unawaited(stopLoopingSfx());
    unawaited(_applyBgmSuspension());
  }

  void resumeBgm(BgmSuspendReason reason) {
    if (_bgmSuspended.remove(reason)) unawaited(_applyBgmSuspension());
  }

  void _setRingerMode(RingerMode mode) => mode == RingerMode.normal
      ? resumeBgm(BgmSuspendReason.silent)
      : suspendBgm(BgmSuspendReason.silent);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      resumeBgm(BgmSuspendReason.app);
    } else {
      suspendBgm(BgmSuspendReason.app);
    }
  }

  // Serialized so a quick suspend/resume pair cannot interleave player calls.
  Future<void> _applyBgmSuspension() {
    _bgmSuspension = _bgmSuspension.then((_) async {
      try {
        if (_bgmSuspended.isNotEmpty) {
          await _bgmPlayer.pause();
          await _bgmSpare.pause();
        } else if (isBgmEnabled) {
          // After a system interruption (e.g. iOS) the player may be stopped
          // even though the flag still says playing, so restart in that case.
          if (_isBgmPlaying && _bgmPlayer.state == PlayerState.paused) {
            await _bgmPlayer.resume();
          } else {
            _isBgmPlaying = false;
            await playBGM();
          }
        }
      } catch (error) {
        debugPrint('[Audio] BGM suspension update failed: $error');
      }
    });
    return _bgmSuspension;
  }

  final _TailSustainPlayer _pentagonHold = _TailSustainPlayer(
    introAsset: 'audio/pop_pentagon_hold_onset.flac',
    loopAsset: 'audio/pop_pentagon_hold_loop.mp3',
    androidIntroDuration: const Duration(seconds: 5),
  );
  final Set<Object> _pentagonHoldOwners = Set<Object>.identity();
  Future<void> _pentagonHoldTransition = Future<void>.value();
  final _TailSustainPlayer _hexagonStretch = _TailSustainPlayer(
    introAsset: 'audio/pop_hexagon.mp3',
    loopAsset: 'audio/pop_hexagon_loop.mp3',
  );

  /// Initialize Audio Manager and pool of SFX players
  Future<void> init() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      // The default `playback` category ignores the silent switch; `ambient` obeys it.
      await AudioPlayer.global.setAudioContext(
        AudioContext(
          iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
        ),
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Android keeps media audible in silent/vibrate mode, so follow the ringer mode ourselves.
      _setRingerMode(await RingerModeService.getRingerMode());
      RingerModeService.ringerModeStream.listen(
        _setRingerMode,
        onError: (Object error) =>
            debugPrint('[Audio] Ringer mode stream failed: $error'),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_preferencesKey);
    if (stored != null) {
      final data = jsonDecode(stored);
      if (data is! Map<String, dynamic> ||
          data['all'] is! bool ||
          data['effects'] is! bool ||
          data['bgm'] is! bool) {
        throw const FormatException('Invalid stored audio preferences');
      }
      _allEnabled = data['all'] as bool;
      _effectsEnabled = data['effects'] as bool;
      _bgmEnabled = data['bgm'] as bool;
    }
    await _bgmPlayer.setReleaseMode(ReleaseMode.loop);
    await _bgmPlayer.setVolume(isBgmEnabled ? 0.85 : 0);
    WidgetsBinding.instance.addObserver(this);

    await _pentagonHold.init();
    await _hexagonStretch.init();

    if (_sfxPool.isEmpty) {
      for (int i = 0; i < _poolSize; i++) {
        // One-shot effects do not consume playback positions.
        final player = AudioPlayer()..positionUpdater = null;
        await player.setReleaseMode(ReleaseMode.stop);
        await player.setVolume(isSoundEnabled ? 1.0 : 0);
        _sfxPool.add(player);
      }
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await Future.wait(_shortAndroidEffects.map(_prepareShortEffect));
    }
    _preferencesReady = true;
    notifyListeners();
  }

  Future<void> setAllSoundEnabled(bool enabled) =>
      _savePreferences(enabled, enabled, enabled);

  Future<void> setSoundEnabled(bool enabled) async {
    if (!_allEnabled) return;
    await _savePreferences(_allEnabled, enabled, _bgmEnabled);
  }

  Future<void> setBgmEnabled(bool enabled) async {
    if (!_allEnabled) return;
    await _savePreferences(_allEnabled, _effectsEnabled, enabled);
  }

  Future<void> _savePreferences(bool all, bool effects, bool bgm) async {
    if (!canChangePreferences) return;
    _saving = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        _preferencesKey,
        jsonEncode({'all': all, 'effects': effects, 'bgm': bgm}),
      );
      if (!saved) throw StateError('Audio preferences were not saved');
      _allEnabled = all;
      _effectsEnabled = effects;
      _bgmEnabled = bgm;
      // Mute the player too: a web autoplay request may still be awaiting input.
      await _bgmPlayer.setVolume(isBgmEnabled ? 0.85 : 0);
      for (final player in [
        ..._sfxPool,
        for (final effect in _preparedEffects.values) ...effect.players,
      ]) {
        await player.setVolume(isSoundEnabled ? 1.0 : 0);
        if (!isSoundEnabled) await player.stop();
      }
      if (!isSoundEnabled) await stopLoopingSfx();
      if (!isBgmEnabled) {
        await stopBGM();
      } else {
        unawaited(playBGM());
      }
    } catch (error, stack) {
      debugPrint('[Audio] Preference update failed: $error');
      debugPrintStack(stackTrace: stack);
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> _prepareShortEffect(String soundFile) async {
    final effect = _PreparedEffect();
    try {
      // Android's SoundPool shares the decoded sample across these voices.
      for (var i = 0; i < _poolSize; i++) {
        final player = AudioPlayer()..positionUpdater = null;
        effect.players.add(player);
        await player.setPlayerMode(PlayerMode.lowLatency);
        await player.setReleaseMode(ReleaseMode.stop);
        await player.setVolume(isSoundEnabled ? 1.0 : 0);
        await player.setSource(AssetSource('audio/$soundFile'));
      }
      _preparedEffects[soundFile] = effect;
    } catch (error, stack) {
      debugPrint('[Audio] Preload failed for $soundFile: $error');
      debugPrintStack(stackTrace: stack);
      for (final player in effect.players) {
        await player.dispose();
      }
    }
  }

  /// Play the given one-shot effect.
  Future<void> playPopSound(String soundFile) async {
    if (!isSoundEnabled || _bgmSuspended.isNotEmpty) return;
    try {
      if (_sfxPool.isEmpty) {
        await init();
      }
      final effect = _preparedEffects[soundFile];
      if (effect != null) {
        await effect.play(() => isSoundEnabled && _bgmSuspended.isEmpty);
        return;
      }
      final player = _sfxPool[_poolIndex];
      _poolIndex = (_poolIndex + 1) % _poolSize;
      await player.stop();
      await player.play(AssetSource('audio/$soundFile'));
    } catch (error) {
      debugPrint('[Audio] Playback failed for $soundFile: $error');
    }
  }

  /// Main (menu) BGM candidates. One is picked at random per app launch and
  /// kept until the app restarts or the user picks another in settings.
  static const mainBgmTracks = ['bgm_main_1.mp3', 'bgm_main_2.mp3'];
  int _mainBgmIndex = math.Random().nextInt(mainBgmTracks.length);
  int get mainBgmIndex => _mainBgmIndex;

  late String _currentBgmTrack = mainBgmTracks[_mainBgmIndex];

  Future<void> setMainBgm(int index) async {
    if (index == _mainBgmIndex) return;
    _mainBgmIndex = index;
    notifyListeners();
    await _switchBgm(mainBgmTracks[index]);
  }

  /// One calm track per stage (stage 1..6); later stages reuse the last one.
  static const _stageBgmCount = 6;
  int _stageBgmToken = 0;

  /// Switch to the stage's mission track. Returns a token for [releaseStageBgm].
  int playStageBgm(int stageIndex) {
    final n = stageIndex.clamp(0, _stageBgmCount - 1) + 1;
    final token = ++_stageBgmToken;
    unawaited(_switchBgm('bgm_stage_$n.mp3'));
    return token;
  }

  /// Back to the main track, unless a newer stage screen has taken over.
  Future<void> releaseStageBgm(int token) async {
    // The leaving screen may still hold a pause hold; drop it so the menu is audible.
    resumeBgm(BgmSuspendReason.pause);
    if (token != _stageBgmToken) return;
    await _switchBgm(mainBgmTracks[_mainBgmIndex]);
  }

  /// Endless mode: the same loop rendered at three tempos. Tempo changes
  /// crossfade into the new file at the same musical position.
  static const _endlessTiers = [
    'bgm_endless_calm.mp3',
    'bgm_endless_mid.mp3',
    'bgm_endless_urgent.mp3',
  ];
  int _endlessTier = 0;
  bool _crossfading = false;

  /// Start the endless track on the calm tempo. Returns a token for [releaseStageBgm].
  int playEndlessBgm() {
    final token = ++_stageBgmToken;
    _endlessTier = 0;
    unawaited(_switchBgm(_endlessTiers[0]));
    return token;
  }

  /// Change tempo (0 calm, 1 medium, 2 urgent).
  void setEndlessTier(int tier) {
    if (tier == _endlessTier) return;
    _endlessTier = tier;
    unawaited(_syncEndlessTempo());
  }

  Future<void> playCirclePop() => playPopSound('pop_circle.mp3');

  /// Circle with HP >= 2 tapped: HP drops, circle stays.
  Future<void> playCirclePress() => playPopSound('pop_circle_press.mp3');

  // Rectangles cut in the same frame would all start at the same instant and
  // blend into one sound, so each rectangle sound is pushed back by a small
  // gap after the previous one.
  static const _rectangleBurstGap = Duration(milliseconds: 70);
  DateTime _rectangleNextSlot = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _playRectangleStaggered(String soundFile) async {
    final now = DateTime.now();
    final slot = _rectangleNextSlot.isAfter(now) ? _rectangleNextSlot : now;
    _rectangleNextSlot = slot.add(_rectangleBurstGap);
    final wait = slot.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    await playPopSound(soundFile);
  }

  /// Paper tear matching the swipe direction (screen y grows downward).
  static String rectangleSoundFor(double dx, double dy) {
    if (dx.abs() >= dy.abs()) {
      return dx >= 0 ? _sliceLeftToRight : _sliceRightToLeft;
    }
    return dy >= 0 ? _sliceTopToBottom : _sliceBottomToTop;
  }

  /// Rectangle cut, whether or not HP remains. [dx], [dy] are the swipe from its start to its end.
  Future<void> playRectanglePop(double dx, double dy) =>
      _playRectangleStaggered(rectangleSoundFor(dx, dy));

  /// Forbidden (dark) shape touched: single buzzer.
  Future<void> playForbiddenTouch() => playPopSound('warn_forbidden.mp3');

  Future<void> playTrianglePop() => playPopSound('pop_triangle.mp3');

  /// Triangle with HP >= 2 enclosed: HP drops, triangle stays.
  Future<void> playTriangleHit() => playPopSound('pop_triangle_hit.mp3');

  /// Share one sustain loop across all currently held pentagons.
  void startPentagonHold(Object owner) {
    if (!isSoundEnabled || !_pentagonHoldOwners.add(owner)) return;
    if (_pentagonHoldOwners.length == 1) _syncPentagonHold();
  }

  void stopPentagonHold(Object owner) {
    if (_pentagonHoldOwners.remove(owner) && _pentagonHoldOwners.isEmpty) {
      _syncPentagonHold();
    }
  }

  Future<void> _syncPentagonHold() {
    // A release and a new hold can arrive while the player is still starting.
    _pentagonHoldTransition = _pentagonHoldTransition.then((_) async {
      try {
        if (_pentagonHoldOwners.isNotEmpty && isSoundEnabled) {
          await _pentagonHold.start();
        } else {
          await _pentagonHold.stop();
        }
      } catch (error) {
        debugPrint('[Audio] Pentagon hold transition failed: $error');
      }
    });
    return _pentagonHoldTransition;
  }

  Future<void> playPentagonBurst() => playPopSound('pop_circle.mp3');

  /// Play the stretch clip once, then sustain on a soft loop tail.
  Future<void> startHexagonStretch() async {
    if (!isSoundEnabled) return;
    await _hexagonStretch.start();
  }

  Future<void> stopHexagonStretch() => _hexagonStretch.stop();

  Future<void> playHexagonBurst() async {
    await stopHexagonStretch();
    await playPopSound('pop_circle.mp3');
  }

  /// Stop looping SFX (pause / overlay / hard reset).
  Future<void> stopLoopingSfx() async {
    _pentagonHoldOwners.clear();
    await _syncPentagonHold();
    await stopHexagonStretch();
  }

  /// Play background music (BGM)
  Future<void> playBGM() async {
    if (!isBgmEnabled || _bgmSuspended.isNotEmpty) return;
    if (_isBgmPlaying || _isBgmStarting) return;

    _isBgmStarting = true;
    try {
      await _bgmPlayer.stop();
      await _bgmPlayer.setReleaseMode(ReleaseMode.loop);
      await _bgmPlayer.play(AssetSource('audio/$_currentBgmTrack'));
      if (!isBgmEnabled) {
        await stopBGM();
        return;
      }
      _isBgmPlaying = true;
      // Suspended while the track was starting: hold it, resume restarts it.
      if (_bgmSuspended.isNotEmpty) await _bgmPlayer.pause();
    } catch (e) {
      _isBgmPlaying = false;
      debugPrint('[Audio] BGM playback failed: $e');
    } finally {
      _isBgmStarting = false;
    }
  }

  /// Stop background music
  Future<void> stopBGM() async {
    try {
      await _bgmPlayer.stop();
      _isBgmPlaying = false;
    } catch (_) {}
  }
}
