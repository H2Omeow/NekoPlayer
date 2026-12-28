import '../domain/lyric_aligner.dart' show SubtitleCue;
import 'bili_client.dart';

/// 视频的一份字幕；内容等到要用时才下载。
///
/// 安卓端的 `BiliSubtitles.kt` 是同一套规则，改动时两边一起改。
class BiliSubtitle {
  const BiliSubtitle({required this.language, required this.name, required this.url, this.translated = false, this.cues});

  /// 语言代码，自动生成的带 `ai-` 前缀，如 `zh-Hans`、`ai-zh`。
  final String language;

  /// B 站给的名字，如「中文（自动生成）」。
  final String name;
  final String url;

  /// 从另一种语言机器翻译来的。
  final bool translated;

  /// 不是 B 站的（修正过的歌词、本机生成的），内容已经在手上。
  final List<SubtitleCue>? cues;

  /// 语言本身，不管是谁写的；繁体和简体分开。
  String get family {
    final code = language.toLowerCase().replaceFirst('ai-', '');
    return code.contains(RegExp('zh-(hant|tw|hk)')) ? 'zh-hant' : code.split('-').first;
  }

  /// 越小越好：人工的在前，其次是自动生成的，机器翻译的最后；一样时中文在前。
  int get _rank =>
      (translated ? 4 : 0) + (language.startsWith('ai-') ? 2 : 0) + (language.contains('zh') ? 0 : 1);
}

/// 这个视频有哪些字幕，好的在前。没有字幕时是空的，取不到时抛出原因。
Future<List<BiliSubtitle>> biliSubtitles(
  BiliClient client, {
  required String bvid,
  required int aid,
  required int cid,
}) async {
  Future<List<BiliSubtitle>> ask(String url, {bool signed = false}) async =>
      _parse(await client.getJson(url, signed: signed));
  Future<List<BiliSubtitle>> player() =>
      ask('https://api.bilibili.com/x/player/wbi/v2?aid=$aid&cid=$cid&bvid=$bvid', signed: true);
  final login = client.session.account.isLogin;
  final List<BiliSubtitle> found;
  try {
    // 弹幕接口不登录也给字幕
    found = await _twice(() => ask('https://api.bilibili.com/x/v2/dm/view?type=1&oid=$cid&pid=$aid'));
  } catch (_) {
    if (!login) rethrow;
    return player();
  }
  if (found.isNotEmpty || !login) return found;
  try {
    return await player();
  } catch (_) {
    return const [];
  }
}

List<BiliSubtitle> _parse(Map<String, dynamic> body) {
  final subtitle = _map(_map(body['data'])['subtitle']);
  final rows = subtitle['subtitles'];
  final found = <BiliSubtitle>[
    if (rows is List)
      for (final row in rows.map(_map))
        if (biliSubtitleUrl('${row['subtitle_url'] ?? ''}') case final url?)
          BiliSubtitle(
            language: '${row['lan'] ?? ''}',
            name: '${row['lan_doc'] ?? row['lan'] ?? ''}',
            url: url,
            translated: '${row['ai_type']}' == '1',
          ),
  ];
  final order = {for (final (index, track) in found.indexed) track: index};
  return found..sort((left, right) {
    final rank = left._rank.compareTo(right._rank);
    return rank != 0 ? rank : order[left]!.compareTo(order[right]!);
  });
}

/// 下载一份字幕，按时间排好。
Future<List<SubtitleCue>> biliSubtitleCues(BiliClient client, BiliSubtitle subtitle) => _twice(() async {
  final body = (await client.getJson(subtitle.url, withLogin: false))['body'];
  return [
    if (body is List)
      for (final cue in body)
        if (cue is Map && cue['from'] is num && cue['to'] is num)
          SubtitleCue((cue['from'] as num).toDouble(), (cue['to'] as num).toDouble(), '${cue['content'] ?? ''}'),
  ]..sort((left, right) => left.start.compareTo(right.start));
});

/// 想看 [family] 这种语言时放哪一份；没有这种语言就用最好的那份。
BiliSubtitle? pickSubtitle(List<BiliSubtitle> tracks, String family) =>
    tracks.where((track) => track.family == family).firstOrNull ?? tracks.firstOrNull;

/// [seconds] 时该显示的字；没有就是空的。[cues] 要按时间排好。
String subtitleAt(List<SubtitleCue> cues, double seconds) {
  var low = 0, high = cues.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (cues[middle].start <= seconds) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low > 0 && seconds < cues[low - 1].end ? cues[low - 1].text.trim() : '';
}

/// 字幕文件只认 B 站自己的服务器，统一走 https。
String? biliSubtitleUrl(String raw) {
  final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
  if (uri == null || !(uri.host.endsWith('.hdslb.com') || uri.host.endsWith('.bilibili.com'))) return null;
  return uri.replace(scheme: 'https').toString();
}

Map<Object?, Object?> _map(Object? value) => value is Map ? value : const {};

/// 偶尔失败一次很常见，再试一次。
Future<T> _twice<T>(Future<T> Function() action) async {
  try {
    return await action();
  } catch (_) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return action();
  }
}
