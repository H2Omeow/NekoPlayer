import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/stats/play_recorder.dart';
import 'package:nekoplayer_desktop/stats/stats_center.dart';
import 'package:nekoplayer_desktop/stats/stats_data.dart';
import 'package:nekoplayer_desktop/stats/stats_report.dart';
import 'package:nekoplayer_desktop/stats/stats_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// 和安卓端共用的记录和算出来的结果。设 NEKO_WRITE_VECTORS 时重新生成。
final _shared = File('../shared_assets/test_data/stats.json');

/// 两年多的假记录：有断开的日子、合唱、没有专辑的、看视频的。
Map<String, dynamic> _sample() {
  final random = Random(5);
  final items = [
    for (var i = 0; i < 40; i++)
      StatItem(
        key: 'm:song$i',
        name: '歌 $i',
        artist: i % 7 == 0 ? '甲/乙' : '歌手 ${i % 9}',
        album: i % 4 == 0 ? '' : '专辑 ${i % 11}',
        source: ['netease', 'kugou', 'local'][i % 3],
      ),
    for (var i = 0; i < 10; i++) StatItem(key: 'v:BV$i', name: '视频 $i', artist: 'UP ${i % 3}', source: 'bilibili'),
  ];
  final events = <List<Object>>[];
  for (var day = 20241001; day <= 20261218; day = StatDates.plus(day, 1)) {
    if (random.nextInt(5) == 0) continue;
    for (var n = 1 + random.nextInt(6); n > 0; n--) {
      final item = items[random.nextInt(items.length)];
      events.add([day, random.nextInt(24), item.key, 10 + random.nextInt(400), random.nextInt(2), random.nextInt(2)]);
    }
  }
  return {'items': items, 'events': events};
}

StatsData _data(Map<String, dynamic> json) {
  final data = StatsData();
  for (final item in json['items'] as List) {
    final read = StatItem.fromJson(item as Map<String, dynamic>);
    data.items[read.key] = read;
  }
  for (final event in json['events'] as List) {
    final [day, hour, key, seconds, plays, finished] = event as List;
    data.day(day as int).add(key as String, hour as int, seconds as int, plays as int, finished as int);
  }
  return data;
}

Object _totals(StatTotals? t) => t == null ? 'none' : [t.seconds, t.plays, t.finished, t.items, t.artists, t.activeDays];

/// 写成好比较的样子，安卓端的测试里有一样的一份。
Map<String, dynamic> _plain(StatsReport r) => {
  'from': r.range.from,
  'to': r.range.to,
  'totals': _totals(r.totals),
  'previous': _totals(r.previous),
  'partial': r.partial,
  'streak': r.streak,
  'step': r.step.name,
  'bars': [
    for (final bar in r.bars) [bar.date, bar.seconds],
  ],
  'hours': r.hours,
  for (final (name, ranks) in [('items', r.topItems), ('artists', r.topArtists), ('albums', r.topAlbums)])
    name: [
      for (final rank in ranks) [rank.name, rank.detail, rank.seconds, rank.plays],
    ],
  'sources': [
    for (final (:source, :seconds) in r.sources) [source, seconds],
  ],
  'busiest': r.busiest == null ? 'none' : [r.busiest!.date, r.busiest!.seconds],
  'weekend': r.weekend == null ? 'none' : (r.weekend! * 10000).round(),
};

const _today = 20261218;

