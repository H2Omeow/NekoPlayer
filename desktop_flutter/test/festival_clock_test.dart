import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';
import 'package:nekoplayer_desktop/festival/festival_zones.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'festival_fakes.dart';

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  test('路上花的时间按来回的一半算', () {
    final received = DateTime.fromMillisecondsSinceEpoch(1798732800000);
    final answer = FestivalAnswer.parse(
      '{"code":0,"now":1798732805000,"offset":480}',
      trip: const Duration(milliseconds: 300),
      received: received,
    );
    expect(answer.ahead, const Duration(milliseconds: 5150));
    expect(answer.offset, 480);
    expect(answer.video?.bvid, MidnightVideo.builtIn.bvid);

    FestivalAnswer parse(String text) => FestivalAnswer.parse(text, trip: Duration.zero, received: received);
    expect(parse('{"code":0,"now":1798732800000,"offset":null}').offset, isNull);
    expect(parse('{"code":0,"now":1798732800000,"offset":9999}').offset, isNull);
    for (final bad in ['{"code":1,"now":1}', '{"code":0}', '[]', '404']) {
      expect(() => parse(bad), throwsFormatException);
    }
  });

  test('推荐的视频可以在服务器上换掉或撤掉', () {
    MidnightVideo? parse(Object? video) => MidnightVideo.parse({'video': video});
    final other = parse({'bvid': 'BV1xx411c7mD', 'title': '好日子', 'artist': '宋祖英', 'at': 1500})!;
    expect((other.bvid, other.title, other.artist, other.at), (
      'BV1xx411c7mD',
      '好日子',
      '宋祖英',
      const Duration(milliseconds: 1500),
    ));
    expect(parse(null), isNull);
    expect(parse({'bvid': 'https://example.com'}), same(MidnightVideo.builtIn));
    expect(MidnightVideo.parse({}), same(MidnightVideo.builtIn));
  });

  testWidgets('没开始之前没有节日，也不联网', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2026, 12, 30));
    final clock = rig.clock();
    expect(clock.moment, isNull);
    await tester.pump(const Duration(hours: 2));
    expect(rig.asked, 0);
    clock.dispose();
  });

  testWidgets('按网络时间和猜的时区算；问不到就用本机时间', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2026, 12, 31, 14, 50))
      ..ahead = const Duration(minutes: 10)
      ..offset = 540
      ..offline = true;
    final clock = rig.clock();
    await clock.start();
    await tester.pump();
    expect(rig.asked, 1);
    expect(clock.fromDevice, isTrue);
    expect(clock.local, DateTime.utc(2026, 12, 31, 22, 50));
    expect(clock.moment!.clock, '01:10:00');

    rig.offline = false;
    await tester.pump(const Duration(minutes: 5));
    expect(rig.asked, 2);
    expect(clock.fromDevice, isFalse);
    // 东京已经跨年了
    expect(clock.local, DateTime.utc(2027, 1, 1, 0, 5));
    expect(clock.moment!.arrived, isTrue);

    rig.offline = true;
    await tester.pump(const Duration(hours: 1));
    expect(rig.asked, 3);
    expect(clock.fromDevice, isFalse, reason: '接着用上次问到的');
    clock.dispose();
  });

  testWidgets('本机的钟准就信本机时区；开着代理时按网络猜的是别的国家', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2026, 12, 31, 12))..offset = 120;
    final clock = rig.clock();
    await clock.start();
    await tester.pump();
    expect(clock.fromDevice, isFalse);
    expect(clock.offsetOf(FestivalZone.auto), 480);
    clock.dispose();

    // 钟差了八小时，多半是时区设错了
    rig.ahead = const Duration(hours: -8);
    final wrong = rig.clock(device: 0);
    await wrong.start();
    await tester.pump();
    expect(wrong.offsetOf(FestivalZone.auto), 120);
    wrong.choose(source: FestivalSource.device);
    expect(wrong.offsetOf(FestivalZone.auto), 0);
    await tester.pump();
    wrong.dispose();
  });

  testWidgets('电脑睡过了零点，醒来一分钟内换成新的一天', (tester) async {
    final rig = FestivalRig(tester, beijing(2026, 12, 30, 20));
    final clock = rig.clock();
    await clock.start();
    await tester.pump();
    final seen = <int?>[];
    clock.addListener(() => seen.add(clock.moment?.day));
    rig
      ..offline = true
      ..slept = const Duration(hours: 10);
    await tester.pump(const Duration(minutes: 1));
    expect(seen, [31]);
    clock.dispose();
  });

  testWidgets('选的时间来源和时区会记住', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2026, 12, 31, 12))..ahead = const Duration(minutes: 3);
    final clock = rig.clock();
    await clock.start();
    await tester.pump();
    clock.choose(source: FestivalSource.device, zone: '-300');
    expect(clock.local, DateTime.utc(2026, 12, 31, 7));
    await tester.pump();
    clock.dispose();

    final again = rig.clock();
    await again.start();
    await tester.pump();
    expect((again.source, again.zone), (FestivalSource.device, '-300'));
    expect(rig.asked, 1, reason: '都不靠网络了，不用再问');

    again.choose(zone: FestivalZone.device);
    expect(again.offsetOf(again.zone), 480);
    await tester.pump();
    again.dispose();
  });

  testWidgets('存坏了就按默认的来', (tester) async {
    await SharedPreferencesAsyncPlatform.instance!.setString(
      'nekoplayer.flutter.festival.v1',
      '{"source":"moon","zone":"99999"}',
      const SharedPreferencesOptions(),
    );
    final clock = FestivalRig(tester, DateTime.utc(2026, 12, 31)).clock();
    await clock.start();
    await tester.pump();
    expect((clock.source, clock.zone), (FestivalSource.network, FestivalZone.auto));
    clock.dispose();
  });

  testWidgets('节日里每天零点通知一次，结束时再通知一次', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2026, 12, 23, 15, 59));
    final clock = rig.clock();
    await clock.start();
    await tester.pump();
    final seen = <int?>[];
    clock.addListener(() => seen.add(clock.moment?.day));

    rig.offline = true; // 问不到就不会通知，剩下的都是到点的
    await tester.pump(const Duration(minutes: 2));
    expect(seen, [24]);
    await tester.pump(const Duration(days: 8));
    expect(seen, [24, 25, 26, 27, 28, 29, 30, 31, 1]);
    await tester.pump(const Duration(days: 20));
    expect(seen.skip(9), [2, 3, null]);
    clock.dispose();
  });

  testWidgets('窗口收起时不问，回来超过十分钟才问', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2026, 12, 30));
    final clock = rig.clock();
    await clock.start();
    await tester.pump();
    showWindow(tester);
    expect(rig.asked, 1);

    hideWindow(tester);
    await tester.pump(const Duration(minutes: 5));
    showWindow(tester);
    await tester.pump();
    expect(rig.asked, 1);

    hideWindow(tester);
    await tester.pump(const Duration(hours: 3));
    expect(rig.asked, 1);
    showWindow(tester);
    await tester.pump();
    expect(rig.asked, 2);
    clock.dispose();
  });

  testWidgets('离元旦还远的月份不联网', (tester) async {
    final rig = FestivalRig(tester, DateTime.utc(2027, 6, 1));
    final clock = rig.clock();
    await clock.start();
    await tester.pump(const Duration(hours: 5));
    expect((rig.asked, clock.moment), (0, null));
    clock.dispose();
  });
}
