import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_chat_log.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_danmaku_layer.dart';
import 'package:nekoplayer_desktop/video/bili_article.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_find.dart';
import 'package:nekoplayer_desktop/video/bili_live.dart';
import 'package:nekoplayer_desktop/video/bili_live_chat.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';

import 'live_fakes.dart';
import 'video_fakes.dart';

Uint8List json(Object? value) => utf8.encode(jsonEncode(value));

/// 版本 2：正文压缩过，里面是一串完整的包。
Uint8List packed(List<Uint8List> packets) {
  final body = zlib.encode([for (final packet in packets) ...packet]);
  final out = LivePacket.encode(LivePacket.message, body);
  ByteData.sublistView(out).setUint16(6, 2);
  return out;
}

Uint8List message(Object? value) => LivePacket.encode(LivePacket.message, json(value));

Map<String, dynamic> danmakuJson(String text, {String name = '夜***', int mode = 1, int color = 16777215, Object? emote}) => {
  'cmd': 'DANMU_MSG',
  'info': [
    [0, mode, 25, color, 1798368561826, 0, 0, '377cc29e', 0, 0, 0, '', 1, emote ?? '{}'],
    text,
    [0, name, 0, 0, 0, 10000, 1, ''],
    <Object>[],
    <Object>[],
    <Object>[],
    0,
    3,
  ],
};

LiveEvent? parse(Object? value) => parseLiveMessage(json(value));

