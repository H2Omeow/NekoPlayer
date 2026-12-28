import 'dart:convert';
import 'dart:math' as math;

import '../i18n/tr.dart';
import 'bili_client.dart';
import 'bili_replies.dart';
import 'bili_upload.dart';

// B 站私信。内容只留在内存里：不写日志，不存到本机。
// 安卓端 `data/bilibili/BiliMessages.kt` 是同一套解析，改一边要一起改。

const _host = 'https://api.vc.bilibili.com';

/// 文字私信的长度上限，按 UTF-8 字节算。
const messageMaxBytes = 2000;

/// 发出去多久以内可以撤回。
const messageRecallSeconds = 120;

/// 一个会话。
class MessageSession {
  const MessageSession(
    this.peer, {
    this.type = 1,
    this.name = '',
    this.face = '',
    this.unread = 0,
    this.pinned = false,
    this.muted = false,
    this.time = 0,
    this.last,
  });

  final int peer;

  /// 1 是用户，2 是粉丝团。
  final int type;
  final String name;
  final String face;
  final int unread;
  final bool pinned;
  final bool muted;

  /// 微秒，翻页也用它。
  final int time;
  final ChatMessage? last;

  bool get group => type == 2;
  (int, int) get id => (type, peer);

  MessageSession copyWith({String? name, String? face, int? unread, bool? pinned, bool? muted}) => MessageSession(
    peer,
    type: type,
    name: name ?? this.name,
    face: face ?? this.face,
    unread: unread ?? this.unread,
    pinned: pinned ?? this.pinned,
    muted: muted ?? this.muted,
    time: time,
    last: last,
  );
}

class ChatMessage {
  const ChatMessage({
    required this.seq,
    required this.key,
    required this.sender,
    required this.time,
    required this.content,
    this.recalled = false,
    this.auto = false,
  });

  final int seq;

  /// 撤回时要用的编号，很长，按文字存。
  final String key;
  final int sender;

  /// 秒。
  final int time;
  final ChatContent content;
  final bool recalled;
  final bool auto;

  ChatMessage get asRecalled =>
      ChatMessage(seq: seq, key: key, sender: sender, time: time, content: content, recalled: true, auto: auto);

  /// 会话列表里的一句话摘要。
  String get summary => recalled
      ? tr('撤回了一条消息')
      : switch (content) {
          ChatText(:final text) || ChatTip(:final text) => text,
          ChatPicture() => tr('[图片]'),
          ChatCard(:final title, :final text) => title.trim().isEmpty ? text : title,
          ChatRecall() => tr('撤回了一条消息'),
          ChatUnknown() => tr('暂不支持的消息'),
        };
}

sealed class ChatContent {
  const ChatContent();
}

class ChatText extends ChatContent {
  const ChatText(this.text);
  final String text;
}

class ChatPicture extends ChatContent {
  const ChatPicture(this.picture);
  final BiliPicture picture;
}

/// 视频、专栏、通知这类卡片；[bvid] 不为空时在软件里打开。
class ChatCard extends ChatContent {
  const ChatCard({
    required this.title,
    this.text = '',
    this.cover = '',
    this.url = '',
    this.bvid = '',
    this.action = '',
  });
  final String title;
  final String text;
  final String cover;
  final String url;
  final String bvid;
  final String action;
}

/// 居中显示的一行小字。
class ChatTip extends ChatContent {
  const ChatTip(this.text);
  final String text;
}

/// 撤回了哪一条，不单独显示。
class ChatRecall extends ChatContent {
  const ChatRecall(this.key);
  final String key;
}

class ChatUnknown extends ChatContent {
  const ChatUnknown();
}

/// 一页消息，按时间从早到晚。[emotes] 是表情名到图片，[minSeq] 是最早的序号，往上翻时用。
typedef MessagePage = ({List<ChatMessage> items, bool hasMore, Map<String, String> emotes, int minSeq});

sealed class OutgoingMessage {
  const OutgoingMessage();
}

class OutgoingText extends OutgoingMessage {
  const OutgoingText(this.text);
  final String text;
}

class OutgoingPicture extends OutgoingMessage {
  const OutgoingPicture(this.picture, this.format);
  final UploadedPicture picture;
  final String format;
}

class OutgoingRecall extends OutgoingMessage {
  const OutgoingRecall(this.key);
  final String key;
}

// ==================== 解析 ====================

/// 数字和文字都当文字读。
String _text(Object? value) => value is String ? value : (value is num ? '$value' : '');
Map _map(Object? value) => value is Map ? value : const {};
List<Map> _maps(Object? value) => value is List ? value.whereType<Map>().toList() : const [];
bool _flag(Object? value) => value == true || (value is num && value != 0);