void main() {
  test('统计和安卓端算出来的一样', () {
    if (Platform.environment['NEKO_WRITE_VECTORS'] != null) {
      final sample = jsonDecode(jsonEncode(_sample())) as Map<String, dynamic>;
      final data = _data(sample);
      final first = data.days.keys.reduce(min);
      sample['reports'] = {
        for (final kind in StatKind.values)
          for (final span in StatSpan.values)
            for (final back in span == StatSpan.all ? [0] : [0, 1])
              '${kind.name} ${span.name} $back': _plain(statsReport(data, kind, StatRange.of(span, back, _today, first: first), _today)),
      };
      _shared.writeAsStringSync(jsonEncode(sample));
    }
    final json = jsonDecode(_shared.readAsStringSync()) as Map<String, dynamic>;
    final data = _data(json);
    final first = data.days.keys.reduce(min);
    final reports = json['reports'] as Map<String, dynamic>;
    expect(reports, hasLength(14));
    reports.forEach((name, expected) {
      final [kind, span, back] = name.split(' ');
      final range = StatRange.of(StatSpan.values.byName(span), int.parse(back), _today, first: first);
      expect(jsonDecode(jsonEncode(_plain(statsReport(data, StatKind.values.byName(kind), range, _today)))), expected, reason: name);
    });
  });

  test('这一段没过完时只和上一段的同样天数比', () {
    // 2026-12-18 是星期五
    final week = StatRange.of(StatSpan.week, 0, _today);
    expect((week.from, week.to), (20261214, 20261220));
    expect((week.before(_today)!.from, week.before(_today)!.to), (20261207, 20261211));
    final last = StatRange.of(StatSpan.week, 1, _today);
    expect((last.before(_today)!.from, last.before(_today)!.to), (20261130, 20261206));
    // 3 月 30 日去比 2 月，2 月没有 30 日
    final march = StatRange.of(StatSpan.month, 0, 20260330);
    expect((march.before(20260330)!.from, march.before(20260330)!.to), (20260201, 20260228));
    expect(StatRange.of(StatSpan.month, 2, 20260115).from, 20251101);
    expect(StatRange.of(StatSpan.all, 0, _today, first: 20250101).before(_today), isNull);
  });

  group('计时', () {
    late Duration clock;
    late DateTime wall;
    late List<(String, int, int, int)> saved;
    late PlayRecorder recorder;
    const a = StatItem(key: 'm:a', name: 'a'), b = StatItem(key: 'm:b', name: 'b');

    setUp(() {
      clock = Duration.zero;
      wall = DateTime(2026, 12, 18, 20);
      saved = [];
      recorder = PlayRecorder(
        save: (item, start, seconds, plays, finished) => saved.add((item.name, seconds, plays, finished)),
        clock: () => clock,
        now: () => wall,
      );
    });
    void pass(int seconds) {
      for (var left = seconds; left > 0; left -= 60) {
        final step = Duration(seconds: min(left, 60));
        clock += step;
        wall = wall.add(step);
        recorder.tick();
      }
    }

    void on(StatItem? item, {bool playing = true, double speed = 1}) =>
        recorder.update(item, playing: playing, speed: speed, length: const Duration(seconds: 200));

    test('暂停不算，听完九成算听完', () {
      on(a);
      pass(100);
      on(a, playing: false);
      pass(3600);
      on(a);
      pass(90);
      on(b);
      expect(saved, [('a', 100, 1, 0), ('a', 90, 0, 1)]);
    });

    test('倍速按真实时间算，内容放完了就算听完', () {
      on(a, speed: 2);
      pass(100);
      on(null, playing: false);
      expect(saved, [('a', 100, 1, 1)]);
    });

    test('划过去的不记；单曲循环每一遍都算', () {
      on(a);
      pass(9);
      on(b);
      pass(200);
      recorder.ended();
      on(b);
      pass(200);
      recorder.ended();
      on(null, playing: false);
      expect(saved, [('b', 200, 1, 1), ('b', 200, 1, 1)]);
    });

    test('拖到最后放完的不算听完', () {
      on(a);
      pass(20);
      recorder.ended();
      expect(saved, [('a', 20, 1, 0)]);
    });

    test('很长的隔几分钟记一段，跨过整点分开记', () {
      recorder.update(a, playing: true, length: const Duration(hours: 2));
      pass(1200);
      expect(saved, hasLength(4));
      wall = DateTime(2026, 12, 18, 20, 59);
      pass(120);
      expect(saved, hasLength(5));
      recorder.update(null, playing: false);
      expect(saved.fold(0, (sum, part) => sum + part.$2), 1320);
      expect(saved.fold(0, (sum, part) => sum + part.$3), 1);
    });

    test('电脑睡着的那段不算', () {
      on(a);
      clock += const Duration(hours: 8);
      on(a, playing: false);
      expect(saved.single.$2, 150);
    });
  });

  group('存储', () {
    late Directory directory;
    var now = DateTime(2026, 12, 18, 21);
    late StatsStore store;
    const a = StatItem(key: 'm:a', name: 'a', artist: '甲'), v = StatItem(key: 'v:b', name: 'b');

    setUp(() {
      directory = Directory.systemTemp.createTempSync('neko-stats');
      now = DateTime(2026, 12, 18, 21);
      store = StatsStore(Directory('${directory.path}/stats'), now: () => now);
    });
    tearDown(() => directory.deleteSync(recursive: true));

    test('写进去读得出来，名字只存一次', () async {
      await store.add(a, now, 100, 1, 0);
      await store.add(a, now, 50, 0, 1);
      await store.add(v, now, 30, 1, 0);
      final file = File('${directory.path}/stats/2026-12.log');
      expect('"n":"a"'.allMatches(file.readAsStringSync()), hasLength(1));
      final data = StatsStore.readAll(store.directory.path);
      final day = data.days[20261218]!;
      expect((day.items['m:a']!.seconds, day.items['m:a']!.plays, day.items['m:a']!.finished), (150, 1, 1));
      expect(day.hours[StatKind.music]![21], 150);
      expect(day.hours[StatKind.video]![21], 30);
      expect(await store.oldest(), 20261218);
      expect(await store.since(), now);
    });

    test('写到一半断电，只丢最后一行', () async {
      await store.add(a, now, 100, 1, 0);
      final file = File('${directory.path}/stats/2026-12.log');
      file.writeAsStringSync('{"t":17', mode: FileMode.append);
      final again = StatsStore(store.directory, now: () => now);
      await again.add(a, now, 40, 1, 0);
      expect(StatsStore.readAll(store.directory.path).days[20261218]!.items['m:a']!.seconds, 140);
    });

    test('两个月前的按天汇总，加起来不变；汇总完没删干净也不会算两遍', () async {
      now = DateTime(2026, 10, 5, 8);
      for (var i = 0; i < 50; i++) {
        await store.add(i.isEven ? a : v, now.add(Duration(hours: i * 5)), 60, 1, 1);
      }
      final log = File('${directory.path}/stats/2026-10.log');
      final old = log.readAsBytesSync();
      final before = StatsStore.readAll(store.directory.path);
      now = DateTime(2026, 12, 1, 8);
      await store.add(a, now, 60, 1, 1);
      expect(log.existsSync(), isFalse);
      void same() {
        final after = StatsStore.readAll(store.directory.path, to: 20261031);
        expect(after.days.keys, before.days.keys);
        for (final day in before.days.keys) {
          expect(after.days[day]!.hours, before.days[day]!.hours);
          expect(after.days[day]!.items.map((key, tally) => MapEntry(key, tally.seconds)), before.days[day]!.items.map((key, tally) => MapEntry(key, tally.seconds)));
        }
      }

      same();
      log.writeAsBytesSync(old);
      same();
    });

    test('清空以后什么都不剩', () async {
      await store.add(a, now, 100, 1, 0);
      await store.clear();
      expect(await store.since(), isNull);
      expect(StatsStore.readAll(store.directory.path).days, isEmpty);
      await store.add(a, now, 20, 1, 0);
      expect(StatsStore.readAll(store.directory.path).items['m:a']!.name, 'a');
    });

    test('关掉记录后不再记，单曲循环算两遍', () async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      final center = StatsCenter(store, SharedPreferencesAsync());
      final source = ChangeNotifier();
      var position = Duration.zero;
      final item = StatsCenter.song(const Track(path: '/a.mp3', title: 'a', artist: '甲'));
      final stop = center.follow(
        source,
        () => (item: item, playing: true, rate: 1.0, length: const Duration(seconds: 200), position: position),
      );
      position = const Duration(seconds: 199);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      source.notifyListeners();
      position = Duration.zero;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      source.notifyListeners();
      await center.setEnabled(false);
      stop();
      await store.settled;
      expect(StatsStore.readAll(store.directory.path).days, isEmpty);
      expect((await center.origin()).recording, isFalse);
      expect(item.playable!.title, 'a');
      center.dispose();
      source.dispose();
    });
  });
}
