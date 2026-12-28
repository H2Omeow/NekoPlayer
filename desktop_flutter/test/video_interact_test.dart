import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/video/video_messages_state.dart';
import 'package:nekoplayer_desktop/video/advanced_danmaku.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_danmaku_send.dart';
import 'package:nekoplayer_desktop/video/bili_feedback.dart';
import 'package:nekoplayer_desktop/video/bili_messages.dart';
import 'package:nekoplayer_desktop/video/bili_replies.dart';
import 'package:nekoplayer_desktop/video/bili_upload.dart';
import 'package:nekoplayer_desktop/video/reply_locator.dart';
import 'package:nekoplayer_desktop/video/video_local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

const uploadPath = '/x/dynamic/feed/draw/upload_bfs';
const danmakuPath = '/x/v2/dm/post';
const messagePath = '/web_im/v1/web_im/send_msg';

Matcher refused(int code, String words) => throwsA(
  isA<BiliException>()
      .having((error) => error.code, 'code', code)
      .having((error) => error.message, 'message', contains(words)),
);

/// 只对着假的网络层核对请求和返回，一次都不真发。
void main() {
  late FakeBiliClient client;
  final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 1, 2, 3]);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    useAccount(member);
    client = FakeBiliClient();
  });
  tearDown(() => useAccount(guest));

  group('图片', () {
    test('传到图床，再放进评论', () async {
      final picture = await client.uploadPicture(jpeg);
      expect((client.uploads.single.field, client.uploads.single.mime), ('file_up', 'image/jpeg'));
      expect(client.postsTo(uploadPath).single, {'category': 'daily', 'biz': 'new_dyn'});
      expect(picture.url, 'http://example.test/up/1.jpg');
      final added = await client.replies.add(1, '看图', pictures: [picture]);
      final data = client.postsTo('/x/v2/reply/add').single;
      expect(jsonDecode(data['pictures']!), [
        {'img_src': 'http://example.test/up/1.jpg', 'img_width': 800, 'img_height': 600, 'img_size': 12.5},
      ]);
      expect(added.pictures, hasLength(1), reason: '服务端没带回内容时用已知的拼');
      await client.replies.add(1, '没有图');
      expect(client.postsTo('/x/v2/reply/add').last.containsKey('pictures'), isFalse);
    });

    test('格式不对、太大的不往外发', () async {
      await expectLater(client.uploadPicture(Uint8List.fromList('not a picture'.codeUnits)), refused(-1, '只能发'));
      await expectLater(client.uploadPicture(Uint8List(pictureMaxBytes + 3)..setAll(0, jpeg)), refused(-1, '太大'));
      expect(client.uploads, isEmpty);
    });

    test('认格式和动图看内容，不看扩展名', () {
      expect(pictureKind(gifBytes()), PictureKind.gif);
      expect(isAnimatedPicture(gifBytes()), isTrue);
      expect(isAnimatedPicture(gifBytes(frames: 1)), isFalse);
      expect(isAnimatedPicture(gifBytes().sublist(0, 25)), isFalse, reason: '截断的文件不能出错');
      Uint8List webp(int flags) => Uint8List.fromList([...'RIFF0000WEBPVP8X'.codeUnits, 10, 0, 0, 0, flags, 0, 0, 0]);
      expect(pictureKind(webp(0)), PictureKind.webp);
      expect((isAnimatedPicture(webp(0x12)), isAnimatedPicture(webp(0x10))), (true, false));
      expect(pictureKind(const []), isNull);
    });

    test('静止的 WebP 转成 PNG；动的 WebP 说明白', () async {
      Uint8List webp(int flags) => Uint8List.fromList([...'RIFF0000WEBPVP8X'.codeUnits, 10, 0, 0, 0, flags, 0, 0, 0]);
      expect(await uploadablePicture(webp(0), convert: (_) async => jpeg), jpeg);
      await expectLater(uploadablePicture(webp(2)), refused(-1, 'GIF'));
      await expectLater(uploadablePicture(jpeg, convert: (_) async => throw StateError('不用转')), completion(jpeg));
      await expectLater(
        uploadablePicture(Uint8List.fromList('hello'.codeUnits), convert: (_) async => null),
        refused(-1, '不是图片'),
      );
    });
  });

  test('举报评论带原因，只有「其他」带说明', () async {
    const path = '/x/v2/reply/report';
    await client.reportComment(1, 2, ReportReason.spoiler, detail: '不该带上');
    expect(client.postsTo(path).single, {'type': '1', 'oid': '1', 'rpid': '2', 'reason': '5'});
    await client.reportComment(1, 2, ReportReason.other, detail: '冒充官方');
    expect(client.postsTo(path).last['content'], '冒充官方');
    client.postFailure = const BiliException('x', 12008);
    await expectLater(client.reportComment(1, 2, ReportReason.ad), refused(12008, '已经举报过'));
  });

  test('不感兴趣分得清视频和 UP 主', () async {
    const video = BiliVideo(bvid: 'BV1', aid: 7, title: '', cover: '', upName: '', upMid: 8);
    await client.dislike(video, wholeUp: false);
    await client.dislike(video, wholeUp: true);
    final [one, up] = client.postsTo('/x/web-interface/feedback/dislike').toList();
    expect([one['reason_id'], one['id'], one['mid'], one['goto']], ['1', '7', '8', 'av']);
    expect(up['reason_id'], '4');
    expect(videoReportPage(video), 'https://www.bilibili.com/appeal/?avid=7&bvid=BV1');
  });

  group('弹幕', () {
    test('样式都带给接口，被限制时说人话', () async {
      const style = DanmakuStyle(color: 0xFE0302, mode: 5, size: 36);
      Future<int> send(DanmakuStyle style, {int? mode}) =>
          client.sendDanmaku(cid: 11, aid: 22, content: '你好', progressMs: 1500, style: style, mode: mode);
      await send(style);
      final data = client.postsTo(danmakuPath).single;
      expect(
        [for (final key in const ['oid', 'aid', 'msg', 'progress', 'mode', 'fontsize', 'color']) data[key]],
        ['11', '22', '你好', '1500', '5', '36', '16646914'],
      );
      expect(data.containsKey('colorful'), isFalse);
      await send(style.copyWith(gradient: true));
      expect(client.postsTo(danmakuPath).last['colorful'], '60001');
      await send(style, mode: AdvancedDanmaku.mode);
      expect(client.postsTo(danmakuPath).last['mode'], '7');
      for (final (code, words) in const [(36703, '太快'), (36706, '顶部'), (36708, '彩色'), (36709, '权限'), (36718, '大会员')]) {
        client.postFailure = BiliException('x', code);
        await expectLater(send(style), refused(code, words));
      }
    });

    test('高级弹幕权限：先查，确认后才花硬币', () async {
      const buy = '/x/dm/adv/buy';
      Future<AdvancedPermission> state(Map<String, dynamic> data) {
        client.routes['/x/dm/adv/state'] = (_) => {'code': 0, 'data': data};
        return client.advancedPermission(11);
      }

      final first = await state({'coins': 2, 'accept': true, 'hasBuy': false});
      expect((first.coins, first.requested, first.granted, first.open), (2, false, false, true));
      expect(client.postsTo(buy), isEmpty, reason: '只是查一下不能花钱');
      expect((await state({'coins': 2, 'confirm': 2, 'accept': true, 'hasBuy': true})).granted, isFalse);
      expect((await state({'coins': 2, 'confirm': 1, 'accept': true, 'hasBuy': true})).granted, isTrue);
      await client.requestAdvancedPermission(11);
      expect(client.postsTo(buy).single, {'cid': '11', 'mode': 'sp'});
      client.postFailure = const BiliException('x', -107);
      await expectLater(client.requestAdvancedPermission(11), refused(-107, '硬币不够'));
    });

    AdvancedDanmaku parse(String text) => AdvancedDanmaku.parse(text)!;

    test('读得懂网页编辑器写的', () {
      final d = parse('["0.1","0.2","1-0.5","4.5","第一行/n第二行","30","60","0.8",0.9,"1000","500",true,"SimHei",1]');
      expect(d.text, '第一行\n第二行');
      expect((d.from, d.to), (const Offset(.1, .2), const Offset(.8, .9)));
      expect([d.lifeMs, d.moveMs, d.delayMs], [4500, 1000, 500]);
      expect([d.alphaFrom, d.alphaTo, d.rotateZ, d.rotateY], [1, .5, 30, 60]);
      expect((d.outline, d.linear, d.font), (true, true, 'SimHei'));
    });

    test('整数是像素，小数是比例；缺的用默认，乱写的不要', () {
      final d = parse('[446,"589","1",2,"a",0,0,"1.0",1]');
      expect(d.from.dx, closeTo(446 / 891, 1e-6));
      expect(d.from.dy, closeTo(1, 1e-6));
      expect(d.to.dx, closeTo(1, 1e-6));
      expect(d.to.dy, closeTo(1 / 589, 1e-6));
      final short = parse('[0,0,"","","短的"]');
      expect((short.lifeMs, short.alphaTo, short.outline, short.to), (4500, 1, true, short.from));
      for (final bad in const ['', '普通弹幕', '{}', '[]', '[1,2,3]', '[0,0,"1-1",1,""]', '[0,0,"1-1",1,["a"]]']) {
        expect(AdvancedDanmaku.parse(bad), isNull, reason: bad);
      }
      expect(parse('[0,0,"1-1",99999,"a"]').lifeMs, AdvancedDanmaku.maxLifeMs);
    });

    test('等一会儿再动，透明度跟着时间变', () {
      const d = AdvancedDanmaku(
        text: 'a',
        from: Offset.zero,
        to: Offset(1, .5),
        alphaFrom: 0,
        alphaTo: 1,
        lifeMs: 4000,
        moveMs: 1000,
        delayMs: 500,
      );
      expect(d.positionAt(400), Offset.zero);
      expect(d.positionAt(1000), const Offset(.5, .25));
      expect(d.positionAt(3000), const Offset(1, .5));
      expect(d.alphaAt(2000), closeTo(.5, 1e-6));
    });

    test('沿路径匀速走；写出去能原样读回来', () {
      final d = parse('[0,0,"1-1",5,"a",0,0,0,0,1000,0,true,"",1,"M0,0L89.1,0L89.1,294.5"]');
      expect(d.path, hasLength(3));
      expect(d.positionAt(0), Offset.zero);
      expect(d.positionAt(500).dy, greaterThan(.1));
      expect(d.positionAt(1000).dy, closeTo(.5, 1e-3));

      const written = AdvancedDanmaku(
        text: '带"引号"\n换行',
        from: Offset(.25, .5),
        to: Offset(1.1, .75),
        alphaFrom: .2,
        alphaTo: .8,
        lifeMs: 3200,
        rotateZ: 90,
        rotateY: 45,
        moveMs: 1500,
        delayMs: 300,
        outline: false,
        font: 'SimSun',
        linear: false,
        path: [Offset(.25, .5), Offset(.5, .6), Offset(1.1, .75)],
      );
      final back = parse(written.encode());
      expect((back.text, back.lifeMs, back.moveMs, back.delayMs), (written.text, 3200, 1500, 300));
      expect((back.outline, back.linear, back.font, back.rotateZ, back.rotateY), (false, false, 'SimSun', 90, 45));
      for (final (a, b) in [(written.from, back.from), (written.to, back.to), (written.path[1], back.path[1])]) {
        expect((a - b).distance, lessThan(3e-3));
      }
      expect(back.encode(), written.encode());
    });

    test('画布比例不随窗口变', () {
      final wide = DanmakuStage(const Size(1782, 589));
      expect(wide.scale, closeTo(1, 1e-6));
      expect(wide.place(const Offset(1, 0)).dx, closeTo(445.5 + 891, 1e-6));
      expect(wide.ratioOf(wide.place(const Offset(.3, .7))).dx, closeTo(.3, 1e-6));
    });
  });

  group('回复定位', () {
    BiliReply reply(int id) => parseReply(replyJson(rpid: id)..['ctime'] = 1000 + id ~/ 3);

    Future<({int? page, int? index, int requests})> locate(int target, List<BiliReply> all, {int? count}) async {
      var requests = 0;
      final found = await locateReply(reply(target), count ?? all.length, (page) async {
        requests++;
        return (items: all.skip((page - 1) * 20).take(20).toList(), total: all.length);
      });
      return (page: found?.page, index: found?.index, requests: requests);
    }

    test('两千条里几次就找到', () async {
      final all = [for (var id = 1; id <= 2000; id++) reply(id)];
      for (final target in const [1, 20, 21, 999, 1000, 2000]) {
        final found = await locate(target, all);
        expect((found.page, found.index), ((target - 1) ~/ 20 + 1, (target - 1) % 20));
        expect(found.requests, lessThanOrEqualTo(8));
      }
      expect((await locate(95, all.take(100).toList(), count: 60)).page, 5, reason: '打开评论区以后又来了几十条');
      final missing = await locate(999, all.where((item) => item.rpid < 990 || item.rpid > 1010).toList());
      expect(missing.page, isNull);
      expect(missing.requests, lessThanOrEqualTo(9));
      expect((await locate(5, const [], count: 40)).page, isNull);
    });
  });

  group('私信', () {
    test('会话：没名字的另外问；没聊过的也能打开', () async {
      final page = await client.messageSessions();
      final [friend, muted, helper, group] = page.items;
      expect((friend.name, friend.pinned, friend.unread), ('猫耳机研究所', true, 3));
      expect(friend.last!.key, '7245963000000000009');
      expect((muted.muted, muted.last!.summary), (true, '[图片]'));
      expect((helper.name, helper.last!.summary), ('UP主小助手', '你的稿件审核通过了'));
      expect((group.group, group.name), (true, '猫耳机研究所粉丝团'));
      expect(client.requestsTo('/account/v1/user/cards').single.queryParameters['uids'], '42,301');
      final stranger = await client.messageSession(42);
      expect((stranger.name, stranger.peer), ('猫耳机研究所', 42));
      expect(await client.messageUnread(), 3);
    });

    test('消息从早到晚，撤回的变样子', () async {
      final page = await client.messages(const MessageSession(42), before: 50);
      expect(client.requests.last.queryParameters['end_seqno'], '50');
      expect(page.emotes, {'[doge]': 'https://example.test/emote/3'});
      ChatMessage message(int seq, ChatContent content) =>
          ChatMessage(seq: seq, key: '$seq', sender: 7, time: seq, content: content);
      final merged = mergeMessages(
        [message(1, const ChatText('a'))],
        [message(1, const ChatText('a')), message(2, const ChatText('b')), message(3, const ChatRecall('1'))],
      );
      expect(merged.map((item) => (item.key, item.recalled)), [('1', true), ('2', false)]);
    });

    test('每种消息都有得显示，认不出的说明', () {
      ChatCard card(int type, Object content) => parseChatContent(type, jsonEncode(content)) as ChatCard;
      expect((parseChatContent(1, '{"content":"你好"}') as ChatText).text, '你好');
      final video = card(7, {'title': '标题', 'author': '作者', 'thumb': 'http://i0.hdslb.com/c.jpg', 'bvid': 'BV1xx411c7mD'});
      expect((video.title, video.text, video.cover, video.bvid), ('标题', '作者', 'https://i0.hdslb.com/c.jpg', 'BV1xx411c7mD'));
      final notice = card(10, {
        'title': '通知',
        'text': '正文',
        'jump_text': '去看看',
        'jump_uri': 'https://www.bilibili.com/x',
        'modules': [
          {'title': '时间', 'detail': '今天'},
        ],
      });
      expect((notice.text, notice.action), ('正文\n时间：今天', '去看看'));
      expect(card(12, {'title': '专栏', 'rid': 5}).url, 'https://www.bilibili.com/read/cv5');
      expect(card(14, {'title': '分享', 'url': 'https://www.bilibili.com/video/BV1xx411c7mD?p=1'}).bvid, 'BV1xx411c7mD');
      expect(card(14, {'title': 'a', 'url': 'javascript:alert(1)'}).url, isEmpty);
      expect((parseChatContent(18, r'{"content":"[{\"text\":\"对方关注了你\"}]"}') as ChatTip).text, '对方关注了你');
      expect((parseChatContent(5, '7245963000000000123') as ChatRecall).key, '7245963000000000123');
      for (final (type, content) in const [(99, '{}'), (1, '坏的'), (2, '{"url":"javascript:alert(1)"}'), (7, '{}')]) {
        expect(parseChatContent(type, content), isA<ChatUnknown>(), reason: '$type $content');
      }
    });

    test('发文字、图片、撤回', () async {
      await client.sendMessage(42, const OutgoingText('引号"和\n换行'));
      final text = client.postsTo(messagePath).single;
      expect(
        [for (final key in const ['msg[sender_uid]', 'msg[receiver_id]', 'msg[receiver_type]', 'msg[msg_type]']) text[key]],
        ['7', '42', '1', '1'],
      );
      expect(text['msg[content]'], r'{"content":"引号\"和\n换行"}');
      await client.sendMessage(42, const OutgoingPicture(UploadedPicture('https://a.test/a.png', 3, 4, 5), 'png'));
      final picture = client.postsTo(messagePath).last;
      expect(picture['msg[msg_type]'], '2');
      expect(jsonDecode(picture['msg[content]']!), containsPair('url', 'https://a.test/a.png'));
      await client.sendMessage(42, const OutgoingRecall('7245963000000000123'));
      final recall = client.postsTo(messagePath).last;
      expect((recall['msg[msg_type]'], recall['msg[content]']), ('5', '7245963000000000123'));
      client.postFailure = const BiliException('x', 21047);
      await expectLater(client.sendMessage(42, const OutgoingText('a')), refused(21047, '只能发 1 条'));
    });

    test('已读、置顶、免打扰', () async {
      const session = MessageSession(42);
      await client.markMessagesRead(session, 99);
      expect(client.postsTo('/session_svr/v1/session_svr/update_ack').single['ack_seqno'], '99');
      await client.pinMessageSession(session, pinned: true);
      expect(client.postsTo('/session_svr/v1/session_svr/set_top').single['op_type'], '0');
      await client.muteMessageSession(session, muted: true);
      final mute = client.postsTo('/link_setting/v1/link_setting/set_msg_dnd').single;
      expect([mute['uid'], mute['setting'], mute['dnd_uid']], ['7', '1', '42']);
    });

    test('列表：失败时置顶改回去；看过的清掉未读', () async {
      final list = MessageListState(client);
      await list.refresh();
      expect(list.sessions.map((item) => item.peer), [42, 301, 302, 303]);
      list.opened(list.sessions.first);
      expect(list.sessions.first.unread, 0);
      client.postFailure = const BiliException('x', -400);
      final helper = list.sessions[2];
      final pinning = list.pin(helper);
      expect(list.sessions[1].peer, 302, reason: '先动界面');
      await expectLater(pinning, throwsA(isA<BiliException>()));
      expect(list.sessions.map((item) => item.peer), [42, 301, 302, 303]);
      list.dispose();
    });

    test('聊天：打开就标记已读，翻历史，撤回，关掉后不再通知', () async {
      const ack = '/session_svr/v1/session_svr/update_ack';
      final chat = ChatState(client, const MessageSession(42));
      await chat.open();
      expect(chat.session.name, '猫耳机研究所');
      expect(chat.messages.first.content, isA<ChatTip>());
      expect(client.postsTo(ack).single['ack_seqno'], '18');
      await chat.loadOlder();
      expect((chat.messages.first.content as ChatText).text, '更早的一条');
      expect(chat.hasMore, isFalse);
      await chat.poll();
      expect(client.requests.last.queryParameters['begin_seqno'], '18');
      expect(client.postsTo(ack), hasLength(1), reason: '没有新消息就不再标记');

      final mine = chat.messages.firstWhere((item) => item.sender == 7 && !item.recalled);
      final sent = DateTime.fromMillisecondsSinceEpoch(mine.time * 1000);
      expect(chat.canRecall(mine, now: sent.add(const Duration(seconds: 30))), isTrue);
      expect(chat.canRecall(mine, now: sent.add(const Duration(minutes: 3))), isFalse);
      expect(chat.canRecall(chat.messages.first, now: sent), isFalse, reason: '别人的不能撤');
      await chat.recall(mine);
      expect(chat.messages.firstWhere((item) => item.key == mine.key).recalled, isTrue);

      client.postGate = Completer<void>();
      final sending = chat.sendText('你好');
      expect(chat.sending, isTrue);
      chat.dispose();
      client.postGate!.complete();
      await sending;
    });

    test('太长的不发', () async {
      final chat = ChatState(client, const MessageSession(42));
      expect(() => chat.sendText('长' * 700), refused(-1, '太长'));
      expect(client.posts, isEmpty);
    });
  });

  test('本机记录：隐藏、清空、样式都记得住', () async {
    BiliVideo video(String id, int mid) => BiliVideo(bvid: id, aid: 1, title: '', cover: '', upName: '', upMid: mid);
    final store = VideoLocalStore();
    await store.ready;
    final all = [video('a', 1), video('b', 2), video('c', 0)];
    store
      ..hideVideo('a')
      ..hideUp(2)
      ..hideComment(9)
      ..saveDanmakuStyle(const DanmakuStyle(color: 0xFE0302, mode: 4, size: 18, gradient: true));
    expect(store.visible(all).map((item) => item.bvid), ['c']);
    final again = VideoLocalStore();
    await again.ready;
    expect((again.hiddenCount, again.danmakuStyle.mode, again.danmakuStyle.gradient), (3, 4, true));
    again.clearHidden();
    expect(again.visible(all), hasLength(3));
    expect(again.danmakuStyle.color, 0xFE0302, reason: '清空记录不动弹幕样式');
  });
}