Object? _decode(String raw) {
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}

ChatContent parseChatContent(int type, String raw) {
  final node = _map(_decode(raw));
  String text(String key) => _text(node[key]);
  String link(String value) {
    final url = normalizeUrl(value);
    return url.startsWith('https://') || url.startsWith('http://') ? url : '';
  }

  String lines(Iterable<String> parts) => parts.where((part) => part.trim().isNotEmpty).join('\n');
  String first(String a, String b) => a.trim().isEmpty ? b : a;
  ChatContent card(String title, {String text = '', String cover = '', String url = '', String bvid = '', String action = ''}) =>
      title.trim().isEmpty && text.trim().isEmpty
      ? const ChatUnknown()
      : ChatCard(title: title, text: text, cover: link(cover), url: link(url), bvid: first(bvid, _bvidOf(url)), action: action);

  switch (type) {
    case 1:
      return text('content').isEmpty ? const ChatUnknown() : ChatText(text('content'));
    case 2 || 6:
      final url = link(text('url'));
      return url.isEmpty
          ? const ChatUnknown()
          : ChatPicture(BiliPicture(url: url, width: asInt(node['width']), height: asInt(node['height'])));
    case 5:
      return ChatRecall(raw.trim().replaceAll('"', ''));
    case 7:
      return card(text('title'), text: first(text('headline'), text('author')), cover: text('thumb'), url: text('url'), bvid: text('bvid'));
    case 10:
      return card(
        text('title'),
        text: lines([text('text'), for (final part in _maps(node['modules'])) '${_text(part['title'])}：${_text(part['detail'])}']),
        url: text('jump_uri'),
        action: text('jump_text'),
      );
    case 11:
      return card(text('title'), text: first(_text(_map(node['attach_msg'])['content']), text('desc')), cover: text('cover'), bvid: text('bvid'));
    case 12:
      final images = node['image_urls'];
      return card(
        text('title'),
        text: text('summary'),
        cover: images is List && images.isNotEmpty ? _text(images.first) : '',
        url: text('rid').isEmpty ? '' : 'https://www.bilibili.com/read/cv${text('rid')}',
      );
    case 13:
      return card(first(text('title'), tr('[图片]')), cover: text('pic_url'), url: text('jump_url'));
    case 14:
      return card(text('title'), text: first(text('desc'), text('author')), cover: text('cover'), url: text('url'));
    case 16:
      final part = _maps(node['sub_cards']).firstOrNull ?? const {};
      return card(
        first(text('main_title'), _text(part['field1'])),
        text: lines([for (final key in const ['field1', 'field2', 'field3', 'field4']) _text(part[key])]),
        cover: _text(part['cover_url']),
        url: _text(part['jump_url']),
      );
    case 18:
      // 正文是「写着 JSON 数组的字符串」
      final inner = _decode(text('content'));
      final tip = inner is List ? _maps(inner).map((part) => _text(part['text'])).join() : text('content');
      return tip.trim().isEmpty ? const ChatUnknown() : ChatTip(tip);
    case >= 301 && <= 306:
      return text('content').trim().isEmpty ? const ChatUnknown() : ChatTip(text('content'));
    default:
      return const ChatUnknown();
  }
}

String _bvidOf(String url) => RegExp(r'bilibili\.com/video/(BV[0-9A-Za-z]{10})').firstMatch(url)?.group(1) ?? '';

ChatMessage? _parseMessage(Object? raw) {
  final node = _map(raw);
  if (asInt(node['msg_seqno']) == 0 && asInt(node['timestamp']) == 0) return null;
  final status = asInt(node['msg_status']);
  // 2 是系统撤回，不该让人看见
  if (status == 2) return null;
  final source = asInt(node['msg_source']);
  return ChatMessage(
    seq: asInt(node['msg_seqno']),
    key: _text(node['msg_key']),
    sender: asInt(node['sender_uid']),
    time: asInt(node['timestamp']),
    content: parseChatContent(asInt(node['msg_type']), _text(node['content'])),
    recalled: status == 1,
    auto: source >= 8 && source <= 11,
  );
}

Map<String, String> _parseEmotes(Map data) => {
  for (final item in _maps(data['e_infos']))
    if (_text(item['text']).isNotEmpty && _text(item['url']).isNotEmpty)
      _text(item['text']): normalizeUrl(_text(item['url'])),
};

