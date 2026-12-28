import 'dart:math';

import 'stats_data.dart';

enum StatSpan { week, month, year, all }

/// 看哪一段，两头都算。
class StatRange {
  const StatRange(this.span, this.from, this.to);

  /// [back] 是往前翻了几段；[first] 是最早有记录的那天，只有「全部」用得到。
  factory StatRange.of(StatSpan span, int back, int today, {int? first}) {
    switch (span) {
      case StatSpan.week:
        final from = StatDates.plus(today, -StatDates.weekday(today) - 7 * back);
        return StatRange(span, from, StatDates.plus(from, 6));
      case StatSpan.month:
        final from = StatDates.plusMonths(today ~/ 100 * 100 + 1, -back);
        return StatRange(span, from, StatDates.plus(StatDates.plusMonths(from, 1), -1));
      case StatSpan.year:
        final year = today ~/ 10000 - back;
        return StatRange(span, year * 10000 + 101, year * 10000 + 1231);
      case StatSpan.all:
        return StatRange(span, min(first ?? today, today), today);
    }
  }

  final StatSpan span;
  final int from;
  final int to;

  /// 用来比较的上一段。这一段还没过完时，只和上一段的同样天数比。
  StatRange? before(int today) {
    final StatRange previous;
    switch (span) {
      case StatSpan.all:
        return null;
      case StatSpan.week:
        previous = StatRange(span, StatDates.plus(from, -7), StatDates.plus(from, -1));
      case StatSpan.month:
        previous = StatRange(span, StatDates.plusMonths(from, -1), StatDates.plus(from, -1));
      case StatSpan.year:
        previous = StatRange(span, from - 10000, to - 10000);
    }
    if (today < from || today >= to) return previous;
    return StatRange(span, previous.from, min(previous.to, StatDates.plus(previous.from, StatDates.between(from, today))));
  }
}

/// 柱状图的一根：[date] 是那天，按月、按年时是那个月、那年的第一天。
typedef StatBar = ({int date, int seconds});

enum BarStep { day, month, year }

/// 排行里的一项。歌手和专辑没有 [item] 可放，[cover] 用他们听得最多的那首的。
class StatRank {
  const StatRank(this.name, this.detail, this.cover, this.seconds, this.plays, [this.item]);
  final String name;
  final String detail;
  final String cover;
  final int seconds;
  final int plays;
  final StatItem? item;
}

/// 合计的几个数，两段之间拿来比。
class StatTotals {
  const StatTotals({this.seconds = 0, this.plays = 0, this.finished = 0, this.items = 0, this.artists = 0, this.activeDays = 0});
  final int seconds;
  final int plays;
  final int finished;
  final int items;
  final int artists;
  final int activeDays;
}

class StatsReport {
  const StatsReport({
    required this.kind,
    required this.range,
    required this.totals,
    required this.previous,
    required this.partial,
    required this.streak,
    required this.bars,
    required this.step,
    required this.hours,
    required this.topItems,
    required this.topArtists,
    required this.topAlbums,
    required this.sources,
    required this.busiest,
    required this.weekend,
  });

  final StatKind kind;
  final StatRange range;
  final StatTotals totals;

  /// 上一段；没有可比的是 null。
  final StatTotals? previous;

  /// 上一段只算了同样的天数。
  final bool partial;
  final int streak;
  final List<StatBar> bars;
  final BarStep step;
  final List<int> hours;
  final List<StatRank> topItems;
  final List<StatRank> topArtists;
  final List<StatRank> topAlbums;

  /// 音源和时长，多的在前。
  final List<({String source, int seconds})> sources;
  final StatBar? busiest;

  /// 周末平均每天是平时的几倍；天数太少看不出来是 null。
  final double? weekend;

  bool get empty => totals.seconds == 0;

  /// 听完的占几成；一遍都没有是 null。
  double? get finishRate => totals.plays == 0 ? null : min(1, totals.finished / totals.plays);

  /// 最常听的那个小时。
  int? get peakHour {
    var best = 0;
    for (var hour = 1; hour < hours.length; hour++) {
      if (hours[hour] > hours[best]) best = hour;
    }
    return hours[best] > 0 ? best : null;
  }
}

/// 几个人合唱时每人都算。
List<String> splitArtists(String text) => text == 'AC/DC'
    ? [text]
    : {
        for (final name in text.split(RegExp('[/、;；]')))
          if (name.trim().isNotEmpty) name.trim(),
      }.toList();

const _top = 20;

