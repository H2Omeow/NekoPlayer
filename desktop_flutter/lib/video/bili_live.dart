import 'package:flutter/foundation.dart';

import '../i18n/tr.dart';
import 'bili_client.dart';
import 'bili_live_chat.dart';

const _live = 'https://api.live.bilibili.com';

/// 按「a.b.c」往里取，中间断了就是 null。
Object? dig(Object? root, String path) {
  var now = root;
  for (final key in path.split('.')) {
    now = switch (now) {
      Map() => now[key],
      List() => now.elementAtOrNull(int.tryParse(key) ?? -1),
      _ => null,
    };
  }
  return now;
}

String digText(Object? root, String path) => switch (dig(root, path)) {
  final String text => text,
  final num number => '$number',
  _ => '',
};

int digInt(Object? root, String path) => asInt(dig(root, path));

List<Object?> digList(Object? root, String path) => switch (dig(root, path)) {
  final List<Object?> list => list,
  _ => const [],
};

bool _flag(Object? root, String path) {
  final value = dig(root, path);
  return value == true || asInt(value) == 1;
}

String _image(Object? root, List<String> names) =>
    normalizeUrl(names.map((name) => digText(root, name)).firstWhere((url) => url.isNotEmpty, orElse: () => ''));

typedef LivePage<T> = ({List<T> items, bool hasMore});

// ==================== 直播列表 ====================

/// 列表里的一个直播间。
@immutable
class LiveCard {
  const LiveCard({
    required this.roomId,
    required this.title,
    required this.uname,
    this.uid = 0,
    this.cover = '',
    this.face = '',
    this.area = '',
    this.watched = '',
    this.online = 0,
    this.live = true,
  });

  final int roomId;
  final int uid;
  final String title;
  final String uname;
  final String cover;
  final String face;
  final String area;

  /// 「2.7万人看过」这样的现成说法；没有时用 [online]。
  final String watched;
  final int online;
  final bool live;
}

@immutable
class LiveArea {
  const LiveArea(this.id, this.name, [this.children = const []]);

  final int id;
  final String name;
  final List<LiveArea> children;
}

LiveCard parseLiveCard(Object? room, {String? watched}) => LiveCard(
  roomId: digInt(room, 'roomid'),
  uid: digInt(room, 'uid'),
  title: cleanTitle(digText(room, 'title')),
  uname: cleanTitle(digText(room, 'uname')),
  cover: _image(room, const ['user_cover', 'cover', 'room_cover', 'system_cover', 'keyframe']),
  face: _image(room, const ['face', 'uface']),
  area: const ['area_v2_name', 'area_name', 'area_name_v2', 'cate_name']
      .map((name) => cleanTitle(digText(room, name)))
      .firstWhere((name) => name.isNotEmpty, orElse: () => ''),
  watched: watched ?? digText(room, 'watched_show.text_large'),
  online: digInt(room, 'online'),
  live: dig(room, 'live_status') == null || digInt(room, 'live_status') == 1,
);

// ==================== 直播间 ====================

enum LiveStatus { offline, live, round }

LiveStatus _status(int code) => switch (code) {
  1 => LiveStatus.live,
  2 => LiveStatus.round,
  _ => LiveStatus.offline,
};

@immutable
class LiveRoom {
  const LiveRoom({
    required this.roomId,
    required this.uid,
    required this.title,
    required this.uname,
    this.face = '',
    this.cover = '',
    this.description = '',
    this.notice = '',
    this.status = LiveStatus.offline,
    this.startedAt = 0,
    this.parentArea = '',
    this.area = '',
    this.tags = const [],
    this.followers = 0,
    this.watched = '',
    this.online = 0,
    this.likes = 0,
    this.guards = 0,
    this.superChats = const [],
  });

  final int roomId;
  final int uid;
  final String title;
  final String uname;
  final String face;
  final String cover;
  final String description;
  final String notice;
  final LiveStatus status;

  /// 开播时间，秒；没开播是 0。
  final int startedAt;
  final String parentArea;
  final String area;
  final List<String> tags;
  final int followers;
  final String watched;
  final int online;
  final int likes;
  final int guards;
  final List<LiveSuperChat> superChats;

  String get areaText => {parentArea, area}.where((name) => name.isNotEmpty).join(' · ');
  String get link => liveLink(roomId);

