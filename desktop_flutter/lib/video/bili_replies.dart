import 'dart:convert';

import 'bili_client.dart';
import 'bili_upload.dart';

/// 评论里的一张图。
class BiliPicture {
  const BiliPicture({required this.url, this.width = 0, this.height = 0});

  final String url;
  final int width;
  final int height;

  double get aspect => width > 0 && height > 0 ? width / height : 1;
}

/// 一条评论，也用来表示楼中楼里的回复。
class BiliReply {
  const BiliReply({
    required this.rpid,
    required this.mid,
    required this.uname,
    required this.message,
    this.face = '',
    this.root = 0,
    this.level = 0,
    this.vip = false,
    this.emotes = const {},
    this.animatedEmotes = const {},
    this.pictures = const [],
    this.like = 0,
    this.liked = false,
    this.replyCount = 0,
    this.ctime = 0,
    this.location = '',
    this.upLiked = false,
    this.upReplied = false,
    this.replies = const [],
  });

  final int rpid;
  final int mid;
  final String uname;
  final String face;

  /// 楼中楼所在那一楼的 rpid；本身就是一楼时为 0。
  final int root;
  final int level;
  final bool vip;
  final String message;

  /// 表情名（带方括号）→ 图片地址。
  final Map<String, String> emotes;

  /// 有动图版的表情：名字 → 动图地址。
  final Map<String, String> animatedEmotes;
  final List<BiliPicture> pictures;
  final int like;
  final bool liked;
  final int replyCount;
  final int ctime;
  final String location;
  final bool upLiked;
  final bool upReplied;

  /// 接口随评论带回来的前几条回复。
  final List<BiliReply> replies;

  BiliReply copyWith({int? like, bool? liked, int? replyCount, List<BiliReply>? replies}) => BiliReply(
    rpid: rpid,
    mid: mid,
    uname: uname,
    message: message,
    face: face,
    root: root,
    level: level,
    vip: vip,
    emotes: emotes,
    animatedEmotes: animatedEmotes,
    pictures: pictures,
    like: like ?? this.like,
    liked: liked ?? this.liked,
    replyCount: replyCount ?? this.replyCount,
    ctime: ctime,
    location: location,
    upLiked: upLiked,
    upReplied: upReplied,
    replies: replies ?? this.replies,
  );
}

enum BiliReplySort {
  hot(3),
  latest(2);

  const BiliReplySort(this.mode);

  /// 接口参数 `mode`。
  final int mode;
}

class BiliReplyPage {
  const BiliReplyPage({
    required this.items,
    this.top = const [],
    this.next = 0,
    this.isEnd = true,
    this.total = 0,
    this.upMid = 0,
  });

  final List<BiliReply> items;

  /// 置顶评论；已经从 [items] 里去掉。
  final List<BiliReply> top;
  final int next;
  final bool isEnd;
  final int total;
  final int upMid;
}

class BiliReplyApi {
  const BiliReplyApi(this.client);

  final BiliClient client;

  /// 一条评论最多多少字，超过时服务端会拒绝。
  static const maxLength = 1000;
  static const pageSize = 20;

  Future<BiliReplyPage> page(int aid, {BiliReplySort sort = BiliReplySort.hot, int next = 0}) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/v2/reply/main?type=1&oid=$aid&mode=${sort.mode}&next=$next&ps=$pageSize',
    );
    _requireLogin(body);
    return parseReplyPage(body, first: next == 0);
  }

  /// 某一楼的全部回复，按时间先后。
  Future<({List<BiliReply> items, int total})> thread(int aid, int root, {int page = 1}) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/v2/reply/reply?type=1&oid=$aid&root=$root&pn=$page&ps=$pageSize',
    );
    _requireLogin(body);
    final data = body['data'] is Map ? body['data'] as Map : const {};
    return (
      items: _replies(data['replies']),
      total: asInt(data['page'] is Map ? (data['page'] as Map)['count'] : null),
    );
  }

  Future<void> like(int aid, int rpid, {required bool liked}) => client.postAction(
    'https://api.bilibili.com/x/v2/reply/action',
    {'type': '1', 'oid': '$aid', 'rpid': '$rpid', 'action': liked ? '1' : '0'},
  );

  /// 发评论；给了 [root] 和 [parent] 就是回复。返回服务端生成的新评论。
  Future<BiliReply> add(
    int aid,
    String message, {
    int root = 0,
    int parent = 0,
    List<UploadedPicture> pictures = const [],
  }) async {
    final data = await client.postAction('https://api.bilibili.com/x/v2/reply/add', {
      'type': '1',
      'oid': '$aid',
      'message': message,
      'plat': '1',
      if (root > 0) 'root': '$root',
      if (root > 0) 'parent': '${parent > 0 ? parent : root}',
      if (pictures.isNotEmpty)
        'pictures': jsonEncode([
          for (final picture in pictures)
            {
              'img_src': picture.url,
              'img_width': picture.width,
              'img_height': picture.height,
              'img_size': picture.sizeKb,
            },
        ]),
    });
    final reply = data['reply'];
    if (reply is Map) return parseReply(reply);
    // 发出去了但没带回评论内容：用已知的信息拼一条，别让用户以为没发成功
    final account = client.session.account;
    return BiliReply(
      rpid: asInt(data['rpid']),
      mid: account.mid,
      uname: account.name,
      face: account.face,
      message: message,
      pictures: [
        for (final picture in pictures) BiliPicture(url: normalizeUrl(picture.url), width: picture.width, height: picture.height),
      ],
      root: root,
      ctime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
  }

  void _requireLogin(Map<String, dynamic> body) {
    if (asInt(body['code']) == -101) throw const BiliException('请先登录 B 站账号', -101);
  }
}

