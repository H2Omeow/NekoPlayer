import 'bili_client.dart';

/// UP 主主页头部。
class BiliSpaceCard {
  const BiliSpaceCard({
    required this.mid,
    required this.name,
    this.face = '',
    this.sign = '',
    this.banner = '',
    this.official = '',
    this.level = 0,
    this.fans = 0,
    this.attention = 0,
    this.archiveCount = 0,
    this.likes = 0,
    this.following = false,
  });

  final int mid;
  final String name;
  final String face;
  final String sign;
  final String banner;

  /// 认证说明，没有认证时为空。
  final String official;
  final int level;
  final int fans;
  final int attention;
  final int archiveCount;
  final int likes;
  final bool following;
}

enum BiliSpaceOrder {
  latest('pubdate', '最新发布'),
  played('click', '最多播放'),
  favorited('stow', '最多收藏');

  const BiliSpaceOrder(this.param, this.label);

  final String param;
  final String label;
}

/// 动态里带的链接：专栏、直播这类在软件里打不开的内容。
class BiliDynamicLink {
  const BiliDynamicLink({required this.title, this.desc = '', this.cover = '', this.url = ''});

  final String title;
  final String desc;
  final String cover;
  final String url;
}

class BiliDynamic {
  const BiliDynamic({
    required this.id,
    this.name = '',
    this.face = '',
    this.mid = 0,
    this.time = '',
    this.action = '',
    this.title = '',
    this.text = '',
    this.images = const [],
    this.video,
    this.link,
    this.origin,
    this.originMissing = false,
    this.recognized = true,
    this.forwards = 0,
    this.comments = 0,
    this.likes = 0,
  });

  final String id;
  final String name;
  final String face;
  final int mid;

  /// 接口给的发布时间文字（「昨天 12:30」）和动作（「投稿了视频」）。
  final String time;
  final String action;
  final String title;
  final String text;
  final List<BiliDynamicImage> images;
  final BiliVideo? video;
  final BiliDynamicLink? link;

  /// 转发的原动态；[originMissing] 表示原动态已经删掉了。
  final BiliDynamic? origin;
  final bool originMissing;

  /// 内容类型不认识时为 false：只显示文字，并给「在 B 站查看」。
  final bool recognized;
  final int forwards;
  final int comments;
  final int likes;

  String get webUrl => 'https://t.bilibili.com/$id';
}

class BiliDynamicImage {
  const BiliDynamicImage(this.url, {this.width = 0, this.height = 0});

  final String url;
  final int width;
  final int height;
}

class BiliSpaceApi {
  const BiliSpaceApi(this.client);

  final BiliClient client;

  Future<BiliSpaceCard> card(int mid) async => parseSpaceCard(
    await client.getJson('https://api.bilibili.com/x/web-interface/card?mid=$mid&photo=true'),
  );

  Future<({List<BiliVideo> items, int total})> videos(
    int mid, {
    int page = 1,
    BiliSpaceOrder order = BiliSpaceOrder.latest,
    String keyword = '',
  }) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/space/wbi/arc/search?mid=$mid&pn=$page&ps=30&order=${order.param}'
      '${keyword.trim().isEmpty ? '' : '&keyword=${Uri.encodeQueryComponent(keyword.trim())}'}',
      signed: true,
    );
    return parseSpaceVideos(body, mid);
  }

  Future<({List<BiliDynamic> items, String offset, bool hasMore})> dynamics(int mid, {String offset = ''}) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/space?host_mid=$mid'
      '&offset=${Uri.encodeQueryComponent(offset)}&timezone_offset=-480&features=itemOpusStyle',
    );
    final data = _map(body['data']);
    final items = data['items'];
    return (
      items: [
        if (items is List)
          for (final item in items.whereType<Map>()) parseDynamic(item),
      ],
      offset: '${data['offset'] ?? ''}',
      hasMore: data['has_more'] == true,
    );
  }
}

Map _map(Object? raw) => raw is Map ? raw : const {};

BiliSpaceCard parseSpaceCard(Map<String, dynamic> body) {
  final data = _map(body['data']);
  final card = _map(data['card']);
  if (card.isEmpty) throw const BiliException('UP 主信息获取失败');
  return BiliSpaceCard(
    mid: asInt(card['mid']),
    name: asText(card['name']),
    face: normalizeUrl(asText(card['face'])),
    sign: asText(card['sign']),
    banner: normalizeUrl(asText(_map(data['space'])['l_img'])),
    official: asText(_map(card['Official'])['title']),
    level: asInt(_map(card['level_info'])['current_level']),
    fans: asInt(card['fans'] ?? data['follower']),
    attention: asInt(card['attention']),
    archiveCount: asInt(data['archive_count']),
    likes: asInt(data['like_num']),
    following: data['following'] == true,
  );
}