  LiveRoom copyWith({String? title, String? parentArea, String? area, int? startedAt, int? followers}) => LiveRoom(
    roomId: roomId,
    uid: uid,
    title: title ?? this.title,
    uname: uname,
    face: face,
    cover: cover,
    description: description,
    notice: notice,
    status: status,
    startedAt: startedAt ?? this.startedAt,
    parentArea: parentArea ?? this.parentArea,
    area: area ?? this.area,
    tags: tags,
    followers: followers ?? this.followers,
    watched: watched,
    online: online,
    likes: likes,
    guards: guards,
    superChats: superChats,
  );
}

String liveLink(int roomId) => 'https://live.bilibili.com/$roomId';

List<String> _tags(String raw) => [
  for (final tag in raw.split(','))
    if (tag.trim().isNotEmpty) tag.trim(),
];

/// 简介是一小段网页：换行的标签变成换行，其余去掉。
String blockText(String html) => cleanTitle(
  html.replaceAll(RegExp(r'<br\s*/?>|</(p|div|li|h\d)>', caseSensitive: false), '\n'),
).replaceAll('&nbsp;', ' ').replaceAll('\u00A0', ' ').replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();

/// 「2026-12-27 18:01:42」是北京时间；没开播时是一串 0。
int beijingSeconds(String text) {
  final n = [for (final match in RegExp(r'\d+').allMatches(text)) int.parse(match[0]!)];
  if (n.length < 6 || n[0] == 0) return 0;
  return DateTime.utc(n[0], n[1], n[2], n[3], n[4], n[5]).millisecondsSinceEpoch ~/ 1000 - 8 * 3600;
}

LiveRoom parseLiveRoom(Object? data) => LiveRoom(
  roomId: digInt(data, 'room_info.room_id'),
  uid: digInt(data, 'room_info.uid'),
  title: digText(data, 'room_info.title'),
  uname: digText(data, 'anchor_info.base_info.uname'),
  face: normalizeUrl(digText(data, 'anchor_info.base_info.face')),
  cover: _image(data, const ['room_info.cover', 'room_info.keyframe']),
  description: blockText(digText(data, 'room_info.description')),
  notice: digText(data, 'news_info.content').trim(),
  status: _status(digInt(data, 'room_info.live_status')),
  startedAt: digInt(data, 'room_info.live_start_time'),
  parentArea: digText(data, 'room_info.parent_area_name'),
  area: digText(data, 'room_info.area_name'),
  tags: _tags(digText(data, 'room_info.tags')),
  followers: digInt(data, 'anchor_info.relation_info.attention'),
  watched: digText(data, 'watched_show.text_large'),
  online: digInt(data, 'room_info.online'),
  likes: digInt(data, 'like_info_v3.total_likes'),
  guards: digInt(data, 'guard_info.count'),
  superChats: [for (final item in digList(data, 'super_chat_info.message_list')) ?parseSuperChat(item)],
);

// ==================== 取流 ====================

/// 清晰度列表里的一档。
typedef LiveQuality = ({int qn, String name});

const liveBestQuality = 10000;

@immutable
class LivePlay {
  const LivePlay({required this.quality, required this.qualities, required this.lines, this.portrait = false});

  final int quality;
  final List<LiveQuality> qualities;

  /// 几条线路的地址，好用的排前面。
  final List<String> lines;
  final bool portrait;

  String get label => qualities.where((item) => item.qn == quality).firstOrNull?.name ?? '$quality';
}

/// 房间现在的状态和播放地址；[play] 为 null 就是没在播。
typedef LivePlayState = ({LiveStatus status, LivePlay? play, bool locked, bool encrypted});

