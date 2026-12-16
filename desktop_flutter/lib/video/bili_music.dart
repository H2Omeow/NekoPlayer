import '../domain/library.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'bili_client.dart';
import 'bili_episodes.dart';
import 'bili_playback.dart';

/// B 站视频当音乐播放。
///
/// 音频只从 B 站自己的接口取，不经过任何聚合音源；存储上沿用以前「B站」音源的标记
/// （`animemusic-bilibili` + BV 号），所以云同步、旧版本和以前收藏过的歌都认得。
const biliMusicProvider = MusicProvider.gatewayBilibili;

/// 存在歌单里的编号：第 1P 是 BV 号，第 2P 起是「BV号_p2」。
String biliMediaId(String bvid, int page) => page > 1 ? '${bvid}_p$page' : bvid;

({String bvid, int page}) parseBiliMediaId(String id) {
  final match = RegExp(r'^(.+?)_p(\d+)$').firstMatch(id);
  final page = int.tryParse(match?.group(2) ?? '') ?? 1;
  return match == null ? (bvid: id, page: 1) : (bvid: match.group(1)!, page: page < 1 ? 1 : page);
}

/// 走本机 B 站客户端的歌。脚本插件自己声明的来源仍归插件管。
bool isBiliSong(OnlineSong song) => song.provider == biliMusicProvider && song.pluginSource?.scripted != true;

/// 把视频的一个分 P 变成歌单里的一首歌。[multiPart] 为真时标题写成「分P名 - 视频标题」。
Track biliTrack(BiliVideo video, {BiliPart? part, bool multiPart = false}) {
  final id = biliMediaId(video.bvid, part?.page ?? 1);
  final partTitle = part?.title.trim() ?? '';
  final album = tr('B站视频');
  return Track.fromOnline(
    OnlineSong(
      provider: biliMusicProvider,
      id: id,
      hash: id,
      title: multiPart && partTitle.isNotEmpty ? '$partTitle - ${video.title}' : video.title,
      artist: video.upName,
      album: album,
      // 安卓端把这个字段当专辑名显示，写成一样的，同步过去才不会空着
      albumId: album,
      artwork: normalizeUrl(video.cover),
    ),
  );
}

/// 各档音频在软件里的音质编号，从低到高。
const _audioQualities = {30216: '64k', 30232: '128k', 30280: '192k', 30251: 'hires'};
const _qualityOrder = ['64k', '128k', '192k', 'hires'];

/// 用户设置的音质偏好对应到 B 站有的档位。
String biliPreferredQuality(String preferred) => switch (preferred) {
  '64k' => '64k',
  'standard' || '128' || '128k' => '128k',
  'higher' || 'exhigh' || '192k' || '320' || '320k' => '192k',
  _ => 'hires',
};

/// 一路可以拿来当音乐放的声音。
class BiliAudioChoice {
  const BiliAudioChoice({required this.quality, required this.urls, this.format = 'm4a'});

  final String quality;

  /// 主地址在前，备用地址在后。
  final List<String> urls;
  final String format;
}

/// 取流结果里的全部音质，从低到高；没有 DASH 的老视频用 mp4 里的声音。
List<BiliAudioChoice> biliAudioChoices(BiliPlaySource source) {
  if (source.audioStreams.isEmpty) {
    // DASH 却没有音频流：这个视频本来就没有声音
    if (source.dash) return const [];
    return [BiliAudioChoice(quality: '128k', urls: source.videoUrls)];
  }
  final best = <String, BiliDashStream>{};
  for (final stream in source.audioStreams) {
    final quality = _audioQualities[stream.id];
    if (quality == null) continue;
    final known = best[quality];
    if (known == null || stream.bandwidth > known.bandwidth) best[quality] = stream;
  }
  if (best.isEmpty) {
    // 出现了没见过的音质编号：挑码率最高的，总比放不出来好
    final stream = pickDashAudio(source.audioStreams)!;
    return [BiliAudioChoice(quality: '128k', urls: stream.urls)];
  }
  return [
    for (final quality in _qualityOrder)
      if (best[quality] != null) BiliAudioChoice(quality: quality, urls: best[quality]!.urls),
  ];
}