MessageSession? _parseSession(Map node) {
  final peer = asInt(node['talker_id']);
  if (peer == 0) return null;
  final type = math.max(1, asInt(node['session_type']));
  final group = type == 2;
  final account = _map(node['account_info']);
  return MessageSession(
    peer,
    type: type,
    name: group ? _text(node['group_name']) : _text(account['name']),
    face: normalizeUrl(group ? _text(node['group_cover']) : _text(account['pic_url'])),
    unread: math.max(asInt(node['unread_count']), asInt(node['biz_msg_unread_count'])),
    pinned: asInt(node['top_ts']) > 0,
    muted: _flag(node['is_dnd']),
    time: asInt(node['session_ts']),
    last: _parseMessage(node['last_msg']),
  );
}

/// 把新消息并进来：去重、排好序，「撤回」这种消息收起来，改成被撤回那条的状态。
List<ChatMessage> mergeMessages(List<ChatMessage> old, List<ChatMessage> fresh) {
  final all = <String, ChatMessage>{
    for (final message in [...old, ...fresh]) message.key.isEmpty ? 's${message.seq}' : message.key: message,
  };
  final recalled = {for (final message in all.values) if (message.content case ChatRecall(:final key)) key};
  return [
    for (final message in all.values)
      if (message.content is! ChatRecall) recalled.contains(message.key) ? message.asRecalled : message,
  ]..sort((a, b) => a.time != b.time ? a.time.compareTo(b.time) : a.seq.compareTo(b.seq));
}

// ==================== 接口 ====================

/// 网页端每次打开页面也是随机一个，只用来区分同一个人的几个窗口。
final String _deviceId = () {
  final random = math.Random.secure();
  final hex = [for (var i = 0; i < 32; i++) random.nextInt(16).toRadixString(16)].join().toUpperCase();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-4${hex.substring(13, 16)}-A${hex.substring(17, 20)}-${hex.substring(20)}';
}();

extension BiliMessages on BiliClient {
  Future<Map<String, dynamic>> _get(String url) async {
    final body = await getJson(url);
    if (asInt(body['code']) == -101) throw BiliException(tr('请先登录 B 站账号'), -101);
    return body;
  }

  /// 会话列表；[before] 用上一页最后一个会话的时间。
  Future<({List<MessageSession> items, bool hasMore})> messageSessions({int before = 0}) async {
    final end = before > 0 ? '&end_ts=$before' : '';
    final data = _map(
      (await _get(
        '$_host/session_svr/v1/session_svr/get_sessions?session_type=4&group_fold=1&unfollow_fold=0&sort_rule=2&size=20&build=0&mobi_app=web$end',
      ))['data'],
    );
    final sessions = [for (final item in _maps(data['session_list'])) ?_parseSession(item)];
    // 普通用户的名字和头像不在列表里，要另外问
    final people = await _userCards([
      for (final session in sessions)
        if (!session.group && session.name.isEmpty) session.peer,
    ]);
    return (
      items: [
        for (final session in sessions)
          people[session.peer] == null
              ? session
              : session.copyWith(name: people[session.peer]!.name, face: people[session.peer]!.face),
      ],
      hasMore: _flag(data['has_more']) && sessions.isNotEmpty,
    );
  }

  /// 名字取不到也能聊，所以不报错。
  Future<Map<int, ({String name, String face})>> _userCards(List<int> mids) async {
    if (mids.isEmpty) return const {};
    try {
      final body = await _get('$_host/account/v1/user/cards?uids=${mids.toSet().take(50).join(',')}');
      return {
        for (final item in _maps(body['data']))
          asInt(item['mid']): (name: _text(item['name']), face: normalizeUrl(_text(item['face']))),
      };
    } catch (_) {
      return const {};
    }
  }

  /// 从 UP 主页进来时还没有会话：没聊过也能打开。
  Future<MessageSession> messageSession(int peer) async {
    Map? detail;
    try {
      detail = _map(
        (await _get('$_host/session_svr/v1/session_svr/session_detail?talker_id=$peer&session_type=1&build=0&mobi_app=web'))['data'],
      );
    } on BiliException catch (error) {
      // 1000004 是从来没聊过
      if (error.code != 1000004) rethrow;
    }
    final session = (detail == null ? null : _parseSession(detail)) ?? MessageSession(peer);
    if (session.name.isNotEmpty) return session;
    final card = (await _userCards([peer]))[peer];
    return card == null ? session : session.copyWith(name: card.name, face: card.face);
  }

  /// 未读私信有几条（不算免打扰）。
  Future<int> messageUnread() async {
    final data = _map(
      (await _get(
        '$_host/session_svr/v1/session_svr/single_unread?unread_type=0&show_unfollow_list=1&show_dustbin=0&build=0&mobi_app=web',
      ))['data'],
    );
    return asInt(data['unfollow_unread']) + asInt(data['follow_unread']);
  }

