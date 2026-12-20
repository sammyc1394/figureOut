import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:ringer_mode/ringer_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  /// Intro plays once; a pre-crossfaded loop clip then sustains.
  static const Duration _handoffWindow = Duration(milliseconds: 120);
  static const int _crossfadeSteps = 8;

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

  Future<void> _switchBgm(String track) async {
    if (track == _currentBgmTrack && _isBgmPlaying) return;
    _currentBgmTrack = track;
    _isBgmPlaying = false;
    // Drop the old track now so resuming starts the new one, not the paused old one.
    if (_bgmSuspended.isNotEmpty) await _bgmPlayer.stop();
    await playBGM();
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

  Future<void> _syncEndlessTempo() async {
    if (_crossfading || !_endlessTiers.contains(_currentBgmTrack)) return;
    _crossfading = true;
    try {
      // Re-check after each fade: the tier may have changed meanwhile.
      while (_endlessTiers.contains(_currentBgmTrack) &&
          _endlessTiers[_endlessTier] != _currentBgmTrack) {
        await _crossfadeTo(_endlessTiers[_endlessTier]);
      }
    } finally {
      _crossfading = false;
    }
  }

  Future<void> _crossfadeTo(String track) async {
    final level = isBgmEnabled ? 0.85 : 0.0;
    if (!_isBgmPlaying || level == 0 || _bgmSuspended.isNotEmpty) {
      await _switchBgm(track);
      return;
    }
    final old = _bgmPlayer;
    final next = _bgmSpare;
    try {
      final pos = await old.getCurrentPosition();
      final oldDur = await old.getDuration();
      await next.stop();
      await next.setReleaseMode(ReleaseMode.loop);
      await next.setVolume(0);
      await next.setSource(AssetSource('audio/$track'));
      final newDur = await next.getDuration();
      if (pos != null &&
          oldDur != null &&
          newDur != null &&
          oldDur > Duration.zero) {
        await next.seek(newDur * (pos.inMilliseconds / oldDur.inMilliseconds));
      }
      await next.resume();
      const steps = 8;
      for (var i = 1; i <= steps; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await old.setVolume(level * (1 - i / steps));
        await next.setVolume(level * i / steps);
      }
      if (!_endlessTiers.contains(_currentBgmTrack)) {
        // Left endless mode during the fade: drop the incoming track.
        await next.stop();
        await old.setVolume(level);
        return;
      }
      await old.stop();
      _bgmPlayer = next;
      _bgmSpare = old;
      _currentBgmTrack = track;
      // Suspended mid-fade: the incoming player was resumed after the pause call.
      if (_bgmSuspended.isNotEmpty) await next.pause();
    } catch (e) {
      debugPrint('[Audio] BGM crossfade failed: $e');
      await _switchBgm(track);
    }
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

  /// Toggle BGM ON/OFF
  Future<void> toggleBGM() async {
    await setBgmEnabled(!isBgmEnabled);
  }

  /// Stop background music
  Future<void> stopBGM() async {
    try {
      await _bgmPlayer.stop();
      _isBgmPlaying = false;
    } catch (_) {}
  }
}

/// Rotates through preloaded players for short effects that can overlap.
class _PreparedEffect {
  final players = <AudioPlayer>[];
  final _pending = <AudioPlayer, Future<void>>{};
  int _next = 0;

  Future<void> play(bool Function() canPlay) async {
    final player = players[_next];
    _next = (_next + 1) % players.length;
    final previous = _pending[player];
    final work = () async {
      if (previous != null) await previous;
      if (!canPlay()) return;
      await player.stop();
      if (!canPlay()) return;
      await player.resume();
    }();
    // A failed playback must not block later uses of this voice.
    final settled = work.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _pending[player] = settled;
    try {
      await work;
    } finally {
      if (identical(_pending[player], settled)) _pending.remove(player);
    }
  }
}

/// Plays an intro and crossfades into a preprocessed sustain loop near its end.
class _TailSustainPlayer {
  _TailSustainPlayer({
    required this.introAsset,
    required this.loopAsset,
    this.androidIntroDuration,
  });

  final String introAsset;
  final String loopAsset;
  final Duration? androidIntroDuration;

  bool get _usesPreparedAudio =>
      androidIntroDuration != null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  final AudioPlayer _intro = AudioPlayer();
  final AudioPlayer _loop = AudioPlayer();

  int _token = 0;
  bool _playing = false;
  bool _handedOff = false;
  bool _handingOff = false;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<void>? _completeSub;
  Timer? _handoffTimer;
  Timer? _fadeTimer;

  Future<void> init() async {
    if (_usesPreparedAudio) {
      _intro.positionUpdater = null;
      _loop.positionUpdater = null;
      await Future.wait([
        _intro.setPlayerMode(PlayerMode.lowLatency),
        _loop.setPlayerMode(PlayerMode.lowLatency),
      ]);
    }
    await _intro.setReleaseMode(ReleaseMode.stop);
    await _intro.setVolume(1.0);
    await _loop.setReleaseMode(ReleaseMode.loop);
    await _loop.setVolume(1.0);
    if (_usesPreparedAudio) {
      await Future.wait([
        _intro.setSource(AssetSource(introAsset)),
        _loop.setSource(AssetSource(loopAsset)),
      ]);
    }
  }

  Future<void> start() async {
    if (_playing) return;
    final token = ++_token;
    await _detach();
    _handedOff = false;
    _handingOff = false;
    try {
      if (_usesPreparedAudio) {
        if (token != _token) return;
        await _intro.resume();
        if (token != _token) return;
        _playing = true;
        // SoundPool does not report playback position.
        _handoffTimer = Timer(
          androidIntroDuration! - AudioManager._handoffWindow,
          () => unawaited(_handoffToLoop(token)),
        );
        return;
      }

      await _intro.stop();
      await _loop.stop();
      if (token != _token) return;

      await _intro.setReleaseMode(ReleaseMode.stop);
      await _intro.setVolume(1.0);
      await _loop.setReleaseMode(ReleaseMode.loop);
      await _loop.setVolume(0.0);

      _posSub = _intro.onPositionChanged.listen((pos) async {
        if (token != _token || !_playing || _handedOff || _handingOff) return;
        final dur = await _intro.getDuration();
        if (dur == null || dur <= Duration.zero) return;
        if (pos >= dur - AudioManager._handoffWindow) {
          await _handoffToLoop(token);
        }
      });

      _completeSub = _intro.onPlayerComplete.listen((_) async {
        if (token != _token || !_playing || _handedOff) return;
        await _handoffToLoop(token, force: true);
      });

      await _intro.play(AssetSource(introAsset));
      if (token != _token) {
        await _intro.stop();
        return;
      }
      _playing = true;
    } catch (_) {
      if (token == _token) _playing = false;
    }
  }

  Future<void> stop() async {
    _token++;
    _playing = false;
    _handedOff = false;
    _handingOff = false;
    _handoffTimer?.cancel();
    _handoffTimer = null;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    await _detach();
    try {
      await _intro.stop();
      await _loop.stop();
      await _intro.setVolume(1.0);
      await _loop.setVolume(1.0);
    } catch (_) {}
  }

  Future<void> _handoffToLoop(int token, {bool force = false}) async {
    if (_handingOff || _handedOff) return;
    if (token != _token || !_playing) return;
    _handingOff = true;
    try {
      if (!_usesPreparedAudio) {
        await _loop.stop();
        if (token != _token || !_playing) return;
        await _loop.setReleaseMode(ReleaseMode.loop);
      }
      await _loop.setVolume(force ? 1.0 : 0.0);
      if (token != _token || !_playing) return;
      if (_usesPreparedAudio) {
        await _loop.resume();
      } else {
        await _loop.play(AssetSource(loopAsset));
      }
      if (token != _token || !_playing) {
        await _loop.stop();
        return;
      }

      if (force) {
        await _intro.stop();
        await _loop.setVolume(1.0);
        _handedOff = true;
        return;
      }

      // Equal-ish linear crossfade over the handoff window.
      final stepMs = math.max(
        16,
        AudioManager._handoffWindow.inMilliseconds ~/
            AudioManager._crossfadeSteps,
      );
      var step = 0;
      final completer = Completer<void>();
      _fadeTimer?.cancel();
      _fadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (
        timer,
      ) async {
        if (token != _token || !_playing) {
          timer.cancel();
          if (!completer.isCompleted) completer.complete();
          return;
        }
        step++;
        final t = (step / AudioManager._crossfadeSteps).clamp(0.0, 1.0);
        try {
          await _intro.setVolume(1.0 - t);
          await _loop.setVolume(t);
        } catch (_) {}
        if (step >= AudioManager._crossfadeSteps) {
          timer.cancel();
          try {
            await _intro.stop();
            await _loop.setVolume(1.0);
          } catch (_) {}
          _handedOff = true;
          if (!completer.isCompleted) completer.complete();
        }
      });
      await completer.future;
    } catch (_) {
    } finally {
      _handingOff = false;
    }
  }

  Future<void> _detach() async {
    await _posSub?.cancel();
    await _completeSub?.cancel();
    _posSub = null;
    _completeSub = null;
  }
}
