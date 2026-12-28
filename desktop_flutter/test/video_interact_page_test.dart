import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/advanced_danmaku_editor.dart';
import 'package:nekoplayer_desktop/ui/video/comment_pictures.dart';
import 'package:nekoplayer_desktop/ui/video/danmaku_style_panel.dart';
import 'package:nekoplayer_desktop/ui/video/video_chat_view.dart';
import 'package:nekoplayer_desktop/ui/video/video_comments.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_messages_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_messages_state.dart';
import 'package:nekoplayer_desktop/ui/video/video_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_watch_widgets.dart';
import 'package:nekoplayer_desktop/ui/video/video_widgets.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

const vip = BiliAccount(mid: 7, name: '示例账号', face: '', isLogin: true, vip: true);

late FakeBiliClient client;
late FakeVideoPlayer player;
late VideoHub hub;

Future<void> open(
  WidgetTester tester,
  Widget Function(VideoHub hub) page, {
  Size size = const Size(1280, 1400),
  BiliAccount account = member,
  void Function()? prepare,
}) async {
  useAccount(account);
  client = FakeBiliClient();
  prepare?.call();
  player = FakeVideoPlayer();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  hub = await fakeHub(player: player, client: client);
  await tester.pumpWidget(
    MaterialApp(
      theme: nekoTheme(),
      builder: (context, child) => HubHost(hub: hub, child: child!),
      home: page(hub),
    ),
  );
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var index = 0; index < 12; index++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Widget comments(VideoHub hub) => Scaffold(
  body: SingleChildScrollView(child: VideoComments(hub: hub, aid: 1, count: 3120, upMid: 42, onSeek: (_) {})),
);

XFile file(Uint8List bytes) => XFile.fromData(bytes, name: 'a.gif');

void main() {
  final realPicker = pickPictures;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    pickPictures = realPicker;
    useAccount(guest);
  });

  group('评论', () {
    Finder sub(int rpid) => find.byKey(ValueKey('sub-$rpid'));

    /// 第 [root] 楼有 60 条回复，编号从 201 开始。
    void longThread() => client.routes['/x/v2/reply/reply'] = (uri) {
      final page = int.parse(uri.queryParameters['pn']!);
      return {
        'code': 0,
        'data': {
          'page': {'num': page, 'size': 20, 'count': 60},
          'replies': [
            for (var id = 201 + (page - 1) * 20; id < 201 + page * 20 && id <= 260; id++)
              replyJson(rpid: id, root: 101, message: '第 $id 条')..['ctime'] = 1730000000 + id,
          ],
        },
      };
    };

    void rootWith(int target) => client.routes['/x/v2/reply/main'] = (_) => {
      'code': 0,
      'data': {
        'upper': {'mid': 42},
        'cursor': {'next': 1, 'is_end': true, 'all_count': 61},
        'replies': [
          replyJson(
            rpid: 101,
            rcount: 60,
            message: '楼主',
            replies: [replyJson(rpid: target, root: 101, message: '预览')..['ctime'] = 1730000000 + target],
          ),
        ],
      },
    };

    Future<void> reopen(WidgetTester tester, int target) => open(
      tester,
      comments,
      prepare: () {
        longThread();
        rootWith(target);
      },
    );

    testWidgets('点预览里的一条：从它开始，前面的点按钮再看', (tester) async {
      await reopen(tester, 230);
      await tester.tap(find.text('预览'));
      await settle(tester);
      expect(sub(230), findsOneWidget);
      expect(sub(229), findsNothing);
      expect(sub(240), findsOneWidget);
      expect(client.requestsTo('/x/v2/reply/reply'), hasLength(1));
      await tester.tap(find.text('查看前面的回复'));
      await settle(tester);
      expect(sub(221), findsOneWidget, reason: '同一页的已经取到了');
      expect(client.requestsTo('/x/v2/reply/reply'), hasLength(1));
      await tester.tap(find.text('查看前面的回复'));
      await settle(tester);
      expect(sub(201), findsOneWidget);
      expect(find.text('查看前面的回复'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('那条被删了：从头显示并说明', (tester) async {
      await reopen(tester, 999);
      await tester.tap(find.text('预览'));
      await settle(tester);
      expect(find.textContaining('没找到这条回复'), findsOneWidget);
      expect(sub(201), findsOneWidget);
    });

    testWidgets('不看这条：马上消失；举报带上原因', (tester) async {
      await open(tester, comments);
      await tester.tap(find.byKey(const ValueKey('more-103')));
      await settle(tester);
      await tester.tap(find.text('不看这条'));
      await settle(tester);
      expect(find.byKey(const ValueKey('comment-103')), findsNothing);
      expect(hub.local.comments, {103});
      await tester.tap(find.byKey(const ValueKey('more-102')));
      await settle(tester);
      await tester.tap(find.text('举报'));
      await settle(tester);
      await tester.tap(find.text('引战'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '举报'));
      await settle(tester);
      expect(client.postsTo('/x/v2/reply/report').single['reason'], '4');
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('不是大会员选动图说明原因；大会员能发，只有图也能发', (tester) async {
      pickPictures = ({required many}) async => [file(gifBytes())];
      await open(tester, comments);
      await tester.tap(find.byTooltip('加图片'));
      await settle(tester);
      expect(find.textContaining('大会员'), findsOneWidget);
      expect(find.byType(GifBadge), findsNothing);

      useAccount(vip);
      await tester.tap(find.byTooltip('加图片'));
      await settle(tester);
      expect(find.byType(GifBadge), findsOneWidget);
      client.postGate = Completer<void>();
      await tester.tap(find.widgetWithText(FilledButton, '发送'));
      await tester.pump();
      expect(find.text('正在上传图片 1/1'), findsOneWidget);
      client.postGate!.complete();
      await settle(tester);
      expect(client.uploads.single.mime, 'image/gif');
      expect(client.postsTo('/x/v2/reply/add').single['pictures'], contains('/up/1.gif'));
    });

    testWidgets('上传时取消：评论不发，图还在', (tester) async {
      pickPictures = ({required many}) async => [file(gifBytes(frames: 1))];
      await open(tester, comments);
      await tester.tap(find.byTooltip('加图片'));
      await settle(tester);
      client.postGate = Completer<void>();
      await tester.tap(find.widgetWithText(FilledButton, '发送'));
      await tester.pump();
      await tester.tap(find.text('取消'));
      client.postGate!.complete();
      await settle(tester);
      expect(client.postsTo('/x/v2/reply/add'), isEmpty);
      expect(find.byType(PickedPictureStrip), findsOneWidget);
    });

    testWidgets('没登录点加图片先提示登录', (tester) async {
      var asked = 0;
      pickPictures = ({required many}) async {
        asked++;
        return const [];
      };
      await open(tester, comments, account: guest);
      await tester.tap(find.byTooltip('加图片'));
      await settle(tester);
      expect(asked, 0);
      expect(find.textContaining('登录'), findsWidgets);
    });
  });

  group('发弹幕', () {
    Future<void> openPlayer(WidgetTester tester, {BiliAccount account = member, Size size = const Size(1344, 804)}) async {
      await open(tester, (hub) {
        unawaited(hub.session!.open(sampleVideo));
        return VideoPlayerPage(hub: hub);
      }, account: account, size: size);
      player.emit(duration: const Duration(seconds: 200), position: const Duration(seconds: 20));
      await settle(tester);
    }

    testWidgets('选好的样式带给接口，并记住', (tester) async {
      await openPlayer(tester);
      await tester.tap(find.byIcon(Icons.format_color_text));
      await settle(tester);
      await tester.tap(find.text('底部'));
      await settle(tester);
      await tester.tap(find.text('大'));
      await settle(tester);
      await tester.tap(find.text('大会员渐变色'));
      await settle(tester);
      expect(find.textContaining('还不是大会员'), findsOneWidget);
      expect(hub.local.danmakuStyle.gradient, isFalse);
      final input = find.descendant(of: find.byType(DanmakuInput), matching: find.byType(TextField));
      await tester.enterText(input, '你好');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      final data = client.postsTo('/x/v2/dm/post').single;
      expect((data['msg'], data['mode'], data['fontsize'], data['progress']), ('你好', '4', '36', '20000'));
      expect(hub.session!.danmaku.last.mode, 4);
    });

    for (final size in const [Size(1344, 804), Size(760, 900)]) {
      testWidgets('高级弹幕：先确认硬币，拖点改位置，有权限才能发 $size', (tester) async {
        await openPlayer(tester, size: size);
        await tester.tap(find.byIcon(Icons.format_color_text));
        await settle(tester);
        await tester.tap(find.text('高级弹幕…'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        final state = tester.widget<AdvancedDanmakuEditor>(find.byType(AdvancedDanmakuEditor)).state;
        final send = find.descendant(
          of: find.byType(AdvancedDanmakuEditor),
          matching: find.widgetWithText(FilledButton, '发送'),
        );
        expect(tester.widget<FilledButton>(send).onPressed, isNull);

        await tester.tap(find.text('申请权限'));
        await settle(tester);
        expect(find.textContaining('2 个硬币'), findsWidgets);
        await tester.tap(find.text('取消').last);
        await settle(tester);
        expect(client.postsTo('/x/dm/adv/buy'), isEmpty);

        client.routes['/x/dm/adv/state'] = (_) => {
          'code': 0,
          'data': {'coins': 2, 'accept': true, 'hasBuy': true, 'confirm': 1},
        };
        await tester.tap(find.text('申请权限'));
        await settle(tester);
        await tester.tap(find.text('花 2 个硬币申请'));
        await settle(tester);
        expect(client.postsTo('/x/dm/adv/buy'), hasLength(1));

        final preview = tester.getRect(find.byType(AdvancedPreview));
        final before = state.body.to;
        await tester.dragFrom(
          preview.topLeft + Offset(preview.width * .6, preview.height * .3),
          Offset(0, preview.height * .3),
        );
        await settle(tester);
        expect(state.body.to.dy, greaterThan(before.dy + .1));

        await tester.tap(find.text('预览'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 5));
        final content = state.content;
        await tester.tap(send);
        await settle(tester);
        final data = client.postsTo('/x/v2/dm/post').single;
        expect((data['mode'], data['msg']), ('7', content));
        expect(find.byType(AdvancedDanmakuEditor), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('改原文：读不懂时不能发', (tester) async {
      await openPlayer(tester);
      await tester.tap(find.byIcon(Icons.format_color_text));
      await settle(tester);
      await tester.tap(find.text('高级弹幕…'));
      await settle(tester);
      final state = tester.widget<AdvancedDanmakuEditor>(find.byType(AdvancedDanmakuEditor)).state;
      await tester.tap(find.text('改原文'));
      await settle(tester);
      final raw = find.byWidgetPredicate((widget) => widget is TextField && widget.controller == state.raw);
      await tester.enterText(raw, '[坏的');
      await settle(tester);
      expect(find.textContaining('格式不对'), findsOneWidget);
      expect(state.sendable, isFalse);
      await tester.enterText(raw, '[0.5,0.5,"1-1",3,"新的"]');
      await settle(tester);
      expect((state.body.text, state.content), ('新的', '[0.5,0.5,"1-1",3,"新的"]'));
    });

    test('色号', () {
      expect((parseHexColor('#66ccff'), parseHexColor('66CCFF')), (0x66CCFF, 0x66CCFF));
      expect((parseHexColor('6cf'), parseHexColor('#gggggg')), (null, null));
      expect(hexColor(0xFE), '#0000FE');
    });
  });

  testWidgets('首页：不感兴趣后不再显示，刷新也不回来', (tester) async {
    await open(tester, (hub) => Scaffold(body: VideoPage(hub: hub)));
    final first = tester.widget<VideoGridCard>(find.byType(VideoGridCard).first).video;
    await tester.tapAt(tester.getCenter(find.byType(VideoGridCard).first), buttons: 2);
    await settle(tester);
    expect(find.text('举报'), findsOneWidget);
    await tester.tap(find.text('不感兴趣'));
    await settle(tester);
    expect(tester.widgetList<VideoGridCard>(find.byType(VideoGridCard)).map((card) => card.video.bvid), isNot(contains(first.bvid)));
    expect(client.postsTo('/x/web-interface/feedback/dislike'), hasLength(1));
  });

  group('私信页', () {
    testWidgets('宽窗口两栏；发出去清空，失败留着', (tester) async {
      await open(tester, (hub) => VideoMessagesPage(hub: hub), size: const Size(1280, 900));
      expect(find.text('99+'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('session-1-42')));
      await settle(tester);
      expect(find.byType(VideoChatView), findsOneWidget);
      expect(find.text('你撤回了一条消息'), findsOneWidget);
      expect(find.textContaining('暂不支持的消息'), findsOneWidget);
      final input = find.byType(TextField);
      client.postFailure = const BiliException('x', 21047);
      await tester.enterText(input, '你好');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(tester.widget<TextField>(input).controller!.text, '你好');
      expect(find.textContaining('只能发 1 条'), findsOneWidget);
      client.postFailure = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      expect(client.postsTo('/web_im/v1/web_im/send_msg'), hasLength(2));
    });

    testWidgets('窄窗口一次一边；页面被盖住时不再问', (tester) async {
      await open(tester, (hub) => VideoMessagesPage(hub: hub), size: const Size(480, 800));
      await tester.tap(find.byKey(const ValueKey('session-1-42')));
      await settle(tester);
      expect(find.byKey(const ValueKey('session-1-42')), findsNothing);
      expect(tester.takeException(), isNull);
      int asked() => client.requestsTo('/svr_sync/v1/svr_sync/fetch_session_msgs').length;
      final before = asked();
      await tester.pump(chatPoll);
      await settle(tester);
      expect(asked(), before + 1);
      final context = tester.element(find.byType(VideoChatView));
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SizedBox())));
      await settle(tester);
      final covered = asked();
      await tester.pump(chatPoll * 3);
      expect(asked(), covered);
    });

    testWidgets('从 UP 主页进来直接是聊天', (tester) async {
      await open(tester, (_) => const Scaffold());
      openVideoMessages(tester.element(find.byType(Scaffold)), hub);
      await settle(tester);
      expect(find.text('选一个会话开始聊天'), findsOneWidget);
    });
  });
}
