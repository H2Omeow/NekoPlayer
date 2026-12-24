import '../domain/library.dart';
import '../domain/lyric_aligner.dart';
import '../domain/subtitle_lyrics.dart';
import 'bili_client.dart';
import 'bili_music.dart';
import 'bili_subtitles.dart';

/// 给 B 站视频找歌词用的线索：B 站识别出的歌名，和自动生成的字幕。
///
/// 字幕也能直接当歌词用：时间一定对得上这个视频，只是自动生成的字可能听错。
class BiliLyricHints {
  const BiliLyricHints({this.title = '', this.artist = '', this.tracks = const []});

  /// 识别出的背景音乐；没认出来是空的。
  final String title;
  final String artist;

  /// 每种语言一份字幕。
  final List<List<SubtitleCue>> tracks;
}

Future<(BiliDetail, int)> _locate(BiliClient client, String mediaId) async {
  final target = parseBiliMediaId(mediaId);
  final detail = await client.detail(target.bvid);
  var cid = target.page == 1 ? detail.cid : 0;
  for (final part in detail.pages) {
    if (part.page == target.page) cid = part.cid;
  }
  return (detail, cid);
}

/// 直接用视频的字幕当歌词；没有字幕时是空的，取不到时抛出原因。
/// [partial] 表示更好的那份没取到，这是凑合用的。
Future<({List<LyricLine> lines, bool partial})> biliSubtitleLyrics(BiliClient client, String mediaId) async {
  final (detail, cid) = await _locate(client, mediaId);
  if (cid <= 0) return (lines: const <LyricLine>[], partial: false);
  Object? failure;
  for (final track in await biliSubtitles(client, bvid: detail.video.bvid, aid: detail.video.aid, cid: cid)) {
    try {
      final lines = subtitleLyrics(await biliSubtitleCues(client, track));
      if (lines.isNotEmpty) return (lines: lines, partial: failure != null);
    } catch (error) {
      failure ??= error;
    }
  }
  if (failure != null) throw failure;
  return (lines: const <LyricLine>[], partial: false);
}

Future<BiliLyricHints> biliLyricHints(BiliClient client, String mediaId, String songTitle) async {
  final (detail, cid) = await _locate(client, mediaId);
  if (cid <= 0) return const BiliLyricHints();
  final aid = detail.video.aid;
  final (music, tracks) = await (
    _orNull(() => _backgroundMusic(client, parseBiliMediaId(mediaId).bvid, aid, cid)),
    _orNull(() => _cues(client, detail.video.bvid, aid, cid)),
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

/// 最好的几份字幕，用来对时间；取不到的跳过。
Future<List<List<SubtitleCue>>> _cues(BiliClient client, String bvid, int aid, int cid) async {
  final tracks = await biliSubtitles(client, bvid: bvid, aid: aid, cid: cid);
  final found = await Future.wait([
    for (final track in tracks.take(3)) _orNull(() => biliSubtitleCues(client, track)),
  ]);
  return [
    for (final cues in found)
      if (cues != null && cues.isNotEmpty) cues,
  ];
}

Map<Object?, Object?> _map(Object? value) => value is Map ? value : const {};

Future<T?> _orNull<T>(Future<T?> Function() action) async {
  try {
    return await action();
  } catch (_) {
    return null;
  }
}
