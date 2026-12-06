import 'package:figureout/src/services/audio_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rectangle sound follows the dominant swipe direction', () {
    const f = AudioManager.rectangleSoundFor;
    expect(f(100, 20), 'pop_rectangle_lr.mp3');
    expect(f(-100, 20), 'pop_rectangle_rl.mp3');
    expect(f(20, 100), 'pop_rectangle_tb.mp3');
    expect(f(20, -100), 'pop_rectangle_bt.flac');
  });
}
