part of 'audio_manager.dart';

extension _BgmTransition on AudioManager {
  Future<void> _switchBgm(String track) async {
    if (track == _currentBgmTrack && _isBgmPlaying) return;
    _currentBgmTrack = track;
    _isBgmPlaying = false;
    // Drop the old track now so resuming starts the new one, not the paused old one.
    if (_bgmSuspended.isNotEmpty) await _bgmPlayer.stop();
    await playBGM();
  }

  Future<void> _syncEndlessTempo() async {
    if (_crossfading ||
        !AudioManager._endlessTiers.contains(_currentBgmTrack)) {
      return;
    }
    _crossfading = true;
    try {
      // Re-check after each fade: the tier may have changed meanwhile.
      while (AudioManager._endlessTiers.contains(_currentBgmTrack) &&
          AudioManager._endlessTiers[_endlessTier] != _currentBgmTrack) {
        await _crossfadeTo(AudioManager._endlessTiers[_endlessTier]);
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
      if (!AudioManager._endlessTiers.contains(_currentBgmTrack)) {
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
}
