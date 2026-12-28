import '../domain/library.dart';

enum StatKind {
  music('m:'),
  video('v:');

  const StatKind(this.prefix);
  final String prefix;
}

/// 听过的歌或看过的视频，同一个月里只存一份。
class StatItem {
  const StatItem({required this.key, required this.name, this.artist = '', this.album = '', this.cover = '', this.source = '', this.track});

  factory StatItem.fromJson(Map<String, dynamic> json) => StatItem(
    key: json['i'] as String,
    name: json['n'] as String,
    artist: json['a'] as String? ?? '',
    album: json['b'] as String? ?? '',
    cover: json['c'] as String? ?? '',
    source: json['s'] as String? ?? '',
    track: json['g'] is Map<String, dynamic> ? json['g'] as Map<String, dynamic> : null,
  );

  /// `m:` 开头是歌，`v:` 开头是视频。
  final String key;
  final String name;

  /// 歌手或 UP 主。
  final String artist;
  final String album;
  final String cover;

  /// 音源；视频是 bilibili、mv 或 local。
  final String source;

  /// 点一下要能接着放：[Track] 存下来的样子。
  final Map<String, dynamic>? track;

  StatKind get kind => key.startsWith(StatKind.video.prefix) ? StatKind.video : StatKind.music;

  Track? get playable {
    try {
      return track == null ? null : Track.fromJson(track!);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
    'i': key,
    'n': name,
    if (artist.isNotEmpty) 'a': artist,
    if (album.isNotEmpty) 'b': album,
    if (cover.isNotEmpty) 'c': cover,
    if (source.isNotEmpty) 's': source,
    'g': ?track,
  };
}

/// 某一天里某一首：放了多久（秒）、几遍、放完几遍。
class Tally {
  Tally([this.seconds = 0, this.plays = 0, this.finished = 0]);
  int seconds;
  int plays;
  int finished;

  void add(Tally other) {
    seconds += other.seconds;
    plays += other.plays;
    finished += other.finished;
  }
}

class StatDay {
  final items = <String, Tally>{};

  /// 一天 24 小时里各放了多少秒。
  final hours = {for (final kind in StatKind.values) kind: List.filled(24, 0)};

  void add(String key, int hour, int seconds, int plays, int finished) {
    (items[key] ??= Tally()).add(Tally(seconds, plays, finished));
    hours[key.startsWith(StatKind.video.prefix) ? StatKind.video : StatKind.music]![hour.clamp(0, 23)] += seconds;
  }
}

/// 读出来的一段记录；日期写成 20261227 这样的数。
class StatsData {
  final items = <String, StatItem>{};
  final days = <int, StatDay>{};

  StatDay day(int date) => days[date] ??= StatDay();
}

/// 日期的加减。
abstract final class StatDates {
  static int of(DateTime at) => at.year * 10000 + at.month * 100 + at.day;
  static DateTime time(int date) => DateTime(date ~/ 10000, date ~/ 100 % 100, date % 100);
  static int plus(int date, int days) => of(DateTime(date ~/ 10000, date ~/ 100 % 100, date % 100 + days));

  /// [date] 要是某个月的 1 号。
  static int plusMonths(int date, int months) => of(DateTime(date ~/ 10000, date ~/ 100 % 100 + months, date % 100));

  /// [from] 到 [to] 差几天。
  static int between(int from, int to) =>
      DateTime.utc(to ~/ 10000, to ~/ 100 % 100, to % 100).difference(DateTime.utc(from ~/ 10000, from ~/ 100 % 100, from % 100)).inDays;

  /// 星期一是 0。
  static int weekday(int date) => time(date).weekday - 1;
}