/// 播放时的先后：先要偏好的档位，没有就往低找，再没有才往高找。
List<BiliAudioChoice> orderBiliAudio(List<BiliAudioChoice> choices, String preferred) {
  final wanted = _qualityOrder.indexOf(biliPreferredQuality(preferred));
  int rank(BiliAudioChoice choice) {
    final at = _qualityOrder.indexOf(choice.quality);
    return at <= wanted ? wanted - at : 100 + at;
  }

  return [...choices]..sort((a, b) => rank(a).compareTo(rank(b)));
}

/// 音乐播放器取 B 站音频用的来源。
class BiliMusicSource {
  BiliMusicSource({BiliClient? client, this.probe = probeBiliStream, DateTime Function()? clock})
    : client = client ?? BiliClient(),
      _clock = clock ?? DateTime.now;

  final BiliClient client;
  final Future<bool> Function(String url) probe;
  final DateTime Function() _clock;
  final _recent = <String, (DateTime, List<BiliAudioChoice>)>{};

  /// 检查下载音质时会对同一首歌连着问好几档，短时间内不重复请求。
  static const _keep = Duration(minutes: 5);

  /// B 站搜索每页 20 条，不满一页就是到底了。
  static const _searchPageSize = 20;

  /// 搜索视频，失败时给出能看懂的原因。
  Future<({List<BiliVideo> videos, bool hasMore})> searchVideos(String keyword, int page) async {
    try {
      await client.session.ensureLoaded();
      final videos = await client.search(keyword, page: page);
      return (videos: videos, hasMore: videos.length >= _searchPageSize);
    } on BiliException catch (failure) {
      throw MusicSearchException(
        failure.restricted ? _reason(failure) : tr('B 站搜索失败：{reason}', {'reason': failure.message}),
      );
    } catch (_) {
      throw MusicSearchException(tr('无法连接 B 站，请检查网络后重试。'));
    }
  }

  Future<SearchPage> search(String keyword, int page) async {
    final found = await searchVideos(keyword, page);
    return SearchPage(
      songs: [for (final video in found.videos) biliTrack(video).online!],
      hasMore: found.hasMore,
    );
  }

  Future<List<String>> suggestions(String keyword) async => [
    for (final item in await client.suggest(keyword)) item.value,
  ];

  Future<ResolvedAudio> resolve(OnlineSong song, String preferred, {bool exact = false}) async {
    final List<BiliAudioChoice> choices;
    try {
      choices = await _choices(song.id);
    } on BiliException catch (failure) {
      throw MusicSearchException(_reason(failure));
    } on MusicSearchException {
      rethrow;
    } catch (_) {
      throw MusicSearchException(tr('无法连接 B 站，请检查网络后重试。'));
    }
    if (choices.isEmpty) throw AudioUnavailableException(tr('这个 B 站视频没有声音。'));
    for (final choice in exact ? choices.where((item) => item.quality == preferred) : orderBiliAudio(choices, preferred)) {
      final url = await firstReachableUrl(choice.urls, probe);
      if (url == null) continue;
      return ResolvedAudio(
        Uri.parse(url),
        choice.quality,
        format: choice.format,
        // 播放时不能写死 Range（见 biliCdnHeaders 的说明）；下载从头取，带上更稳
        headers: {...biliCdnHeaders, if (exact) 'Range': 'bytes=0-'},
      );
    }
    _recent.remove(song.id);
    if (exact) throw AudioUnavailableException(tr('B 站没有提供这个音质。'));
    throw AudioUnavailableException(tr('B 站的音频地址暂时都连不上，请稍后重试。'));
  }

  Future<List<BiliAudioChoice>> _choices(String id) async {
    final cached = _recent[id];
    if (cached != null && _clock().difference(cached.$1) < _keep) return cached.$2;
    // 视频页可能还没打开过，登录信息要先读出来（Hi-Res 只给登录的会员）
    await client.session.ensureLoaded();
    final target = parseBiliMediaId(id);
    final detail = await client.detail(target.bvid);
    var cid = target.page == 1 ? detail.cid : 0;
    for (final part in detail.pages) {
      if (part.page == target.page) cid = part.cid;
    }
    if (cid <= 0) throw MusicSearchException(tr('这个视频没有第 {page} P，可能已被 UP 主删除。', {'page': target.page}));
    final choices = biliAudioChoices(await client.playUrl(target.bvid, cid));
    _recent[id] = (_clock(), choices);
    if (_recent.length > 50) _recent.remove(_recent.keys.first);
    return choices;
  }