/// 从记录里算出一页统计。安卓端 StatsReport.kt 是同一套算法，两边用同一份测试数据。
StatsReport statsReport(StatsData data, StatKind kind, StatRange range, int today) {
  final until = max(range.from, min(range.to, today));
  final merged = <String, Tally>{};
  final hours = List.filled(24, 0);
  final perDay = <int, int>{};
  for (final date in data.days.keys.toList()..sort()) {
    if (date < range.from || date > until) continue;
    final day = data.days[date]!;
    var seconds = 0;
    for (final MapEntry(:key, :value) in day.items.entries) {
      if (!key.startsWith(kind.prefix)) continue;
      seconds += value.seconds;
      (merged[key] ??= Tally()).add(value);
    }
    if (seconds == 0) continue;
    perDay[date] = seconds;
    for (var hour = 0; hour < 24; hour++) {
      hours[hour] += day.hours[kind]![hour];
    }
  }

  final artists = <String, _Group>{}, albums = <String, _Group>{};
  final sources = <String, int>{};
  // 时长一样时按编号排，每次打开顺序都一样
  final ranked = merged.entries.toList()..sort((a, b) => _order(a.value.seconds, b.value.seconds, a.key, b.key));
  for (final MapEntry(:key, :value) in ranked) {
    final item = data.items[key];
    if (item == null) continue;
    final names = splitArtists(item.artist);
    for (final name in names) {
      (artists[name] ??= _Group(name, '', item.cover)).add(value);
    }
    if (item.album.trim().isNotEmpty) {
      (albums['${item.album}\n${names.firstOrNull ?? ''}'] ??= _Group(item.album, item.artist, item.cover)).add(value);
    }
    sources[item.source] = (sources[item.source] ?? 0) + value.seconds;
  }
  final before = range.before(today);
  final previous = before == null ? null : _totals(data, kind, before.from, before.to);
  final (step, bars) = _bars(perDay, range, until);
  StatBar? busiest;
  for (final MapEntry(:key, :value) in perDay.entries) {
    if (value > (busiest?.seconds ?? 0)) busiest = (date: key, seconds: value);
  }
  return StatsReport(
    kind: kind,
    range: range,
    totals: _totals(data, kind, range.from, until),
    previous: (previous?.seconds ?? 0) > 0 ? previous : null,
    partial: before != null && range.to > today && today >= range.from,
    streak: _streak(perDay.keys),
    bars: bars,
    step: step,
    hours: hours,
    topItems: [
      for (final MapEntry(:key, :value) in ranked.take(_top))
        if (data.items[key] case final item?) StatRank(item.name, item.artist, item.cover, value.seconds, value.plays, item),
    ],
    topArtists: _rank(artists),
    topAlbums: _rank(albums),
    sources: [
      for (final MapEntry(:key, :value) in sources.entries.toList()..sort((a, b) => _order(a.value, b.value, a.key, b.key)))
        (source: key, seconds: value),
    ],
    busiest: busiest,
    weekend: _weekend(perDay, range.from, until),
  );
}

int _order(int first, int second, String a, String b) => first == second ? a.compareTo(b) : second.compareTo(first);

class _Group extends Tally {
  _Group(this.name, this.detail, this.cover);
  final String name;
  final String detail;
  final String cover;
}

List<StatRank> _rank(Map<String, _Group> groups) => [
  for (final group in (groups.values.toList()..sort((a, b) => _order(a.seconds, b.seconds, a.name, b.name))).take(_top))
    StatRank(group.name, group.detail, group.cover, group.seconds, group.plays),
];

StatTotals _totals(StatsData data, StatKind kind, int from, int to) {
  final sum = Tally();
  var active = 0;
  final keys = <String>{};
  for (final MapEntry(key: date, value: day) in data.days.entries) {
    if (date < from || date > to) continue;
    var any = false;
    for (final MapEntry(:key, :value) in day.items.entries) {
      if (!key.startsWith(kind.prefix)) continue;
      keys.add(key);
      sum.add(value);
      any = any || value.seconds > 0;
    }
    if (any) active++;
  }
  return StatTotals(
    seconds: sum.seconds,
    plays: sum.plays,
    finished: sum.finished,
    items: keys.length,
    artists: {for (final key in keys) ...splitArtists(data.items[key]?.artist ?? '')}.length,
    activeDays: active,
  );
}

/// 最长连着几天。
int _streak(Iterable<int> days) {
  var best = 0, run = 0, last = 0;
  for (final day in days) {
    run = last != 0 && StatDates.plus(last, 1) == day ? run + 1 : 1;
    best = max(best, run);
    last = day;
  }
  return best;
}

(BarStep, List<StatBar>) _bars(Map<int, int> perDay, StatRange range, int until) {
  final byMonth = <int, int>{};
  for (final MapEntry(:key, :value) in perDay.entries) {
    byMonth[key ~/ 100] = (byMonth[key ~/ 100] ?? 0) + value;
  }
  List<StatBar> months(int from, int to) => [
    for (var month = from ~/ 100 * 100 + 1; month <= to; month = StatDates.plusMonths(month, 1))
      (date: month, seconds: byMonth[month ~/ 100] ?? 0),
  ];
  switch (range.span) {
    case StatSpan.week || StatSpan.month:
      return (
        BarStep.day,
        [
          for (var day = range.from; day <= range.to; day = StatDates.plus(day, 1)) (date: day, seconds: perDay[day] ?? 0),
        ],
      );
    case StatSpan.year:
      return (BarStep.month, months(range.from, range.to));
    case StatSpan.all:
      final count = (until ~/ 10000 - range.from ~/ 10000) * 12 + until ~/ 100 % 100 - range.from ~/ 100 % 100 + 1;
      if (count <= 24) {
        // 刚用没几个月时补上前面的，不然只有孤零零一根
        return (BarStep.month, months(count < 6 ? StatDates.plusMonths(until ~/ 100 * 100 + 1, -5) : range.from, until));
      }
      return (
        BarStep.year,
        [
          for (var year = range.from ~/ 10000; year <= until ~/ 10000; year++)
            (
              date: year * 10000 + 101,
              seconds: byMonth.entries.fold(0, (sum, entry) => entry.key ~/ 100 == year ? sum + entry.value : sum),
            ),
        ],
      );
  }
}

double? _weekend(Map<int, int> perDay, int from, int until) {
  if (perDay.isEmpty) return null;
  final start = max(from, perDay.keys.first);
  final length = StatDates.between(start, until) + 1;
  if (length < 14) return null;
  var free = 0, freeDays = 0, busy = 0;
  for (var index = 0; index < length; index++) {
    final day = StatDates.plus(start, index);
    final seconds = perDay[day] ?? 0;
    if (StatDates.weekday(day) >= 5) {
      free += seconds;
      freeDays++;
    } else {
      busy += seconds;
    }
  }
  final busyDays = length - freeDays;
  if (busy == 0 || busyDays == 0 || freeDays == 0) return null;
  return (free / freeDays) / (busy / busyDays);
}