({List<BiliVideo> items, int total}) parseSpaceVideos(Map<String, dynamic> body, int mid) {
  final data = _map(body['data']);
  final list = _map(data['list'])['vlist'];
  if (list is! List && data['v_voucher'] != null) throw const BiliException('请求被 B 站拦截', -352);
  return (
    items: [
      if (list is List)
        for (final item in list.whereType<Map>())
          if (asText(item['bvid']).isNotEmpty)
            BiliVideo(
              bvid: asText(item['bvid']),
              aid: asInt(item['aid']),
              title: cleanTitle(asText(item['title'])),
              cover: normalizeUrl(asText(item['pic'])),
              upName: asText(item['author']),
              upMid: asInt(item['mid']) > 0 ? asInt(item['mid']) : mid,
              durationSec: item['length'] is num ? asInt(item['length']) : parseDuration(asText(item['length'])),
              views: asInt(item['play']),
              danmakuCount: asInt(item['video_review']),
              pubdate: asInt(item['created']),
            ),
    ],
    total: asInt(_map(data['page'])['count']),
  );
}

/// 解析一条动态。认不出的类型只留文字，[BiliDynamic.recognized] 为 false。
BiliDynamic parseDynamic(Map raw) {
  final modules = _map(raw['modules']);
  final author = _map(modules['module_author']);
  final content = _map(modules['module_dynamic']);
  final stat = _map(modules['module_stat']);
  final major = _map(content['major']);
  final desc = asText(_map(content['desc'])['text']);

  var title = '';
  var text = desc;
  var recognized = true;
  var images = const <BiliDynamicImage>[];
  BiliVideo? video;
  BiliDynamicLink? link;
  final name = asText(author['name']);
  final mid = asInt(author['mid']);

  switch (asText(major['type'])) {
    case '' when major.isEmpty:
      break;
    case 'MAJOR_TYPE_ARCHIVE':
      final archive = _map(major['archive']);
      video = BiliVideo(
        bvid: asText(archive['bvid']),
        aid: asInt(archive['aid']),
        title: cleanTitle(asText(archive['title'])),
        cover: normalizeUrl(asText(archive['cover'])),
        upName: name,
        upMid: mid,
        durationSec: parseDuration(asText(archive['duration_text'])),
        views: countOf(_map(archive['stat'])['play']),
        danmakuCount: countOf(_map(archive['stat'])['danmaku']),
      );
    case 'MAJOR_TYPE_OPUS':
      final opus = _map(major['opus']);
      title = asText(opus['title']);
      final summary = asText(_map(opus['summary'])['text']);
      if (summary.isNotEmpty) text = summary;
      images = _images(opus['pics'], 'url');
    case 'MAJOR_TYPE_DRAW':
      images = _images(_map(major['draw'])['items'], 'src');
    case 'MAJOR_TYPE_ARTICLE':
      final article = _map(major['article']);
      final covers = article['covers'];
      link = BiliDynamicLink(
        title: asText(article['title']),
        desc: asText(article['desc']),
        cover: covers is List && covers.isNotEmpty ? normalizeUrl('${covers.first}') : '',
        url: normalizeUrl(asText(article['jump_url'])),
      );
    default:
      recognized = false;
  }
  if (video != null && video.bvid.isEmpty) video = null;

  final forwarded = asText(raw['type']) == 'DYNAMIC_TYPE_FORWARD' || raw.containsKey('orig');
  final origin = raw['orig'];
  return BiliDynamic(
    id: '${raw['id_str'] ?? ''}',
    name: name,
    face: normalizeUrl(asText(author['face'])),
    mid: mid,
    time: asText(author['pub_time']),
    action: asText(author['pub_action']),
    title: title,
    text: text,
    images: images,
    video: video,
    link: link,
    // 转发里的原动态只显示一层，原动态自己不会再带转发
    origin: origin is Map ? parseDynamic({...origin}..remove('orig')) : null,
    originMissing: forwarded && (origin is! Map || asText(origin['type']) == 'DYNAMIC_TYPE_NONE'),
    recognized: recognized,
    forwards: asInt(_map(stat['forward'])['count']),
    comments: asInt(_map(stat['comment'])['count']),
    likes: asInt(_map(stat['like'])['count']),
  );
}

List<BiliDynamicImage> _images(Object? raw, String key) => [
  if (raw is List)
    for (final item in raw.whereType<Map>())
      if (asText(item[key]).isNotEmpty)
        BiliDynamicImage(
          normalizeUrl(asText(item[key])),
          width: asInt(item['width']),
          height: asInt(item['height']),
        ),
];

/// 动态里的播放数是写好单位的文字（「12.3万」），换回数字再统一显示。
int countOf(Object? raw) {
  if (raw is num) return raw.toInt();
  final match = RegExp(r'^\s*([\d.]+)\s*([万亿]?)').firstMatch('${raw ?? ''}');
  if (match == null) return 0;
  final unit = switch (match.group(2)) {
    '万' => 10000,
    '亿' => 100000000,
    _ => 1,
  };
  return ((double.tryParse(match.group(1)!) ?? 0) * unit).round();
}
