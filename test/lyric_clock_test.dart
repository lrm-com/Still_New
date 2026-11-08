import 'package:flutter_test/flutter_test.dart';
import 'package:still/core/lyric_clock.dart';
import 'package:still/ui/widgets/karaoke_text.dart';

void main() {
  test('default word sweep never starts before the timestamp', () {
    expect(computeWordSweepProgress(wordStartMs: 1000, wordEndMs: 1500,
        lineStartMs: 0, currentMs: 900), 0);
    expect(computeWordSweepProgress(wordStartMs: 1000, wordEndMs: 1500,
        lineStartMs: 0, currentMs: 1250), 0.5);
  });

  test('small stale samples correct gradually without backward frames', () {
    var now = 0;
    final clock = LyricClock(nowMicroseconds: () => now);
    clock.sync(positionMs: 1000, playing: true, rate: 1);
    now = 100000;
    expect(clock.positionMs, 1100);
    clock.sync(positionMs: 1020, playing: true, rate: 1);
    var previous = clock.positionMs;
    for (var i = 0; i < 50; i++) {
      now += 10000;
      final next = clock.positionMs;
      expect(next, greaterThanOrEqualTo(previous));
      previous = next;
    }
    expect(clock.positionMs, 1520);
  });

  test('pause, speed, seek and explicit offset resets use exact transport time', () {
    var now = 0;
    final clock = LyricClock(nowMicroseconds: () => now);
    clock.sync(positionMs: 1000, playing: true, rate: 2);
    now += 100000;
    expect(clock.positionMs, 1200);
    clock.sync(positionMs: 1150, playing: false, rate: 2);
    now += 1000000;
    expect(clock.positionMs, 1150);
    clock.sync(positionMs: 100, playing: true, rate: 1, force: true);
    expect(clock.positionMs, 100);
    now += 50000;
    expect(clock.positionMs, 150);
    clock.sync(positionMs: 80, playing: true, rate: 1, force: true);
    expect(clock.positionMs, 80);
  });
}
