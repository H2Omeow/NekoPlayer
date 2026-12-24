import '../i18n/tr.dart';

/// 元旦前后的某一刻。节日从当地时间 12 月 24 日 0 点开始，到 1 月 4 日 0 点结束，每年都一样。
class NewYearMoment {
  const NewYearMoment({required this.year, required this.month, required this.day, required this.secondsLeft});

  /// 新的一年：12 月时是明年，1 月时是今年。
  final int year;
  final int month;
  final int day;

  /// 离零点还有几秒，不满一秒也算一秒；已经到了是 0。
  final int secondsLeft;

  bool get arrived => secondsLeft == 0;

  /// 最后一分钟只数秒。
  bool get lastMinute => !arrived && secondsLeft <= 60;

  /// 还有几整天，最后一天是 0。
  int get days => secondsLeft ~/ _day;

  /// 整天以外的时分秒，如 04:05:06。
  String get clock {
    final rest = secondsLeft % _day;
    return [
      rest ~/ 3600,
      rest ~/ 60 % 60,
      rest % 60,
    ].map((part) => '$part'.padLeft(2, '0')).join(':');
  }

  String get title => arrived ? tr('{year} 年，新年快乐', {'year': year}) : tr('距离 {year} 年还有', {'year': year});

  /// 标题下面那句话，按天换。
  String get line {
    if (month == 1) {
      return switch (day) {
        1 => tr('新一年的第一首歌，想听什么？'),
        2 => tr('愿今年常有好歌作伴'),
        _ => tr('假期最后一天，也要好好听歌'),
      };
    }
    if (secondsLeft <= 60) return tr('一起数');
    if (secondsLeft <= 3600) return tr('快到了，先把歌点好');
    if (day == 31) return tr('今年的最后一天，想用哪首歌收尾？');
    return switch ((day - NewYear.firstDay) % 4) {
      0 => tr('把今年循环最多的那首，再听一遍吧'),
      1 => tr('旧年的最后几天，慢慢听'),
      2 => tr('今年喜欢过的歌，明年也还在这里'),
      _ => tr('列一张跨年歌单吧，零点前正好放完'),
    };
  }

  static const _day = 24 * 60 * 60;
}

/// 参数都是当地的钟面时间，装在 UTC 的 [DateTime] 里：算出来的结果和这台电脑的时区无关。
abstract final class NewYear {
  static const firstDay = 24;
  static const _lastDay = 3;

  /// 不在节日里返回 null。
  static NewYearMoment? at(DateTime local) {
    if (local.month == 12 && local.day >= firstDay) {
      final left = DateTime.utc(local.year + 1).difference(local);
      return NewYearMoment(
        year: local.year + 1,
        month: local.month,
        day: local.day,
        secondsLeft: (left.inMicroseconds / Duration.microsecondsPerSecond).ceil(),
      );
    }
    if (local.month == 1 && local.day <= _lastDay) {
      return NewYearMoment(year: local.year, month: local.month, day: local.day, secondsLeft: 0);
    }
    return null;
  }

  /// 离得最近的是迎接哪一年。
  static int nearest(DateTime local) => local.month < 7 ? local.year : local.year + 1;

  /// 离最近的那次跨年还有多久；刚过去的是负的。
  static Duration toMidnight(DateTime local) => DateTime.utc(nearest(local)).difference(local);

  /// 离下一次换内容还有多久：节日里每天零点都要换，平时等节日开始。
  static Duration untilStage(DateTime local) {
    if (at(local) != null) return DateTime.utc(local.year, local.month, local.day + 1).difference(local);
    final start = DateTime.utc(local.year, 12, firstDay);
    return start.difference(local);
  }

  /// 倒计时下一次要变还有多久：零点前每个整秒变一次，之后每天零点换一句话。
  static Duration untilTick(DateTime local) {
    final step = at(local)?.arrived == false ? Duration.microsecondsPerSecond : Duration.microsecondsPerDay;
    return Duration(microseconds: step - local.microsecondsSinceEpoch % step);
  }

  /// 别的月份离元旦远，本机时钟再不准也差不到这么多，不用去问准确时间。
  static bool isNear(DateTime local) => local.month == 12 || local.month == 1;
}
