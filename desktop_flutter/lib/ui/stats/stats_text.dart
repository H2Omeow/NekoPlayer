import 'package:intl/intl.dart';

import '../../i18n/app_language.dart';
import '../../i18n/tr.dart';
import '../../stats/stats_data.dart';
import '../../stats/stats_report.dart';
import '../../domain/online_music.dart';

String statTime(int seconds) {
  final minutes = (seconds + 30) ~/ 60;
  if (minutes < 1) return seconds > 0 ? tr('不到 1 分钟') : tr('{count} 分钟', {'count': 0});
  if (minutes < 60) return tr('{count} 分钟', {'count': minutes});
  if (minutes % 60 == 0 || minutes >= 6000) return tr('{count} 小时', {'count': (minutes / 60).round()});
  return tr('{hours} 小时 {minutes} 分', {'hours': minutes ~/ 60, 'minutes': minutes % 60});
}

/// 按 [pattern] 写日期，顺序跟着语言走。
String statDate(int date, DateFormat Function(String locale) pattern) {
  final day = StatDates.time(date);
  try {
    return pattern(AppLanguage.currentTag.replaceAll('-', '_')).format(day);
  } catch (_) {
    // 这个语言的日期写法没装上
    return day.toIso8601String().substring(0, 10);
  }
}

String spanLabel(StatSpan span) => switch (span) {
  StatSpan.week => tr('按周'),
  StatSpan.month => tr('按月'),
  StatSpan.year => tr('按年'),
  StatSpan.all => tr('全部'),
};

String rangeLabel(StatRange range, int today) => switch (range.span) {
  StatSpan.week =>
    today >= range.from && today <= range.to
        ? tr('本周')
        : '${statDate(range.from, DateFormat.MMMd)} – ${statDate(range.to, DateFormat.MMMd)}',
  StatSpan.month => statDate(range.from, DateFormat.yMMMM),
  StatSpan.year => statDate(range.from, DateFormat.y),
  StatSpan.all => tr('全部'),
};

String barLabel(int date, BarStep step) => switch (step) {
  BarStep.day => statDate(date, DateFormat.MMMd),
  BarStep.month => statDate(date, DateFormat.yMMM),
  BarStep.year => statDate(date, DateFormat.y),
};

/// 柱子下面的字；放不下每个都写时返回空的。
String barTick(StatsReport report, int index) {
  final date = report.bars[index].date;
  if (report.step == BarStep.year) return '${date ~/ 10000}';
  if (report.step == BarStep.month) return '${date ~/ 100 % 100}';
  if (report.range.span == StatSpan.week) return statDate(date, (locale) => DateFormat('EEEEE', locale));
  final day = date % 100;
  return day == 1 || day % 5 == 0 ? '$day' : '';
}

/// 「晚上 11 点」。
String hourLabel(int hour) {
  final name = {'hour': hour > 12 ? hour - 12 : hour};
  return switch (hour) {
    0 => tr('半夜 12 点'),
    < 6 => tr('凌晨 {hour} 点', name),
    < 12 => tr('上午 {hour} 点', name),
    12 => tr('中午 12 点'),
    < 18 => tr('下午 {hour} 点', name),
    _ => tr('晚上 {hour} 点', name),
  };
}

/// 和上一段比的一句；没有可比的、差得很少是 null。
String? changeText(StatsReport report) {
  final previous = report.previous;
  if (previous == null) return null;
  final gap = report.totals.seconds - previous.seconds;
  if (gap.abs() < 60) return null;
  final time = {'time': statTime(gap.abs())};
  final more = gap > 0;
  switch (report.range.span) {
    case StatSpan.week:
      if (report.partial) return more ? tr('比上周同期多了 {time}', time) : tr('比上周同期少了 {time}', time);
      return more ? tr('比前一周多了 {time}', time) : tr('比前一周少了 {time}', time);
    case StatSpan.month:
      if (report.partial) return more ? tr('比上个月同期多了 {time}', time) : tr('比上个月同期少了 {time}', time);
      return more ? tr('比前一个月多了 {time}', time) : tr('比前一个月少了 {time}', time);
    case StatSpan.year || StatSpan.all:
      if (report.partial) return more ? tr('比去年同期多了 {time}', time) : tr('比去年同期少了 {time}', time);
      return more ? tr('比前一年多了 {time}', time) : tr('比前一年少了 {time}', time);
  }
}

/// 几句话的小结，最多四句。
List<String> summary(StatsReport report) {
  final music = report.kind == StatKind.music;
  final lines = <String>[];
  if (report.peakHour case final hour?) {
    final time = {'time': hourLabel(hour)};
    lines.add(music ? tr('最常在{time}听歌', time) : tr('最常在{time}看视频', time));
  }
  if (report.topItems.firstOrNull case final top? when top.plays >= 3) {
    lines.add(
      music
          ? tr('《{title}》放得最多，一共 {count} 遍', {'title': top.name, 'count': top.plays})
          : tr('《{title}》看得最久，用了 {time}', {'title': top.name, 'time': statTime(top.seconds)}),
    );
  }
  if (report.topArtists.firstOrNull case final top? when report.totals.artists >= 3) {
    final share = (top.seconds * 100 / report.totals.seconds).round();
    final params = {'percent': share, 'name': top.name};
    if (share >= 20) lines.add(music ? tr('有 {percent}% 的时间在听 {name}', params) : tr('有 {percent}% 的时间在看 {name}', params));
  }
  if (report.weekend case final times?) {
    if (times >= 1.4) {
      lines.add(music ? tr('周末听得比平时多') : tr('周末看得比平时多'));
    } else if (times <= .7) {
      lines.add(music ? tr('周末反而听得少') : tr('周末反而看得少'));
    }
  }
  if (report.busiest case final day? when report.totals.activeDays >= 3) {
    final params = {'date': statDate(day.date, DateFormat.MMMd), 'time': statTime(day.seconds)};
    lines.add(music ? tr('{date}听得最久，有 {time}', params) : tr('{date}看得最久，有 {time}', params));
  }
  return lines.take(4).toList();
}

String sourceName(String source) => switch (source) {
  'local' => tr('本地文件'),
  'bilibili' => tr('B站'),
  'mv' => 'MV',
  '' => tr('其他'),
  _ => MusicProvider.values.asNameMap()[source]?.label ?? source,
};

String percent(double part) => '${(part * 100).round()}%';
