import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';

/// 跟着测试时间走的本机时钟，和一台可以断线的服务器。
class FestivalRig {
  FestivalRig(this.tester, DateTime start) : _start = start, _zero = tester.binding.clock.now();

  final WidgetTester tester;
  final DateTime _start;
  final DateTime _zero;
  int asked = 0;
  Duration ahead = Duration.zero;
  int? offset = 480;
  MidnightVideo? video = MidnightVideo.builtIn;
  bool offline = false;

  /// 电脑睡了多久：钟在走，定时器没走。
  Duration slept = Duration.zero;

  DateTime now() => _start.add(tester.binding.clock.now().difference(_zero) + slept);

  FestivalClock clock({int device = 480}) => FestivalClock(
    now: now,
    deviceOffset: (_) => device,
    fetch: () async {
      asked++;
      if (offline) throw TimeoutException('');
      return FestivalAnswer(ahead: ahead, offset: offset, video: video);
    },
  );
}

/// 北京时间，换成测试里用的 UTC。
DateTime beijing(int year, int month, int day, [int hour = 0, int minute = 0, int second = 0]) =>
    DateTime.utc(year, month, day, hour, minute, second).subtract(const Duration(hours: 8));

void hideWindow(WidgetTester tester) => [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
].forEach(tester.binding.handleAppLifecycleStateChanged);

void showWindow(WidgetTester tester) => [
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
].forEach(tester.binding.handleAppLifecycleStateChanged);