  static String _reason(BiliException failure) {
    if (failure.restricted) return tr('B 站暂时限制了访问，请稍后重试，或登录 B 站账号后再试。');
    return switch (failure.code) {
      -404 || 62002 || 62004 || 62012 => tr('这个 B 站视频已经失效或被删除。'),
      -101 || -403 || -10403 || 87008 => tr('这个 B 站视频需要登录或权限才能播放。'),
      _ =>
        failure.message.isEmpty
            ? tr('B 站没有返回音频，请稍后重试。')
            : tr('B 站没有返回音频：{reason}', {'reason': failure.message}),
    };
  }
}

// ==================== 歌词匹配 ====================

/// 从视频标题里猜歌名：先看《》「」里的，再看去掉修饰词之后剩下的。
List<String> biliSongTitles(String title) {
  final out = <String>[];
  void add(String raw) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isNotEmpty && !out.contains(text)) out.add(text);
  }

  // 【】里通常是「4K 修复」「官方 MV」这类说明，不是歌名
  final bare = title.replaceAll(RegExp(r'【[^】]*】|\[[^\]]*\]'), ' ');
  for (final match in RegExp(r'《([^》]+)》|「([^」]+)」|『([^』]+)』').allMatches(bare)) {
    add(_stripDecorations(match.group(1) ?? match.group(2) ?? match.group(3) ?? ''));
  }
  add(_stripDecorations(bare.replaceAll(RegExp(r'[《》「」『』]'), ' ')));
  // 「分P名 - 视频标题」「歌手 - 歌名」：两边都可能是歌名
  final pieces = bare.split(RegExp(r'\s[-–—]\s'));
  if (pieces.length > 1) {
    for (final piece in pieces) {
      add(_stripDecorations(piece.replaceFirst(RegExp(r'^\s*\d{1,3}[.、_\s-]+'), '')));
    }
  }
  // 整个标题都在【】里时，去掉之后就什么都没了
  if (out.isEmpty) add(_stripDecorations(title.replaceAll(RegExp(r'[【】\[\]]'), ' ')));
  return out;
}

String _stripDecorations(String text) => text
    .replaceAll(RegExp(r'[（(][^）)]*[）)]'), ' ')
    .replaceAll(
      RegExp(
        r'官方|正式版|完整版|无损音质|无损|音质|高清|修复版?|双语|中字|字幕|动态歌词|歌词版?|现场版?|翻唱|'
        r'\b(?:official|music|video|audio|lyrics?|mv|live|hi-?res|4k|8k|1080p|60fps|flac|pv)\b',
        caseSensitive: false,
      ),
      ' ',
    )
    .replaceAll(RegExp(r'[|｜/]+|\s[-–—]\s*$|^\s*[-–—]\s'), ' ');

/// 候选歌曲和视频标题有多像，0–1；低于 0.5 就当没有歌词。
double biliTitleScore(List<String> titles, {required String song, required String artist}) {
  final name = _normalize(song.replaceAll(RegExp(r'[（(][^）)]*[）)]'), ''));
  if (name.isEmpty) return 0;
  var best = 0.0;
  for (final title in titles) {
    var text = _normalize(title);
    // 标题里常带歌手名（「周杰伦 晴天」），去掉再比
    for (final singer in artist.split(RegExp(r'[/、,&]|\s+feat\.?\s+'))) {
      final plain = _normalize(singer);
      if (plain.length > 1 && text != plain) text = text.replaceAll(plain, '');
    }
    if (text.isEmpty) continue;
    final double score;
    if (text == name) {
      score = 1;
    } else if (text.contains(name) || name.contains(text)) {
      final shorter = text.length < name.length ? text.length : name.length;
      final longer = text.length < name.length ? name.length : text.length;
      // 一个字的歌名到处都能对上，不算数
      score = shorter < 2 ? 0.3 : 0.4 + 0.5 * shorter / longer;
    } else {
      final letters = name.runes.toSet();
      score = text.runes.where(letters.contains).length / text.runes.length * 0.6;
    }
    if (score > best) best = score;
  }
  return best;
}

String _normalize(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'''[\s\-_·、，,。.！!？?（）()\[\]【】《》"'’“”：:;；~—～&]+'''), '');