LivePlayState parseLivePlay(Object? data) {
  final status = _status(digInt(data, 'live_status'));
  final locked = _flag(data, 'is_locked') || _flag(data, 'is_hidden');
  final encrypted = _flag(data, 'encrypted') && !_flag(data, 'pwd_verified');
  final playurl = dig(data, 'playurl_info.playurl');
  final streams = [
    for (final stream in digList(playurl, 'stream'))
      for (final format in digList(stream, 'format'))
        for (final codec in digList(format, 'codec'))
          (
            order: digText(stream, 'protocol_name') == 'http_stream'
                ? 0
                : digText(format, 'format_name') == 'ts'
                ? 1
                : 2,
            codec: codec,
          ),
  ];
  // H.264 到处都能放；直播里只有 H.265 的房间很少，实在没有才用
  final avc = streams.where((item) => digText(item.codec, 'codec_name') == 'avc').toList();
  final from = avc.isEmpty ? streams : avc;
  final usable = [for (var order = 0; order < 3; order++) ...from.where((item) => item.order == order)];
  final main = usable.firstOrNull?.codec;
  final lines = distinctUrls([
    for (final item in usable)
      for (final url in digList(item.codec, 'url_info'))
        digText(url, 'host') + digText(item.codec, 'base_url') + digText(url, 'extra'),
  ]).where((url) => url.startsWith('http')).toList();
  final names = {for (final item in digList(playurl, 'g_qn_desc')) digInt(item, 'qn'): digText(item, 'desc')};
  final qualities = {for (final qn in digList(main, 'accept_qn')) asInt(qn)}.toList()..sort((a, b) => b - a);
  return (
    status: status,
    play: lines.isEmpty
        ? null
        : LivePlay(
            quality: digInt(main, 'current_qn'),
            qualities: [for (final qn in qualities) (qn: qn, name: names[qn] ?? '$qn')],
            lines: lines,
            portrait: _flag(data, 'is_portrait'),
          ),
    locked: locked,
    encrypted: encrypted,
  );
}

/// 轮播：主播没开播时房间里循环放自己的录像。[position] 是现在放到哪了。
typedef LiveRound = ({String bvid, int cid, String title, Duration position});

@immutable
class LiveRankUser {
  const LiveRankUser({required this.rank, required this.uid, required this.name, this.face = '', this.score = 0, this.guardLevel = 0});

  final int rank;
  final int uid;
  final String name;
  final String face;
  final int score;
  final int guardLevel;

  Object get key => uid != 0 ? uid : 'r$rank';
}

/// 接口没说能发多长时用的值，新号就是这么多。
const liveDanmakuLength = 20;

class BiliLiveApi {
  const BiliLiveApi(this.client);

  final BiliClient client;

  /// 只要 `data`；没登录时说清楚，不当成空的。
  Future<Object?> _data(String url, {bool signed = false}) async {
    final body = await client.getJson(url, signed: signed);
    if (asInt(body['code']) == -101) throw const BiliException('请先登录 B 站账号', -101);
    return body['data'];
  }

  Future<List<LiveArea>> areas() async => [
    for (final parent in digList({'list': await _data('$_live/room/v1/Area/getList?need_entrance=1&parent_id=0')}, 'list'))
      if (digInt(parent, 'id') != 0)
        LiveArea(digInt(parent, 'id'), digText(parent, 'name'), [
          for (final child in digList(parent, 'list'))
            if (digInt(child, 'id') != 0) LiveArea(digInt(child, 'id'), digText(child, 'name')),
        ]),
  ];

  /// 正在直播的房间，按人气排；两个分区都是 0 时是全站。
  Future<LivePage<LiveCard>> rooms({int parentArea = 0, int area = 0, int page = 1}) async {
    final data = await _data(
      '$_live/room/v3/area/getRoomList?platform=web&parent_area_id=$parentArea&area_id=$area'
      '&sort_type=online&page=$page&page_size=30',
    );
    final items = _cards(digList(data, 'list'));
    return (items: items, hasMore: items.isNotEmpty && page * 30 < digInt(data, 'count'));
  }

  Future<List<LiveCard>> recommend() async => _cards(
    digList(await _data('$_live/xlive/web-interface/v1/webMain/getMoreRecList?platform=web'), 'recommend_room_list'),
  );

  List<LiveCard> _cards(List<Object?> rooms) =>
      rooms.map(parseLiveCard).where((room) => room.roomId != 0).toList(growable: false);

  /// 关注的人里正在直播的。接口把开播的排在最前面，翻到没开播的就不用再翻了。
  Future<List<LiveCard>> following() async {
    final out = <int, LiveCard>{};
    for (var page = 1; page <= 5; page++) {
      final data = await _data(
        '$_live/xlive/web-ucenter/user/following?page=$page&page_size=10&ignoreRecord=1&hit_ab=true',
      );
      final rooms = [
        for (final room in digList(data, 'list'))
          parseLiveCard(
            room,
            watched: digText(room, 'text_small').isEmpty
                ? ''
                : tr('{count}人看过', {'count': digText(room, 'text_small')}),
          ),
      ];
      for (final room in rooms) {
        if (room.live && room.roomId != 0) out[room.roomId] = room;
      }
      if (rooms.isEmpty || rooms.any((room) => !room.live) || page >= digInt(data, 'totalPage')) break;
    }
    return out.values.toList();
  }

