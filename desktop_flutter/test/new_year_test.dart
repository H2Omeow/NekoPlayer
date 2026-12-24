import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/festival/festival_zones.dart';
import 'package:nekoplayer_desktop/festival/new_year.dart';

DateTime at(int year, int month, int day, [int hour = 0, int minute = 0, int second = 0, int ms = 0]) =>
    DateTime.utc(year, month, day, hour, minute, second, ms);

void main() {
  test('12 月 24 日零点开始，1 月 4 日零点结束，每年都一样', () {
    for (final year in [2026, 2027, 2031, 2099]) {
      expect(NewYear.at(at(year, 12, 23, 23, 59, 59, 999)), isNull);
      expect(NewYear.at(at(year, 12, 24))!.year, year + 1);
      expect(NewYear.at(at(year, 12, 31, 23, 59, 59))!.year, year + 1);
      expect(NewYear.at(at(year + 1, 1, 1))!.year, year + 1);
      expect(NewYear.at(at(year + 1, 1, 3, 23, 59, 59, 999))!.year, year + 1);
      expect(NewYear.at(at(year + 1, 1, 4)), isNull);
      expect(NewYear.at(at(year + 1, 7, 1)), isNull);
    }
  });

  test('倒计时到零点正好归零', () {
    final start = NewYear.at(at(2026, 12, 28, 19, 54, 54))!;
    expect((start.days, start.clock, start.title), (3, '04:05:06', '距离 2027 年还有'));

    final lastDay = NewYear.at(at(2026, 12, 31, 0, 0, 1))!;
    expect((lastDay.days, lastDay.clock), (0, '23:59:59'));

    final minute = NewYear.at(at(2026, 12, 31, 23, 59))!;
    expect((minute.secondsLeft, minute.lastMinute), (60, true));
    expect(NewYear.at(at(2026, 12, 31, 23, 58, 59))!.lastMinute, isFalse);

    // 不满一秒也算一秒，零点那一刻才到
    expect(NewYear.at(at(2026, 12, 31, 23, 59, 59, 1))!.secondsLeft, 1);
    expect(NewYear.at(at(2026, 12, 31, 23, 59, 59, 999))!.arrived, isFalse);
    final arrived = NewYear.at(at(2027, 1, 1))!;
    expect((arrived.arrived, arrived.title), (true, '2027 年，新年快乐'));
  });

  test('那句话按天轮换，最后一小时和一分钟另有说法', () {
    String line(DateTime local) => NewYear.at(local)!.line;
    expect(line(at(2026, 12, 24)), '把今年循环最多的那首，再听一遍吧');
    expect(line(at(2026, 12, 25)), '旧年的最后几天，慢慢听');
    expect(line(at(2026, 12, 27)), '列一张跨年歌单吧，零点前正好放完');
    expect(line(at(2026, 12, 28)), line(at(2026, 12, 24)));
    expect(line(at(2026, 12, 31, 12)), '今年的最后一天，想用哪首歌收尾？');
    expect(line(at(2026, 12, 31, 23)), '快到了，先把歌点好');
    expect(line(at(2026, 12, 31, 23, 59)), '一起数');
    expect(line(at(2027, 1, 1)), '新一年的第一首歌，想听什么？');
    expect(line(at(2027, 1, 2)), '愿今年常有好歌作伴');
    expect(line(at(2027, 1, 3)), '假期最后一天，也要好好听歌');
  });

  test('下一次该醒的时候', () {
    expect(NewYear.untilTick(at(2026, 12, 30, 8, 0, 0, 250)), const Duration(milliseconds: 750));
    expect(NewYear.untilTick(at(2027, 1, 1, 18)), const Duration(hours: 6));

    expect(NewYear.untilStage(at(2026, 12, 23, 23)), const Duration(hours: 1));
    expect(NewYear.untilStage(at(2026, 12, 24)), const Duration(days: 1));
    expect(NewYear.untilStage(at(2026, 12, 31, 21)), const Duration(hours: 3));
    expect(NewYear.untilStage(at(2027, 1, 3, 12)), const Duration(hours: 12));
    expect(NewYear.untilStage(at(2027, 1, 4)), DateTime.utc(2027, 12, 24).difference(DateTime.utc(2027, 1, 4)));

    expect(NewYear.toMidnight(at(2026, 12, 31, 23, 59)), const Duration(minutes: 1));
    expect(NewYear.toMidnight(at(2027, 1, 1, 0, 1)), const Duration(minutes: -1));
  });

  test('时区写法和手动选的表', () {
    expect(FestivalZone.label(480), 'UTC+8');
    expect(FestivalZone.label(330), 'UTC+5:30');
    expect(FestivalZone.label(-210), 'UTC-3:30');
    expect(FestivalZone.label(0), 'UTC+0');
    final minutes = [for (final (offset, _) in FestivalZone.all) offset];
    expect(minutes, [...minutes]..sort());
    expect((minutes.first, minutes.last, minutes.toSet().length), (-720, 840, minutes.length));
    expect(minutes.every(FestivalZone.valid), isTrue);
  });
}