BiliReplyPage parseReplyPage(Map<String, dynamic> body, {required bool first}) {
  final data = body['data'] is Map ? body['data'] as Map : const {};
  final cursor = data['cursor'] is Map ? data['cursor'] as Map : const {};
  final top = first ? _replies(data['top_replies']) : const <BiliReply>[];
  final pinned = {for (final reply in _replies(data['top_replies'])) reply.rpid};
  return BiliReplyPage(
    top: top,
    items: [
      for (final reply in _replies(data['replies']))
        if (!pinned.contains(reply.rpid)) reply,
    ],
    next: asInt(cursor['next']),
    isEnd: cursor['is_end'] != false,
    total: asInt(cursor['all_count']),
    upMid: asInt(data['upper'] is Map ? (data['upper'] as Map)['mid'] : null),
  );
}

List<BiliReply> _replies(Object? raw) => raw is List
    ? [
        for (final item in raw.whereType<Map>())
          if (asInt(item['rpid']) > 0) parseReply(item),
      ]
    : const [];

BiliReply parseReply(Map raw) {
  Map part(Map from, String key) => from[key] is Map ? from[key] as Map : const {};
  final member = part(raw, 'member');
  final content = part(raw, 'content');
  final action = part(raw, 'up_action');
  final pictures = content['pictures'];
  return BiliReply(
    rpid: asInt(raw['rpid']),
    root: asInt(raw['root']),
    mid: asInt(raw['mid'] ?? member['mid']),
    uname: asText(member['uname']),
    face: normalizeUrl(asText(member['avatar'])),
    level: asInt(part(member, 'level_info')['current_level']),
    vip: asInt(part(member, 'vip')['vipStatus']) == 1,
    message: cleanEntities(asText(content['message'])),
    emotes: {
      for (final entry in part(content, 'emote').entries)
        if (entry.value is Map && asText((entry.value as Map)['url']).isNotEmpty)
          '${entry.key}': normalizeUrl(asText((entry.value as Map)['url'])),
    },
    animatedEmotes: {
      for (final entry in part(content, 'emote').entries)
        if (entry.value is Map && asText((entry.value as Map)['gif_url']).isNotEmpty)
          '${entry.key}': normalizeUrl(asText((entry.value as Map)['gif_url'])),
    },
    pictures: [
      if (pictures is List)
        for (final picture in pictures.whereType<Map>())
          if (asText(picture['img_src']).isNotEmpty)
            BiliPicture(
              url: normalizeUrl(asText(picture['img_src'])),
              width: asInt(picture['img_width']),
              height: asInt(picture['img_height']),
            ),
    ],
    like: asInt(raw['like']),
    liked: asInt(raw['action']) == 1,
    replyCount: asInt(raw['rcount']),
    ctime: asInt(raw['ctime']),
    location: asText(part(raw, 'reply_control')['location']),
    upLiked: action['like'] == true,
    upReplied: action['reply'] == true,
    replies: _replies(raw['replies']),
  );
}

/// 评论正文里的 HTML 转义；`&lt;` 之类不是标签，不能用 [cleanTitle]（它会删掉尖括号里的字）。
String cleanEntities(String raw) => raw
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

/// 评论正文拆出来的一段：普通文字、表情图或可以点的时间。
sealed class ReplySegment {
  const ReplySegment(this.text);
  final String text;
}

class ReplyText extends ReplySegment {
  const ReplyText(super.text);
}

class ReplyEmote extends ReplySegment {
  const ReplyEmote(super.text, this.url);
  final String url;
}

class ReplyTime extends ReplySegment {
  const ReplyTime(super.text, this.position);
  final Duration position;
}

/// 时间点前后不能紧挨着数字或冒号（「目录：1:12」这样的中文冒号可以），「2025:12:16:30」这样的不是时间点。
final _replyToken = RegExp(r'\[[^\[\]\n]{1,32}\]|(?<![\d:.]|\d：)(?:(\d{1,2})[:：])?(\d{1,3})[:：]([0-5]\d)(?![\d:：])');

List<ReplySegment> replySegments(String message, Map<String, String> emotes) {
  final out = <ReplySegment>[];
  var start = 0;
  for (final match in _replyToken.allMatches(message)) {
    final token = match.group(0)!;
    ReplySegment? segment;
    if (token.startsWith('[')) {
      final url = emotes[token];
      if (url != null) segment = ReplyEmote(token, url);
    } else {
      final hours = int.tryParse(match.group(1) ?? '') ?? 0;
      final minutes = int.parse(match.group(2)!);
      if (match.group(1) == null || minutes < 60) {
        segment = ReplyTime(token, Duration(hours: hours, minutes: minutes, seconds: int.parse(match.group(3)!)));
      }
    }
    if (segment == null) continue;
    if (match.start > start) out.add(ReplyText(message.substring(start, match.start)));
    out.add(segment);
    start = match.end;
  }
  if (start < message.length) out.add(ReplyText(message.substring(start)));
  return out;
}