  /// 这个人正在直播的房间，没在播就是 null。
  Future<LiveCard?> roomOf(int mid) async {
    final room = dig(await _data('$_live/room/v1/Room/get_status_info_by_uids?uids[]=$mid'), '$mid');
    if (digInt(room, 'live_status') != 1) return null;
    return LiveCard(
      roomId: digInt(room, 'room_id'),
      uid: mid,
      title: digText(room, 'title'),
      uname: digText(room, 'uname'),
      cover: _image(room, const ['cover_from_user', 'keyframe']),
      face: _image(room, const ['face']),
      area: digText(room, 'area_v2_name'),
      online: digInt(room, 'online'),
    );
  }

  Future<LiveRoom> room(int id) async {
    try {
      final data = await _data('$_live/xlive/web-room/v1/index/getInfoByRoom?room_id=$id', signed: true);
      if (digInt(data, 'room_info.room_id') == 0) throw BiliException(tr('没有这个直播间'), -404);
      return parseLiveRoom(data);
    } catch (_) {
      // 完整的那个接口有时会拦；基本信息在老接口里也有。房间真的不存在时两边都会说
      try {
        return await _basicRoom(id);
      } catch (_) {}
      rethrow;
    }
  }

  Future<LiveRoom> _basicRoom(int id) async {
    final room = await _data('$_live/room/v1/Room/get_info?room_id=$id');
    if (digInt(room, 'room_id') == 0) throw BiliException(tr('没有这个直播间'), -404);
    Object? anchor;
    try {
      anchor = await _data('$_live/live_user/v1/UserInfo/get_anchor_in_room?roomid=$id');
    } catch (_) {
      // 少个名字和头像，画面照样能看
    }
    return LiveRoom(
      roomId: digInt(room, 'room_id'),
      uid: digInt(room, 'uid'),
      title: digText(room, 'title'),
      uname: digText(anchor, 'info.uname'),
      face: normalizeUrl(digText(anchor, 'info.face')),
      cover: _image(room, const ['user_cover', 'keyframe']),
      description: blockText(digText(room, 'description')),
      status: _status(digInt(room, 'live_status')),
      startedAt: beijingSeconds(digText(room, 'live_time')),
      parentArea: digText(room, 'parent_area_name'),
      area: digText(room, 'area_name'),
      tags: _tags(digText(room, 'tags')),
      followers: digInt(room, 'attention'),
      online: digInt(room, 'online'),
    );
  }

  Future<LivePlayState> play(int roomId, {int quality = liveBestQuality}) async => parseLivePlay(
    await _data(
      '$_live/xlive/web-room/v2/index/getRoomPlayInfo?room_id=$roomId&protocol=0,1&format=0,1,2&codec=0,1'
      '&qn=$quality&platform=web&ptype=8',
    ),
  );

  Future<LiveRound?> round(int roomId) async {
    final data = await _data('$_live/live/getRoundPlayVideo?room_id=$roomId');
    final bvid = digText(data, 'bvid');
    final cid = digInt(data, 'cid');
    if (bvid.isEmpty || cid <= 0) return null;
    return (bvid: bvid, cid: cid, title: digText(data, 'title'), position: Duration(seconds: digInt(data, 'play_time')));
  }

  // ==================== 弹幕服务器 ====================

  Future<LiveChatServer> chatServer(int roomId) async {
    final session = client.session;
    final saved = session.cookieValue('buvid3');
    final buvid = saved.isNotEmpty ? saved : RegExp('buvid3=([^;]*)').firstMatch(session.deviceCookie)?[1] ?? '';
    LiveChatServer from(Object? data, String hosts) => LiveChatServer(
      token: digText(data, 'token'),
      urls: [
        for (final host in digList(data, hosts))
          if (digText(host, 'host').isNotEmpty && digInt(host, 'wss_port') > 0)
            'wss://${digText(host, 'host')}:${digInt(host, 'wss_port')}/sub',
      ],
      uid: session.account.mid,
      buvid: buvid,
    );
    try {
      final data = await _data('$_live/xlive/web-room/v1/index/getDanmuInfo?id=$roomId&type=0', signed: true);
      final server = from(data, 'host_list');
      if (server.urls.isNotEmpty) return server;
    } catch (_) {
      // 换老接口再问
    }
    return from(await _data('$_live/room/v1/Danmu/getConf?room_id=$roomId&platform=pc&player=web'), 'host_server_list');
  }

