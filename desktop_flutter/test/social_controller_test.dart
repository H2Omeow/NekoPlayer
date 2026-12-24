import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/social_events.dart';
import 'package:nekoplayer_desktop/domain/social.dart';

import 'social_fakes.dart';

void main() {
  late SocialRig rig;

  Future<void> open(WidgetTester tester) async {
    rig = await SocialRig.create();
    rig.site.conversations.addAll([
      rig.site.conversation('c1', 'u1', '小鱼干'),
      rig.site.conversation('c2', 'u2', '阿橘'),
    ]);
    rig.site.messages['c1'] = [rig.site.message('c1', 1, '在听什么')];
    rig.site.messages['c2'] = [rig.site.message('c2', 2, '吃了吗')];
  }

  Future<void> start(WidgetTester tester) async {
    rig.social.start('me');
    await tester.pump();
    rig.push('ready', {});
    await tester.pump();
  }

  testWidgets('先点的聊天后读出来，不会盖掉后点的', (tester) async {
    await open(tester);
    await start(tester);
    final slow = Completer<Map<String, dynamic>?>();
    rig.site.answer = (request) =>
        request.uri.path == '/social/conversations/c1/messages' ? slow.future : null;
    unawaited(rig.social.openChat('u1'));
    await rig.social.openChat('u2');
    slow.complete({'messages': rig.site.messages['c1']});
    await tester.pump();
    expect(rig.social.active?.id, 'c2');
    expect(rig.social.messages.map((item) => item.text), ['吃了吗']);
    rig.dispose();
  });

  testWidgets('聊天没读出来时能重试，不会当成没有消息', (tester) async {
    await open(tester);
    await start(tester);
    rig.site.failing = '/social/conversations/c1/messages';
    await rig.social.openChat('u1');
    expect(rig.social.chatError, '服务器出了点问题');
    rig.site.failing = null;
    await rig.social.openChat('u1', conversation: rig.social.active);
    expect(rig.social.chatError, isNull);
    expect(rig.social.messages, hasLength(1));
    rig.dispose();
  });

  testWidgets('对方不收私信：说明原因，不停在半开的聊天里', (tester) async {
    await open(tester);
    await start(tester);
    rig.site
      ..failing = '/social/conversations/with/'
      ..failure = '对方只接收关注的人的私信';
    await rig.social.openChat('u9');
    expect(rig.social.active, isNull);
    expect(rig.social.loadingMessages, isFalse);
    expect(rig.snacks, ['对方只接收关注的人的私信']);
    rig.dispose();
  });

  testWidgets('发送途中换了聊天，消息不会进到别人那里；失败后重发用同一个编号', (tester) async {
    await open(tester);
    await start(tester);
    await rig.social.openChat('u1');
    final slow = Completer<Map<String, dynamic>?>();
    rig.site.answer = (request) => request.uri.path == '/social/messages' ? slow.future : null;
    final sending = rig.social.sendText('晚安');
    await rig.social.openChat('u2');
    slow.complete({'message': rig.site.message('c1', 9, '晚安', owned: true)});
    expect(await sending, isTrue);
    expect(rig.social.messages.map((item) => item.text), ['吃了吗']);

    rig.site
      ..answer = null
      ..failing = '/social/messages';
    expect(await rig.social.sendText('你好'), isFalse);
    expect(rig.snacks, ['服务器出了点问题']);
    rig.site.failing = null;
    expect(await rig.social.sendText('你好'), isTrue);
    expect(await rig.social.sendText('你好'), isTrue);
    final ids = rig.site.sent('POST', '/social/messages').skip(1).map((r) => r.body!['clientId']).toList();
    expect(ids[1], ids[0], reason: '重发');
    expect(ids[2], isNot(ids[0]), reason: '又说了一遍，是新的一条');
    rig.dispose();
  });

  testWidgets('撤回、拉黑没成功时不装作成功', (tester) async {
    await open(tester);
    rig.site.messages['c1'] = [rig.site.message('c1', 3, '手滑', owned: true)];
    await start(tester);
    await rig.social.openChat('u1');
    rig.site.failing = '/social/';
    await rig.social.deleteMessage(rig.social.messages.single);
    expect(rig.social.messages.single.deleted, isFalse);
    await rig.social.toggleBlock(const SocialProfile(id: 'u1'));
    expect(rig.snacks, ['服务器出了点问题', '服务器出了点问题']);
    rig.dispose();
  });

  testWidgets('聊天摆在眼前才算已读；看不见时照样提醒', (tester) async {
    await open(tester);
    await start(tester);
    rig.social.pageVisible = true;
    await rig.social.openChat('u1');
    Iterable<Object?> marks() =>
        rig.site.sent('POST', '/social/conversations/c1/read').map((request) => request.body!['seq']);
    expect(marks(), [1]);

    void receive(int seq, String text) => rig.push('message', {
      'message': rig.site.message('c1', seq, text),
      'conversation': rig.site.conversation('c1', 'u1', '小鱼干', unread: 1),
      'peerId': 'u1',
    });
    receive(3, '第一句');
    await tester.pump();
    expect(marks(), [1, 3]);
    expect(rig.notices, isEmpty);

    rig.social.pageVisible = false;
    receive(4, '第二句');
    await tester.pump();
    expect(marks(), [1, 3]);
    expect(rig.social.unread, 1);
    expect(rig.notices, ['小鱼干：第二句']);
    expect(rig.social.messages.last.text, '第二句');

    rig.site.messages['c1'] = [rig.site.message('c1', 4, '第二句')];
    rig.social.pageVisible = true;
    await tester.pump();
    expect(marks(), [1, 3, 4]);
    expect(rig.social.unread, 0);
    rig.dispose();
  });

  testWidgets('对方撤回的消息马上变成已撤回', (tester) async {
    await open(tester);
    await start(tester);
    await rig.social.openChat('u1');
    rig.push('messageDeleted', {'messageId': 'm1', 'conversationId': 'c1'});
    await tester.pump();
    expect(rig.social.messages.single.deleted, isTrue);
    expect(rig.social.messages.single.text, isEmpty);
    rig.dispose();
  });

  testWidgets('推送断了会重连，连上后补上错过的', (tester) async {
    await open(tester);
    await start(tester);
    await rig.social.openChat('u1');
    expect(rig.social.live, isTrue);
    rig.site.messages['c1']!.add(rig.site.message('c1', 5, '断线时发的'));
    await rig.streams.last.close();
    await tester.pump();
    expect(rig.social.live, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(rig.streams, hasLength(2));
    rig.push('ready', {});
    await tester.pump();
    await tester.pump();
    expect(rig.social.live, isTrue);
    expect(rig.social.messages.last.text, '断线时发的');
    rig.dispose();
  });

  testWidgets('推送不出声也不断开时，过一会儿当作断线；连不上时越等越久，连上就重新算', (tester) async {
    final streams = <StreamController<String>>[];
    final seen = <bool>[];
    final events = SocialEvents(
      onEvent: (_, _) {},
      onConnection: seen.add,
      source: (_) {
        streams.add(StreamController<String>());
        return streams.last.stream;
      },
    )..start(() => 'token');
    void ready() => streams.last
      ..add('event: ready')
      ..add('data: {}')
      ..add('');
    ready();
    await tester.pump();
    expect(seen, [true]);
    for (var i = 0; i < 5; i++) {
      streams.last.add(': ping');
      await tester.pump(const Duration(seconds: 25));
    }
    expect(seen, [true], reason: '有心跳就是连着');
    await tester.pump(SocialEvents.silence);
    expect(seen, [true, false]);

    await tester.pump(const Duration(seconds: 2));
    expect(streams, hasLength(2));
    streams.last.addError(StateError('连不上'));
    await tester.pump(const Duration(seconds: 2));
    expect(streams, hasLength(2), reason: '第二次要等 4 秒');
    await tester.pump(const Duration(seconds: 2));
    expect(streams, hasLength(3));
    ready();
    await tester.pump();
    await streams.last.close();
    await tester.pump(const Duration(seconds: 2));
    expect(streams, hasLength(4), reason: '连上过，又从 2 秒算起');
    events.stop();
    await tester.pump(const Duration(minutes: 5));
    expect(streams, hasLength(4));
  });

  testWidgets('在一处关注，别处的同一个人也跟着变', (tester) async {
    await open(tester);
    await start(tester);
    const person = SocialProfile(id: 'u7');
    const elsewhere = SocialProfile(id: 'u7', nickname: '另一个列表里的');
    await rig.social.toggleFollow(person);
    expect(rig.social.isFollowing(elsewhere), isTrue);
    await rig.social.toggleFollow(elsewhere);
    expect(rig.social.isFollowing(person), isFalse);
    expect(rig.snacks, ['已关注', '已取消关注']);
    rig.dispose();
  });

  testWidgets('隐私设置只交改了的那一项；没读到之前不拿默认值充数', (tester) async {
    await open(tester);
    await start(tester);
    expect(rig.social.preferences, isNull);
    rig.site.prefs['history'] = 'none';
    await rig.social.setPreference('listening', 'everyone');
    expect(rig.site.sent('PUT', '/social/preferences').single.body, {'listening': 'everyone'});
    expect(rig.social.preferences!.of('listening'), 'everyone');
    expect(rig.social.preferences!.of('history'), 'none');
    rig.site.failing = '/social/preferences';
    await rig.social.setPreference('history', 'everyone');
    expect(rig.social.preferences!.of('history'), 'none');
    rig.dispose();
  });

  testWidgets('后台刷新失败不打扰人；列表是空的才说原因', (tester) async {
    await open(tester);
    rig.site.failing = '/social/';
    await start(tester);
    expect(rig.social.conversationsError, '服务器出了点问题');
    await tester.pump(const Duration(minutes: 2));
    expect(rig.snacks, isEmpty);
    rig.site.failing = null;
    await rig.social.refreshConversations();
    expect(rig.social.conversationsError, isNull);
    rig.dispose();
  });

  testWidgets('换了账号，上一个人的东西和迟到的结果都不留', (tester) async {
    await open(tester);
    await start(tester);
    await rig.social.openChat('u1');
    final slow = Completer<Map<String, dynamic>?>();
    rig.site.answer = (request) => request.uri.path == '/social/feed' ? slow.future : null;
    unawaited(rig.social.loadFeed());
    rig.site.conversations.clear();
    rig.social.start('someone-else');
    slow.complete({
      'items': [
        {'type': 'comment', 'id': 'x', 'text': '给上一个人的'},
      ],
    });
    await tester.pump();
    expect(rig.social.active, isNull);
    expect(rig.social.feed, isEmpty);
    expect(rig.social.conversations, isEmpty);
    rig.dispose();
  });

  testWidgets('一起听从对方的进度开始；快放完了就从头', (tester) async {
    await open(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    SocialListening at(int position) => SocialListening(
      user: const SocialProfile(id: 'u1', nickname: '小鱼干'),
      song: socialSong('1', '夜曲', '周杰伦'),
      positionMs: position,
      durationMs: 226000,
      updatedAt: now,
    );
    await rig.social.listenTogether(at(80000));
    expect(rig.player.position.inSeconds, inInclusiveRange(79, 82));
    expect(rig.snacks, ['正在和 小鱼干 一起听']);
    await rig.social.listenTogether(at(225000));
    expect(rig.player.position, Duration.zero);
    rig.dispose();
  });
}
