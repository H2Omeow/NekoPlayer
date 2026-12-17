import '../domain/lyric_aligner.dart';
import 'bili_client.dart';
import 'bili_music.dart';

/// 给 B 站视频找歌词用的线索：B 站识别出的歌名，和自动生成的字幕。
///
/// 字幕里的字经常听错，只用来对时间，不直接当歌词显示。
class BiliLyricHints {
  const BiliLyricHints({this.title = '', this.artist = '', this.tracks = const []});

  /// 识别出的背景音乐；没认出来是空的。
  final String title;
  final String artist;

  /// 每种语言一份字幕。
  final List<List<SubtitleCue>> tracks;
}

Future<BiliLyricHints> biliLyricHints(BiliClient client, String mediaId, String songTitle) async {
  final target = parseBiliMediaId(mediaId);
  final detail = await client.detail(target.bvid);
  var cid = target.page == 1 ? detail.cid : 0;
  for (final part in detail.pages) {
    if (part.page == target.page) cid = part.cid;
  }
  if (cid <= 0) return const BiliLyricHints();
  final aid = detail.video.aid;
  final (music, tracks) = await (
    _orNull(() => _backgroundMusic(client, target.bvid, aid, cid)),
    _orNull(() => _subtitles(client, aid, cid)),
  ).wait;
  // 合集里一个视频好几首歌，识别出的背景音乐不一定是这一 P 的
  final fits =
      music != null &&
      (detail.pages.length <= 1 || biliTitleScore(biliSongTitles(songTitle), song: music.title, artist: music.artist) >= .5);
  return BiliLyricHints(title: fits ? music.title : '', artist: fits ? music.artist : '', tracks: tracks ?? const []);
}

Future<({String title, String artist})?> _backgroundMusic(BiliClient client, String bvid, int aid, int cid) async {
  final info = _map(
    _map((await client.getJson('https://api.bilibili.com/x/player/wbi/v2?aid=$aid&cid=$cid&bvid=$bvid', signed: true))['data'])['bgm_info'],
  );
  final id = '${info['music_id'] ?? ''}';
  if (!RegExp(r'^[A-Za-z0-9]{1,40}$').hasMatch(id)) return null;
  final data = _map(
    (await client.getJson('https://api.bilibili.com/x/copyright-music-publicity/bgm/detail?music_id=$id'))['data'],
  );
  final title = '${data['music_title'] ?? ''}'.trim();
  return title.isEmpty ? null : (title: title, artist: '${data['origin_artist'] ?? ''}'.trim());
}

Future<List<List<SubtitleCue>>> _subtitles(BiliClient client, int aid, int cid) async {
  final data = _map((await client.getJson('https://api.bilibili.com/x/v2/dm/view?type=1&oid=$cid&pid=$aid'))['data']);
  final rows = _map(data['subtitle'])['subtitles'];
  final urls = [
    if (rows is List)
      for (final row in rows) ?biliSubtitleUrl('${_map(row)['subtitle_url'] ?? ''}'),
  ];
  final tracks = <List<SubtitleCue>>[];
  for (final url in urls.take(3)) {
    final body = (await client.getJson(url, withLogin: false))['body'];
    final cues = [
      if (body is List)
        for (final cue in body)
          if (cue is Map && cue['from'] is num && cue['to'] is num)
            SubtitleCue((cue['from'] as num).toDouble(), (cue['to'] as num).toDouble(), '${cue['content'] ?? ''}'),
    ];
    if (cues.isNotEmpty) tracks.add(cues);
  }
  return tracks;
}

/// 字幕文件只认 B 站自己的服务器，统一走 https。
String? biliSubtitleUrl(String raw) {
  final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
  if (uri == null || !(uri.host.endsWith('.hdslb.com') || uri.host.endsWith('.bilibili.com'))) return null;
  return uri.replace(scheme: 'https').toString();
}

Map<Object?, Object?> _map(Object? value) => value is Map ? value : const {};

Future<T?> _orNull<T>(Future<T?> Function() action) async {
  try {
    return await action();
  } catch (_) {
    return null;
  }
}
