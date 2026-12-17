import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/cloud/listen_reporter.dart';

import 'fakes.dart';

void main() {
  testWidgets('只算真正播放的时间；今天够了就停，第二天接着报；失败后歇 10 分钟', (tester) async {
    final engine = FakeEngine();
    var clock = DateTime.utc(2027);
    // 一步步走，计时器触发时看到的时间才对得上
    Future<void> elapse(Duration time) async {
      for (var left = time; left > Duration.zero; left -= const Duration(seconds: 5)) {
        clock = clock.add(const Duration(seconds: 5));
        await tester.pump(const Duration(seconds: 5));
      }
    }

    final sent = <int>[];
    var enough = false, signedIn = true, fail = false;
    final reporter = ListenReporter(
      engine: engine,
      signedIn: () => signedIn,
      now: () => clock,
      send: (seconds) async {
        sent.add(seconds);
        if (fail) throw StateError('offline');
        return enough;
      },
    );
    Future<void> play(bool playing, Duration time) {
      engine
        ..playing = playing
        ..emit();
      return elapse(time);
    }

    await play(true, const Duration(seconds: 90));
    await play(false, const Duration(hours: 1));
    expect(sent, isEmpty);
    await play(true, const Duration(seconds: 30));
    expect(sent, [120]);
    enough = true;
    await elapse(const Duration(minutes: 20));
    expect(sent.length, 2);
    enough = false;
    await elapse(const Duration(hours: 24));
    final next = sent.length;
    expect(next, greaterThan(2));
    signedIn = false;
    await elapse(const Duration(minutes: 10));
    expect(sent.length, next);
    signedIn = true;
    fail = true;
    await elapse(const Duration(minutes: 9));
    expect(sent.length, next + 1);
    reporter.dispose();
    engine.dispose();
  });
}
