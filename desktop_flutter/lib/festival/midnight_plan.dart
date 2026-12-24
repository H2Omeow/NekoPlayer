import '../domain/library.dart';

/// 零点那一刻要放什么：推荐的视频（[track] 是 null），或者自己选的歌和其中一句。
class MidnightPlan {
  const MidnightPlan({required this.year, this.track, this.at = Duration.zero, this.line = ''});

  /// 迎接的是哪一年；过了就作废。
  final int year;
  final Track? track;

  /// 这一刻正好放到零点。推荐的视频不用这个，以服务器给的为准。
  final Duration at;

  /// 选的那句歌词；没有歌词的是空。
  final String line;

  bool get video => track == null;

  Map<String, dynamic> toJson() => {
    'year': year,
    if (track != null) ...{'track': track!.toJson(), 'at': at.inMilliseconds, 'line': line},
  };

  static MidnightPlan? fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['year'] is! int) return null;
    final track = json['track'];
    if (track == null) return MidnightPlan(year: json['year'] as int);
    if (track is! Map<String, dynamic>) return null;
    return MidnightPlan(
      year: json['year'] as int,
      track: Track.fromJson(track),
      at: Duration(milliseconds: (json['at'] as num?)?.round() ?? 0),
      line: '${json['line'] ?? ''}',
    );
  }
}

/// 踩点的算法。[left] 是离零点还有多久，零点以后是负的；[at] 是该正好在零点放到的位置。
abstract final class MidnightTiming {
  /// 差这么一点看不出来，不值得跳一下。
  static const tolerance = Duration(milliseconds: 150);

  /// 现在应该放到哪里；还没到开始的时候是负的。
  static Duration position({required Duration at, required Duration left, double rate = 1}) => at - left * rate;

  /// 离该开始放还有多久；已经晚了是负的。
  static Duration untilStart({required Duration at, required Duration left, double rate = 1}) => left - at * (1 / rate);
}
