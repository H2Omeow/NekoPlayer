import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/video_badges.dart';
import 'package:nekoplayer_desktop/ui/video/video_comment_text.dart';
import 'package:nekoplayer_desktop/ui/video/video_comments.dart';
import 'package:nekoplayer_desktop/ui/video/video_space_page.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

late FakeBiliClient client;
final seeks = <Duration>[];

const likePath = '/x/v2/reply/action';
const addPath = '/x/v2/reply/add';

Future<void> open(
  WidgetTester tester, {
  double width = 900,
  BiliAccount account = member,
  FakeBiliClient? using,
}) async {
  useAccount(account);
  seeks.clear();
  client = using ?? FakeBiliClient();
  tester.view.physicalSize = Size(width, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final hub = await fakeHub(player: FakeVideoPlayer(), client: client);
  await tester.pumpWidget(
    MaterialApp(
      theme: nekoTheme(),
      home: HubHost(
        hub: hub,
        child: Scaffold(
          body: SingleChildScrollView(
            child: VideoComments(hub: hub, aid: 1, count: 3120, upMid: 42, onSeek: seeks.add),
          ),
        ),
      ),
    ),
  );
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var index = 0; index < 10; index++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Finder comment(int rpid) => find.byKey(ValueKey('comment-$rpid'));
Finder inside(Finder parent, Finder child) => find.descendant(of: parent, matching: child);
Finder like(int rpid) => find.byKey(ValueKey('like-$rpid'));
Finder answer(int rpid) => find.byKey(ValueKey('answer-$rpid'));
String likeText(WidgetTester tester, int rpid) =>
    tester.widgetList<Text>(inside(like(rpid), find.byType(Text))).map((text) => text.data).join();
bool liked(int rpid) => inside(like(rpid), find.byIcon(Icons.thumb_up)).evaluate().isNotEmpty;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => useAccount(guest));

  testWidgets('标识：置顶、UP、等级、UP 主觉得很赞、UP 主回复了', (tester) async {
    await open(tester);
    expect(tester.takeException(), isNull);
    expect(inside(comment(100), find.text('置顶')), findsOneWidget);
    expect(inside(comment(100), find.text('UP')), findsOneWidget);
    expect(inside(comment(100), find.text('LV6')), findsOneWidget);
    expect(inside(comment(101), find.text('置顶')), findsNothing);
    expect(inside(comment(101), find.text('UP 主觉得很赞')), findsOneWidget);
    expect(inside(comment(101), find.text('UP 主回复了')), findsOneWidget);
    // 只有楼中楼里 UP 主那条带 UP 标
    expect(inside(comment(101), find.text('UP')), findsOneWidget);
    expect(inside(find.byKey(const ValueKey('sub-201')), find.text('UP')), findsOneWidget);
    expect(inside(comment(103), find.text('LV0')), findsOneWidget);
    expect(tester.getTopLeft(comment(100)).dy, lessThan(tester.getTopLeft(comment(101)).dy), reason: '置顶在最前');
  });

  test('等级颜色：0、1 灰，2 绿，3 蓝，4 黄，5 橙，6 红', () {
    expect(levelColor(0), levelColor(1));
    expect({for (var level = 1; level <= 6; level++) levelColor(level)}, hasLength(6));
  });

  test('评论时间', () {
    final now = DateTime(2026, 5, 2, 12);
    String at(DateTime time) => formatCommentTime(time.millisecondsSinceEpoch ~/ 1000, now: now);
    expect(at(DateTime(2026, 5, 2, 11, 59, 30)), '刚刚');
    expect(at(DateTime(2026, 5, 2, 11, 20)), '40 分钟前');
    expect(at(DateTime(2026, 5, 2, 3)), '9 小时前');
    expect(at(DateTime(2026, 5)), '05-01');
    expect(at(DateTime(2025, 5)), '2025-05-01');
  });

  for (final width in const [320.0, 420.0, 700.0]) {
    testWidgets('窄到 $width 也不溢出', (tester) async {
      await open(tester, width: width);
      expect(tester.takeException(), isNull);
      await tester.tap(answer(202));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  }

  group('点赞', () {
    testWidgets('先变再提交', (tester) async {
      await open(tester);
      client.postGate = Completer<void>();
      expect((liked(101), likeText(tester, 101)), (false, '1200'));
      await tester.tap(like(101));
      await tester.pump();
      expect((liked(101), likeText(tester, 101)), (true, '1201'));
      await tester.tap(like(101));
      await tester.pump();
      client.postGate!.complete();
      await settle(tester);
      expect(client.postsTo(likePath).single, {'type': '1', 'oid': '1', 'rpid': '101', 'action': '1'});
      expect(liked(101), isTrue);
    });

    testWidgets('失败时改回去并说出原因', (tester) async {
      await open(tester);
      client.postFailure = const BiliException('操作太频繁', 12016);
      await tester.tap(like(102));
      await tester.pump();
      await settle(tester);
      expect((liked(102), likeText(tester, 102)), (true, '88'));
      expect(client.postsTo(likePath).single['action'], '0', reason: '本来赞过，再点是取消');
      expect(find.textContaining('操作太频繁'), findsOneWidget);
    });

    testWidgets('楼中楼也能点', (tester) async {
      await open(tester);
      await tester.tap(like(202));
      await settle(tester);
      expect((liked(202), likeText(tester, 202)), (true, '13'));
    });

    testWidgets('没登录时不提交，给登录入口', (tester) async {
      await open(tester, account: guest);
      await tester.tap(like(101));
      await settle(tester);
      expect((client.posts.length, liked(101)), (0, false));
      expect(find.widgetWithText(SnackBarAction, '登录'), findsOneWidget);
    });
  });

  group('发评论和回复', () {
    final composer = find.byKey(const ValueKey('comment-composer'));

    Map<String, dynamic> reply(Map<String, String> data) => {
      'reply': replyJson(
        rpid: 999,
        uname: '示例账号',
        mid: 7,
        root: int.parse(data['root'] ?? '0'),
        message: data['message']!,
      ),
    };

    testWidgets('新评论出现在列表最前面（置顶之后），输入框清空', (tester) async {
      await open(tester);
      client.postResult = (_, data) => reply(data);
      await tester.enterText(inside(composer, find.byType(TextField)), '  讲得真好  ');
      await tester.pump();
      await tester.tap(inside(composer, find.text('发送')));
      await settle(tester);
      expect(client.postsTo(addPath).single['message'], '讲得真好');
      expect(client.postsTo(addPath).single.containsKey('root'), isFalse);
      final added = tester.getTopLeft(comment(999)).dy;
      expect(added, greaterThan(tester.getTopLeft(comment(100)).dy));
      expect(added, lessThan(tester.getTopLeft(comment(101)).dy));
      expect(tester.widget<TextField>(inside(composer, find.byType(TextField))).controller!.text, isEmpty);
    });

    testWidgets('回复一楼：接在楼中楼最后', (tester) async {
      await open(tester);
      client.postResult = (_, data) => reply(data);
      await tester.tap(answer(101));
      await settle(tester);
      final box = find.byKey(const ValueKey('reply-101'));
      await tester.enterText(inside(box, find.byType(TextField)), '同感');
      await tester.pump();
      await tester.tap(inside(box, find.text('发送')));
      await settle(tester);
      expect(client.postsTo(addPath).single, containsPair('root', '101'));
      expect(client.postsTo(addPath).single, containsPair('parent', '101'));
      expect(client.postsTo(addPath).single['message'], '同感');
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('sub-999'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(const ValueKey('sub-202'))).dy),
      );
      expect(find.text('共 6 条回复'), findsOneWidget);
      expect(box, findsNothing);
    });

    testWidgets('回复楼中楼里的人会写明回复谁', (tester) async {
      await open(tester);
      client.postResult = (_, data) => reply(data);
      await tester.tap(answer(202));
      await settle(tester);
      final box = find.byKey(const ValueKey('reply-202'));
      await tester.enterText(inside(box, find.byType(TextField)), '加一');
      await tester.pump();
      await tester.tap(inside(box, find.text('发送')));
      await settle(tester);
      final sent = client.postsTo(addPath).single;
      expect((sent['root'], sent['parent'], sent['message']), ('101', '202', '回复 @旧电脑爱好者 :加一'));
    });

    testWidgets('发送失败时显示接口的话，写好的内容还在', (tester) async {
      await open(tester);
      client.postFailure = const BiliException('当前账号暂时不能评论', 12025);
      await tester.enterText(inside(composer, find.byType(TextField)), '写了很久的评论');
      await tester.pump();
      await tester.tap(inside(composer, find.text('发送')));
      await settle(tester);
      expect(find.textContaining('当前账号暂时不能评论'), findsOneWidget);
      expect(find.text('写了很久的评论'), findsOneWidget);
    });

    testWidgets('超过 1000 字不能发', (tester) async {
      await open(tester);
      await tester.enterText(inside(composer, find.byType(TextField)), '字' * 1003);
      await tester.pump();
      expect(find.text('超出 3 字，发不出去'), findsOneWidget);
      await tester.tap(inside(composer, find.text('发送')));
      await settle(tester);
      expect(client.posts, isEmpty);
      await tester.enterText(inside(composer, find.byType(TextField)), '字' * 1000);
      await tester.pump();
      expect(find.text('还可以输入 0 字'), findsOneWidget);
    });
  });

  testWidgets('楼中楼先给两条，点开取全部，可以收起', (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('sub-203')), findsNothing);
    await tester.tap(find.text('共 5 条回复'));
    await settle(tester);
    expect(client.requestsTo('/x/v2/reply/reply').single.queryParameters['root'], '101');
    expect(find.byKey(const ValueKey('sub-205')), findsOneWidget);
    await tester.tap(find.text('收起'));
    await settle(tester);
    expect(find.byKey(const ValueKey('sub-205')), findsNothing);
    expect(find.text('共 5 条回复'), findsOneWidget);
  });

  testWidgets('热门和最新切换；切换途中旧的结果不算数', (tester) async {
    final slow = Completer<Map<String, dynamic>>();
    final using = FakeBiliClient();
    using.routes['/x/v2/reply/main'] = (uri) => uri.queryParameters['mode'] == '3'
        ? slow.future
        : {
            'code': 0,
            'data': {
              'cursor': {'is_end': true, 'all_count': 1},
              'replies': [replyJson(rpid: 700, message: '最新的一条')],
            },
          };
    await open(tester, using: using);
    await tester.tap(find.text('最新'));
    await settle(tester);
    expect(find.textContaining('最新的一条', findRichText: true), findsOneWidget);
    slow.complete(replyPageJson());
    await settle(tester);
    expect(comment(101), findsNothing);
    expect(using.requests.last.queryParameters['mode'], '2');
  });

  testWidgets('加载更多不重复，到底有说明', (tester) async {
    await open(tester);
    await tester.tap(find.text('加载更多评论'));
    await settle(tester);
    expect(comment(112), findsOneWidget);
    expect(comment(101), findsOneWidget);
    expect(find.text('没有更多评论了'), findsOneWidget);
  });

  testWidgets('加载失败在原处说明，可以重试', (tester) async {
    final using = FakeBiliClient();
    final good = using.routes['/x/v2/reply/main']!;
    using.routes['/x/v2/reply/main'] = (_) => throw const BiliException('', -412);
    await open(tester, account: guest, using: using);
    expect(find.text('B 站暂时限制了访问，登录后再试'), findsOneWidget);
    using.routes['/x/v2/reply/main'] = good;
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect(comment(101), findsOneWidget);
  });

  group('正文', () {
    Future<void> pump(WidgetTester tester, String message) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: CommentText(
              message: message,
              emotes: const {'[doge]': 'https://example.test/emote/1'},
              style: const TextStyle(fontSize: 14),
              onSeek: seeks.add,
            ),
          ),
        ),
      ),
    );

    testWidgets('点时间跳过去', (tester) async {
      seeks.clear();
      await pump(tester, '1:12');
      await tester.tapAt(tester.getTopLeft(find.byType(RichText)) + const Offset(6, 6));
      expect(seeks, [const Duration(minutes: 1, seconds: 12)]);
    });

    testWidgets('超过 6 行折叠，可以展开', (tester) async {
      await pump(tester, '短评[doge]');
      expect(find.text('展开'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      await pump(tester, '很长的评论' * 60);
      final folded = tester.getSize(find.byType(CommentText)).height;
      await tester.tap(find.text('展开'));
      await tester.pump();
      expect(tester.getSize(find.byType(CommentText)).height, greaterThan(folded * 1.5));
      expect(find.text('收起'), findsOneWidget);
    });
  });

  testWidgets('点头像进 UP 主主页，点图片看大图', (tester) async {
    await open(tester);
    await tester.tap(inside(comment(101), find.text('耳朵很挑')));
    await settle(tester);
    expect(tester.widget<VideoSpacePage>(find.byType(VideoSpacePage)).mid, 900);
    Navigator.of(tester.element(find.byType(VideoSpacePage))).pop();
    await settle(tester);
    await tester.tap(inside(comment(101), find.bySemanticsLabel('查看图片')).at(1));
    await settle(tester);
    expect(find.text('2 / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('下一张'));
    await settle(tester);
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await settle(tester);
    expect(find.text('3 / 3'), findsNothing);
  });
}
