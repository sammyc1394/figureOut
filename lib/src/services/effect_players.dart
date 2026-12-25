part of 'audio_manager.dart';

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
  /// Intro plays once; a pre-crossfaded loop clip then sustains.
  static const Duration _handoffWindow = Duration(milliseconds: 120);
  static const int _crossfadeSteps = 8;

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
          androidIntroDuration! - _handoffWindow,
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
        if (pos >= dur - _handoffWindow) {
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
        _handoffWindow.inMilliseconds ~/ _crossfadeSteps,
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
        final t = (step / _crossfadeSteps).clamp(0.0, 1.0);
        try {
          await _intro.setVolume(1.0 - t);
          await _loop.setVolume(t);
        } catch (_) {}
        if (step >= _crossfadeSteps) {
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