  // ==================== 互动 ====================

  /// 我在这个房间里能发多长的弹幕。
  Future<int> danmakuLength(int roomId) async {
    if (!client.session.account.isLogin) return liveDanmakuLength;
    final data = await _data('$_live/xlive/web-room/v1/index/getInfoByUser?room_id=$roomId&from=0', signed: true);
    final length = digInt(data, 'property.danmu.length');
    return length > 0 ? length : liveDanmakuLength;
  }

  Future<void> send(int roomId, String text) async {
    final message = await client.postForMessage('$_live/msg/send', {
      'msg': text,
      'roomid': '$roomId',
      'rnd': '${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
      'color': '16777215',
      'fontsize': '25',
      'mode': '1',
      'bubble': '0',
      'csrf_token': client.session.csrf,
    });
    // 被拦下来的弹幕也返回成功，只在 message 里留一个字母
    if (message == 'f') throw BiliException(tr('内容里有 B 站不让发的词'));
    if (message == 'k') throw BiliException(tr('内容里有主播屏蔽的词'));
  }

  Future<void> like(LiveRoom room, int times) => client.postAction(
    '$_live/xlive/app-ucenter/v1/like_info_v3/like/likeReportV3',
    {
      'click_time': '$times',
      'room_id': '${room.roomId}',
      'uid': '${client.session.account.mid}',
      'anchor_id': '${room.uid}',
    },
  );

  /// 能选的举报理由，由 B 站给。
  Future<List<String>> reportReasons(int roomId) async => [
    for (final tag in digList(
      await _data('$_live/xlive/web-ucenter/v1/report/GetReportPageInfo?room_id=$roomId'),
      'tags',
    ))
      if ('$tag'.isNotEmpty) '$tag',
  ];

  /// 返回 B 站给的结果说明，可能为空。
  Future<String> report(int roomId, String reason, String detail) async => digText(
    await client.postJson('$_live/xlive/xroom-extend/report/SendReport', {
      'room_id': roomId,
      'report_tag': reason,
      'report_reason': detail,
      'pic_url': '',
      'play_stream': '',
      'live_from': '',
    }),
    'toast',
  );

  // ==================== 榜单 ====================

  /// 高能榜：在线的人里贡献最多的。
  Future<List<LiveRankUser>> onlineRank(LiveRoom room) async => [
    for (final item in digList(
      await _data(
        '$_live/xlive/general-interface/v1/rank/queryContributionRank?ruid=${room.uid}&room_id=${room.roomId}'
        '&page=1&page_size=50&type=online_rank&switch=contribution_rank&platform=web',
      ),
      'item',
    ))
      LiveRankUser(
        rank: digInt(item, 'rank'),
        uid: digInt(item, 'uid'),
        name: digText(item, 'name'),
        face: _image(item, const ['face']),
        score: digInt(item, 'score'),
        guardLevel: digInt(item, 'guard_level'),
      ),
  ];

  /// 大航海榜。前三名单独放着，只在第一页合进去。
  Future<LivePage<LiveRankUser>> guards(LiveRoom room, int page) async {
    final data = await _data(
      '$_live/xlive/app-room/v2/guardTab/topListNew?roomid=${room.roomId}&page=$page&ruid=${room.uid}'
      '&page_size=20&typ=5&platform=web',
    );
    return (
      items: [
        for (final item in [if (page == 1) ...digList(data, 'top3'), ...digList(data, 'list')])
          LiveRankUser(
            rank: digInt(item, 'rank'),
            uid: digInt(item, 'uinfo.uid'),
            name: digText(item, 'uinfo.base.name'),
            face: _image(item, const ['uinfo.base.face']),
            guardLevel: digInt(item, 'uinfo.guard.level'),
          ),
      ],
      hasMore: page < digInt(data, 'info.page'),
    );
  }
}