  /// 一页消息：[before] 往上翻，[after] 只要更新的，都不给就是最新一页。
  Future<MessagePage> messages(MessageSession session, {int before = 0, int after = 0}) async {
    final range = before > 0
        ? '&end_seqno=$before'
        : after > 0
        ? '&begin_seqno=$after'
        : '';
    final data = _map(
      (await _get(
        '$_host/svr_sync/v1/svr_sync/fetch_session_msgs?talker_id=${session.peer}&session_type=${session.type}&size=20&sender_device_id=1&build=0&mobi_app=web$range',
      ))['data'],
    );
    final nodes = _maps(data['messages']);
    final min = asInt(data['min_seqno']);
    return (
      items: [for (final node in nodes.reversed) ?_parseMessage(node)],
      hasMore: _flag(data['has_more']) && nodes.isNotEmpty,
      emotes: _parseEmotes(data),
      minSeq: min > 0 || nodes.isEmpty ? min : nodes.map((node) => asInt(node['msg_seqno'])).reduce(math.min),
    );
  }

  /// 发文字、图片，或者撤回。只发给用户，不发到粉丝团。
  Future<void> sendMessage(int peer, OutgoingMessage message) async {
    final me = session.account.mid;
    final (type, content) = switch (message) {
      OutgoingText(:final text) => (1, jsonEncode({'content': text})),
      OutgoingPicture(:final picture, :final format) => (
        2,
        jsonEncode({
          'url': picture.url,
          'height': picture.height,
          'width': picture.width,
          'imageType': format,
          'original': 1,
          'size': picture.sizeKb,
        }),
      ),
      OutgoingRecall(:final key) => (5, key),
    };
    final url = await signUrl('$_host/web_im/v1/web_im/send_msg?w_sender_uid=$me&w_receiver_id=$peer&w_dev_id=$_deviceId');
    try {
      await postAction(url, {
        'msg[sender_uid]': '$me',
        'msg[receiver_id]': '$peer',
        'msg[receiver_type]': '1',
        'msg[msg_type]': '$type',
        'msg[msg_status]': '0',
        'msg[dev_id]': _deviceId,
        'msg[timestamp]': '${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
        'msg[new_face_version]': '1',
        'msg[content]': content,
        'from_firework': '0',
        'build': '0',
        'mobi_app': 'web',
        'csrf_token': session.csrf,
      });
    } on BiliException catch (error) {
      throw BiliException(messageError(error.code) ?? error.message, error.code);
    }
  }

  Future<void> _messageAction(String path, Map<String, String> fields) =>
      postAction('$_host/$path', {...fields, 'build': '0', 'mobi_app': 'web', 'csrf_token': session.csrf});

  Future<void> markMessagesRead(MessageSession session, int seq) => _messageAction(
    'session_svr/v1/session_svr/update_ack',
    {'talker_id': '${session.peer}', 'session_type': '${session.type}', 'ack_seqno': '$seq'},
  );

  Future<void> pinMessageSession(MessageSession session, {required bool pinned}) => _messageAction(
    'session_svr/v1/session_svr/set_top',
    // 0 是置顶，1 是取消
    {'talker_id': '${session.peer}', 'session_type': '${session.type}', 'op_type': pinned ? '0' : '1'},
  );

  Future<void> muteMessageSession(MessageSession session, {required bool muted}) => _messageAction(
    'link_setting/v1/link_setting/set_msg_dnd',
    {'uid': '${this.session.account.mid}', 'setting': muted ? '1' : '0', 'dnd_uid': '${session.peer}'},
  );
}

String? messageError(int code) => switch (code) {
  21007 => tr('消息太长了，删掉一些再发'),
  21015 => tr('B 站账号要先绑定手机号才能发私信'),
  21020 => tr('发得太快了，歇几秒再发'),
  21026 => tr('不能给自己发私信'),
  21035 => tr('这种消息暂时发不了'),
  21037 => tr('只能发 JPG、PNG、GIF 图片'),
  21041 => tr('发出去超过 2 分钟，不能撤回了'),
  21042 => tr('这条消息已经撤回了'),
  21046 => tr('发得太多了，24 小时后再发'),
  21047 => tr('对方回复或关注你之前，只能发 1 条消息'),
  25003 => tr('对方的隐私设置不允许发私信'),
  25005 => tr('你已经拉黑了对方，先解除再发'),
  _ => null,
};

/// 网页版的聊天页。
String messageWebPage(MessageSession session) =>
    session.group ? 'https://message.bilibili.com/#/whisper' : 'https://message.bilibili.com/#/whisper/mid${session.peer}';