void main() {
  group('数据包', () {
    test('头和正文按大端打包', () {
      final bytes = LivePacket.encode(LivePacket.auth, [1, 2, 3]);
      expect(bytes, [0, 0, 0, 19, 0, 16, 0, 1, 0, 0, 0, 7, 0, 0, 0, 1, 1, 2, 3]);
    });

    test('一次来几个包、压缩过的包都能拆开', () {
      final bytes = Uint8List.fromList([
        ...LivePacket.encode(LivePacket.authReply, json({'code': 0})),
        ...packed([message(danmakuJson('一')), message(danmakuJson('二'))]),
      ]);
      final frames = LivePacket.decode(bytes);
      expect(frames.map((frame) => frame.op), [8, 5, 5]);
      expect((parseLiveMessage(frames.last.body)! as LiveDanmaku).text, '二');
    });

    test('坏包不影响前面的，也不会死循环', () {
      final good = message(danmakuJson('好的'));
      final short = Uint8List.fromList([...good, 0, 0, 0, 0, 0, 16, 0, 1, 0, 0, 0, 5, 0, 0, 0, 1]);
      expect(LivePacket.decode(short), hasLength(1));
      final long = Uint8List.fromList([...good, ...good.take(30)]);
      expect(LivePacket.decode(long), hasLength(1));
      final broken = LivePacket.encode(LivePacket.message, [9, 9, 9]);
      ByteData.sublistView(broken).setUint16(6, 2);
      expect(LivePacket.decode(Uint8List.fromList([...broken, ...good])), hasLength(1));
      expect(LivePacket.decode(Uint8List(3)), isEmpty);
    });

    test('压缩包解开大得离谱时丢掉', () {
      expect(LivePacket.decode(packed([LivePacket.encode(5, Uint8List(9 * 1024 * 1024))])), isEmpty);
    });
  });

  group('消息', () {
    test('弹幕：颜色、位置、表情图和打码的名字', () {
      final event =
          parse(danmakuJson('哭哭', mode: 5, color: 0xFF0000, emote: {'url': 'http://i0.hdslb.com/a.png'}))!
              as LiveDanmaku;
      expect((event.name, event.text, event.mode, event.color), ('夜***', '哭哭', 5, 0xFF0000));
      expect(event.emote, 'https://i0.hdslb.com/a.png');
      expect(event.guardLevel, 3);
      expect(parse({...danmakuJson('带尾巴'), 'cmd': 'DANMU_MSG:4:0:2:2:2:0'}), isA<LiveDanmaku>());
      expect(parse(danmakuJson(' ')), isNull);
      expect(parse({'cmd': 'DANMU_MSG', 'info': 'x'}), isNull);
    });

    test('新版进场消息是二进制的', () {
      final event = parse({
        'cmd': 'INTERACT_WORD_V2',
        'data': {'pb': 'Egbmg7MqKioiAQEoATCEq4WqBziv2sPZBkDEgfq4qzRiAHjJztWLz9XF+hiaAQCyAVo='},
      });
      expect((event! as LiveEnter).name, '想***');
      expect(parse({'cmd': 'INTERACT_WORD_V2', 'data': {'pb': '???'}}), isNull);
    });

    test('礼物、大航海、人数、下播和提醒', () {
      final gift = parse({'cmd': 'SEND_GIFT', 'data': {'uname': '甲', 'giftName': '小花花', 'num': 3}})! as LiveGift;
      expect((gift.name, gift.gift, gift.count), ('甲', '小花花', 3));
      expect(parse({'cmd': 'GUARD_BUY', 'data': {'username': '乙', 'gift_name': '舰长'}}), isA<LiveGuard>());
      expect((parse({'cmd': 'WATCHED_CHANGE', 'data': {'text_large': '2.7万人看过'}})! as LiveWatched).text, '2.7万人看过');
      expect((parse({'cmd': 'ONLINE_RANK_COUNT', 'data': {'count': 8, 'online_count': 842}})! as LiveOnline).count, 842);
      expect((parse({'cmd': 'PREPARING', 'round': 1})! as LiveStopped).round, isTrue);
      expect((parse({'cmd': 'CUT_OFF', 'msg': '违规'})! as LiveNotice).cut, isTrue);
      expect((parse({'cmd': 'SUPER_CHAT_MESSAGE_DELETE', 'data': {'ids': [4]}})! as LiveSuperChatRemoved).ids, [4]);
      expect(parse({'cmd': 'STOP_LIVE_ROOM_LIST'}), isNull);
      expect(parseLiveMessage(utf8.encode('不是 JSON')), isNull);
    });
  });

  group('长连接', () {
    late HttpServer server;
    late List<List<LiveFrame>> received;
    late void Function(WebSocket socket, int connection) onOpen;

    setUp(() async {
      received = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        final frames = <LiveFrame>[];
        received.add(frames);
        final index = received.length;
        socket.listen((data) {
          final first = frames.isEmpty;
          frames.addAll(LivePacket.decode(Uint8List.fromList(data as List<int>)));
          if (first) onOpen(socket, index);
        });
      });
    });
    tearDown(() => server.close(force: true));

    LiveChat chatWith(List<LiveEvent> events, List<bool> connected, {Duration silence = const Duration(seconds: 70)}) {
      final chat = LiveChat(
        roomId: 5001,
        server: () async => LiveChatServer(token: '口令', urls: ['ws://127.0.0.1:${server.port}/sub']),
        onConnected: connected.add,
        onEvents: events.addAll,
        heartbeat: const Duration(milliseconds: 40),
        silence: silence,
      );
      addTearDown(chat.stop);
      return chat..start();
    }

    Future<void> until(bool Function() done) async {
      final limit = Stopwatch()..start();
      while (!done()) {
        if (limit.elapsed > const Duration(seconds: 8)) fail('等太久了');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('进房、心跳、收弹幕，断了自己重连', () async {
      onOpen = (socket, connection) {
        socket
          ..add(LivePacket.encode(LivePacket.authReply, json({'code': 0})))
          ..add(packed([message(danmakuJson('第 $connection 次'))]));
        if (connection == 1) Timer(const Duration(milliseconds: 400), socket.close);
      };
      final events = <LiveEvent>[];
      final connected = <bool>[];
      chatWith(events, connected);
      await until(() => events.length >= 2);
      expect(events.whereType<LiveDanmaku>().map((event) => event.text), ['第 1 次', '第 2 次']);
      expect(connected, [true, false, true]);
      final auth = received.first.first;
      expect(auth.op, LivePacket.auth);
      final hello = jsonDecode(utf8.decode(auth.body)) as Map;
      expect((hello['roomid'], hello['protover'], hello['key'], hello['uid']), (5001, 2, '口令', 0));
      expect(received.first.where((frame) => frame.op == LivePacket.heartbeat).length, greaterThan(2));
    });

    test('口令不对时不算进去，会再试', () async {
      onOpen = (socket, connection) =>
          socket.add(LivePacket.encode(LivePacket.authReply, json({'code': connection == 1 ? -101 : 0})));
      final connected = <bool>[];
      chatWith([], connected);
      await until(() => connected.contains(true));
      expect(connected, [false, true]);
    });

    test('对面没声音了也会重连', () async {
      onOpen = (socket, _) => socket.add(LivePacket.encode(LivePacket.authReply, json({'code': 0})));
      final connected = <bool>[];
      chatWith([], connected, silence: const Duration(milliseconds: 150));
      await until(() => connected.length >= 3);
      expect(connected.take(3), [true, false, true]);
    });

    test('重连越等越久，最多半分钟', () {
      expect(LiveChat.retryDelay(0), const Duration(milliseconds: 500));
      expect([for (var n = 1; n < 8; n++) LiveChat.retryDelay(n).inSeconds], [2, 4, 8, 16, 30, 30, 30]);
    });

    test('一下子来太多时先丢进场消息，弹幕留最新的', () async {
      onOpen = (_, _) {};
      final events = <LiveEvent>[];
      final chat = chatWith(events, []);
      chat.queue(const LiveEnter('甲'));
      for (var index = 0; index < 250; index++) {
        chat.queue(LiveDanmaku(name: '', text: '$index'));
      }
      await until(() => events.isNotEmpty);
      expect(events, hasLength(LiveChat.maxPending));
      expect(events.whereType<LiveEnter>(), isEmpty);
      expect((events.last as LiveDanmaku).text, '249');
    });
  });

  group('接口', () {
    test('取流：HTTP-FLV 的 H.264 排最前，HLS 垫底', () {
      final state = parseLivePlay(livePlayJson());
      expect(state.status, LiveStatus.live);
      expect(state.play!.lines, [
        'https://a.example.test/live/264.flv?sign=1',
        'https://b.example.test/live/264.flv?sign=2',
        'https://a.example.test/hls/1.m3u8?sign=1',
        'https://b.example.test/hls/1.m3u8?sign=2',
      ]);
      expect(state.play!.label, '超清');
      expect(state.play!.qualities.map((item) => item.qn), [10000, 400, 250]);
      final round = parseLivePlay(livePlayJson(status: 2));
      expect((round.status, round.play), (LiveStatus.round, null));
      expect(parseLivePlay(null).status, LiveStatus.offline);
    });

    test('房间信息：简介去掉标签，标签拆开', () {
      final room = parseLiveRoom(liveRoomJson);
      expect((room.roomId, room.uid, room.uname), (5001, 42, '猫耳机研究所'));
      expect(room.description, '每晚八点开播\n聊聊播放器和猫');
      expect(room.tags, ['编程', '音乐', '聊天']);
      expect(room.areaText, '生活 · 编程');
      expect((room.followers, room.likes, room.guards), (326000, 42587, 23));
      expect(room.superChats.single.text, '这首歌叫什么名字呀');
      expect(beijingSeconds('2026-12-27 18:01:42'), DateTime.utc(2026, 12, 27, 10, 1, 42).millisecondsSinceEpoch ~/ 1000);
      expect(beijingSeconds('0000-00-00 00:00:00'), 0);
    });

    test('完整的房间接口被拦时用老接口', () async {
      final client = FakeBiliClient();
      serveLive(client);
      client.routes['/xlive/web-room/v1/index/getInfoByRoom'] = (_) => throw const BiliException('被拦截', -352);
      client.routes['/room/v1/Room/get_info'] = (_) => {
        'code': 0,
        'data': {'room_id': 5001, 'uid': 42, 'title': '老接口', 'live_status': 1, 'live_time': '2026-12-27 18:01:42'},
      };
      client.routes['/live_user/v1/UserInfo/get_anchor_in_room'] = (_) => {
        'code': 0,
        'data': {
          'info': {'uname': '猫耳机研究所'},
        },
      };
      final room = await client.live.room(5001);
      expect((room.title, room.uname, room.status), ('老接口', '猫耳机研究所', LiveStatus.live));
    });

    test('关注的主播只要正在播的；榜单、UP 主的直播间', () async {
      final client = FakeBiliClient();
      serveLive(client);
      expect((await client.live.following()).map((room) => room.roomId), [5001, 5002, 5003]);
      expect((await client.live.roomOf(42))!.roomId, 5001);
      expect(await client.live.roomOf(43), isNull);
      final room = parseLiveRoom(liveRoomJson);
      final first = await client.live.guards(room, 1);
      expect((first.items.length, first.items.first.name, first.hasMore), (23, '船员 1', true));
      expect((await client.live.guards(room, 2)).items.map((user) => user.rank), [24, 25, 26]);
      expect((await client.live.onlineRank(room)).first.score, 9000);
      expect((await client.live.areas()).last.children.map((area) => area.name), ['陪伴学习', '编程', '科普']);
    });

    test('搜索各类结果', () async {
      final client = FakeBiliClient();
      serveLive(client);
      final asked = <Uri>[];
      final route = client.routes['/x/web-interface/wbi/search/type']!;
      client.routes['/x/web-interface/wbi/search/type'] = (uri) {
        asked.add(uri);
        return route(uri);
      };
      final rooms = await client.find.rooms('猫 & 狗', 1, 'online');
      expect((rooms.items.first.title, rooms.items.first.roomId, rooms.hasMore), ('猫的直播间 0', 5001, true));
      expect(asked.first.queryParameters['keyword'], '猫 & 狗');
      expect(asked.first.queryParameters['order'], 'online');
      final users = await client.find.users('猫', 2, '');
      expect((users.items.first.liveRoom, users.items[1].liveRoom, users.hasMore), (5001, 0, false));
      expect(asked.last.queryParameters.containsKey('order'), isFalse);
      final article = (await client.find.articles('猫', 1, 'click')).items.first;
      expect((article.id, article.title.startsWith('给猫听'), article.cover), (100, true, 'https://example.test/cover/0'));
      final season = (await client.find.seasons(SearchKind.film, '猫', 1)).items.first;
      expect((season.about, season.score, season.link), (
        '2002 · 日本 · 奇幻/冒险',
        '9.6',
        'https://www.bilibili.com/bangumi/play/ss33',
      ));
    });

    test('被风控时不说成没找到', () {
      final client = FakeBiliClient();
      client.routes['/x/web-interface/wbi/search/type'] = (_) => {
        'code': 0,
        'data': {'v_voucher': 'voucher'},
      };
      expect(client.find.users('猫', 1, ''), throwsA(isA<BiliException>()));
    });
  });

  group('专栏', () {
    test('新格式的段落', () {
      final article = parseArticle(100, articleJson['data']);
      expect((article.title, article.author, article.likes), ('给猫听的歌单', '声学小课堂', 1300));
      final blocks = article.blocks;
      expect((blocks[0] as ArticleWords).kind, ArticleText.heading);
      final spans = (blocks[1] as ArticleWords).spans;
      expect(spans[1].bold, isTrue);
      expect(spans[3].link, 'https://www.bilibili.com/video/BV1xx411c7mD');
      expect((blocks[2] as ArticlePicture).width, 1600);
      expect((blocks[3] as ArticleWords).kind, ArticleText.quote);
      expect((blocks[5] as ArticleWords).order, 2);
      expect(blocks.last, isA<ArticleCode>());
    });

    test('老格式的网页', () {
      final blocks = htmlBlocks(
        '<h1>标题</h1><p>第一段 <strong>粗</strong><br/>换行 &amp; <a href="javascript:alert(1)">坏链接</a></p>'
        '<figure><img data-src="//example.test/a.png" width="800" height="400"/><figcaption>说明</figcaption></figure>'
        '<ol><li><p>一</p></li><li><p>二</p></li></ol><ul><li>点</li></ul><blockquote>引用</blockquote><script',
      );
      expect((blocks[0] as ArticleWords).kind, ArticleText.heading);
      expect((blocks[1] as ArticleWords).spans.last.bold, isTrue);
      expect((blocks[2] as ArticleWords).plain, '换行 & 坏链接');
      expect((blocks[2] as ArticleWords).spans.every((span) => span.link.isEmpty), isTrue);
      final picture = blocks[3] as ArticlePicture;
      expect((picture.url, picture.width, picture.caption), ('https://example.test/a.png', 800, '说明'));
      expect(blocks.skip(4).take(3).map((block) => (block as ArticleWords).order), [1, 2, 0]);
      expect((blocks[7] as ArticleWords).kind, ArticleText.quote);
    });

    test('链接该在哪里打开', () {
      expect((biliTarget('https://www.bilibili.com/video/BV1xx411c7mD?p=2') as VideoTarget).bvid, 'BV1xx411c7mD');
      expect((biliTarget('https://www.bilibili.com/read/cv123') as ArticleTarget).id, 123);
      expect((biliTarget('https://www.bilibili.com/read/mobile/123') as ArticleTarget).id, 123);
      expect((biliTarget('https://live.bilibili.com/5001?from=x') as RoomTarget).id, 5001);
      expect(biliTarget('https://live.bilibili.com/p/eden'), isA<WebTarget>());
      expect(biliTarget('https://bilibili.com.example.test/video/BV1xx411c7mD'), isA<WebTarget>());
    });
  });

  group('聊天和弹幕', () {
    LiveDanmaku say(String text, {int mode = 1, int color = 0xFFFFFF}) =>
        LiveDanmaku(name: '甲', text: text, mode: mode, color: color);

    test('列表只留最近的，屏蔽词不进来，连着的礼物并成一行', () {
      final log = LiveChatLog();
      log.add([for (var index = 0; index < 500; index++) say('$index')]);
      expect(log.lines, hasLength(LiveChatLog.keep));
      expect(log.lines.last.id, 499);
      log.add([say('有广告')], blockWords: ['广告']);
      expect(log.lines.last.id, 499);
      log.add([const LiveGift('甲', '小花花', 1), const LiveGift('甲', '小花花', 2), const LiveGift('乙', '小花花', 1)]);
      expect((log.lines[LiveChatLog.keep - 2].event as LiveGift).count, 3);
      log.add([const LiveEnter('丙')]);
      expect(log.entered, '丙');
    });

    test('醒目留言置顶到时间、可以被撤回', () {
      final log = LiveChatLog();
      log.add([
        const LiveSuperChat(id: 1, name: '甲', text: '一', price: 30, endsAt: 100),
        const LiveSuperChat(id: 2, name: '乙', text: '二', price: 50, endsAt: 200),
      ]);
      expect(log.pinned.map((chat) => chat.id), [2, 1]);
      log.unpinExpired(100);
      expect(log.pinned.map((chat) => chat.id), [2]);
      log.add([const LiveSuperChatRemoved([2])]);
      expect(log.pinned, isEmpty);
      expect(log.lines, hasLength(1));
    });

    test('等着上屏的弹幕有上限，跟着弹幕设置走', () {
      const settings = DanmakuSettings();
      final queue = LiveDanmakuQueue()..offer(say('没人看'), settings);
      expect(queue.length, 0);
      var woken = 0;
      queue.onArrive = () => woken++;
      for (var index = 0; index < 200; index++) {
        queue.offer(say('$index'), settings);
      }
      expect(queue.length, LiveDanmakuQueue.maxWaiting);
      expect(queue.first!.item.content, '140');
      expect(woken, 200);
      queue
        ..clear()
        ..offer(say('顶部', mode: 5), settings.copyWith(showTop: false))
        ..offer(say('彩色', color: 0xFF0000), settings.copyWith(keepColor: false))
        ..offer(say('有广告'), settings.copyWith(blockWords: ['广告']))
        ..offer(say('关了'), settings.copyWith(enabled: false));
      expect(queue.length, 0);
    });

    test('后一条弹幕不会追上前一条', () {
      final lanes = LiveDanmakuLanes(count: 2, width: 1000, scrollMs: 8000);
      expect(lanes.scroll(0, 200), 0);
      expect(lanes.scroll(100, 200), 1);
      expect(lanes.scroll(200, 200), -1);
      // 前一条完全进来了，一样长的能跟上，长得多的会追上所以不行
      expect(lanes.scroll(2000, 1500), -1);
      expect(lanes.scroll(2000, 200), 0);
      expect(lanes.fixed(0, bottom: false), 0);
      expect(lanes.fixed(0, bottom: false), 1);
      expect(lanes.fixed(0, bottom: false), -1);
      expect(lanes.fixed(0, bottom: true), 0);
      expect(lanes.fixed(5000, bottom: false), 0);
    });
  });
}
