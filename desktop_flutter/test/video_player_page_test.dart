import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/danmaku_overlay.dart';
import 'package:nekoplayer_desktop/ui/video/video_fullscreen.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_controls.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_stage.dart';
import 'package:nekoplayer_desktop/ui/video/video_watch_layout.dart';
import 'package:nekoplayer_desktop/ui/video/video_watch_widgets.dart';
import 'package:nekoplayer_desktop/ui/video/video_widgets.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

late FakeVideoPlayer player;
late VideoSettingsStore store;
late VideoHub hub;

Future<void> openPage(WidgetTester tester, Size size, {FakeBiliClient? client, double textScale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  player = FakeVideoPlayer();
  store = await VideoSettingsStore.open();
  hub = await fakeHub(player: player, client: client, store: store);
  unawaited(hub.session!.open(sampleVideo));
  await tester.pumpWidget(
    MaterialApp(
      theme: nekoTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: HubHost(
        hub: hub,
        child: VideoPlayerPage(hub: hub),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  player.emit(duration: const Duration(seconds: 200), position: const Duration(seconds: 20));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Rect rectOf(WidgetTester tester, Type type) => tester.getRect(find.byType(type).first);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FakeVideoView.created = 0;
  });

  group('版式', () {
    for (final size in const [Size(1010, 704), Size(1344, 804), Size(1664, 984), Size(1920, 1080)]) {
      testWidgets('宽窗口两栏，第一屏放得下播放器、弹幕栏和操作栏 $size', (tester) async {
        await openPage(tester, size);
        expect(tester.takeException(), isNull);
        final header = rectOf(tester, VideoWatchHeader);
        final video = rectOf(tester, FakeVideoView);
        final bar = rectOf(tester, DanmakuBar);
        final actions = rectOf(tester, VideoActionBar);
        final uploader = rectOf(tester, UploaderCard);
        final related = rectOf(tester, RelatedVideoTile);

        expect(header.bottom, lessThanOrEqualTo(video.top));
        expect(bar.top, video.bottom, reason: '弹幕栏紧贴播放器下沿');
        expect(bar.width, video.width);
        expect(actions.top, greaterThanOrEqualTo(bar.bottom));
        expect(actions.bottom, lessThanOrEqualTo(size.height));
        expect(video.width / video.height, closeTo(16 / 9, 0.02));

        expect(uploader.left, greaterThanOrEqualTo(video.right + 29));
        expect(uploader.width, inInclusiveRange(320, 350));
        expect(related.top, greaterThan(uploader.bottom));
        expect(related.left, uploader.left);
        // 整块居中
        expect(video.left, closeTo(size.width - uploader.right, 1));
      });
    }

    testWidgets('窄窗口一栏，右栏内容接在下面', (tester) async {
      await openPage(tester, const Size(812, 664));
      expect(tester.takeException(), isNull);
      final video = rectOf(tester, FakeVideoView);
      final actions = rectOf(tester, VideoActionBar);
      final uploader = rectOf(tester, UploaderCard);
      final related = rectOf(tester, RelatedVideoTile);
      expect(uploader.left, video.left);
      expect(uploader.width, video.width);
      expect(uploader.top, greaterThan(actions.bottom));
      expect(related.top, greaterThan(uploader.bottom));
      expect(actions.bottom, lessThanOrEqualTo(664));
    });

    for (final scale in const [1.0, 1.6]) {
      testWidgets('任何尺寸都不溢出（文字缩放 $scale）', (tester) async {
        await openPage(tester, const Size(1920, 1080), textScale: scale);
        for (final size in const [
          Size(2560, 1440),
          Size(1600, 420),
          Size(1100, 620),
          Size(960, 700),
          Size(820, 500),
          Size(560, 700),
          Size(420, 860),
          Size(360, 320),
        ]) {
          tester.view.physicalSize = size;
          await tester.pump();
          final failure = tester.takeException();
          if (failure is FlutterError) debugPrint(failure.toStringDeep());
          expect(failure, isNull, reason: '$size');
          expect(rectOf(tester, FakeVideoView).right, lessThanOrEqualTo(size.width), reason: '$size');
        }
        expect(FakeVideoView.created, 1, reason: '换版式不能重建播放器');
      });
    }

    testWidgets('操作按钮排成一行，不是竖着堆叠', (tester) async {
      await openPage(tester, const Size(1010, 704));
      // 评论区里也有点赞图标，只看操作栏里的
      Finder inBar(Finder target) => find.descendant(of: find.byType(VideoActionBar), matching: target);
      final buttons = [
        inBar(find.byIcon(Icons.thumb_up)),
        inBar(find.byType(CoinIcon)),
        inBar(find.byIcon(Icons.star_border)),
        inBar(find.byIcon(Icons.share_outlined)),
      ];
      final centers = [for (final button in buttons) tester.getCenter(button)];
      for (var index = 1; index < centers.length; index++) {
        expect(centers[index].dy, centers.first.dy);
        expect(centers[index].dx, greaterThan(centers[index - 1].dx));
      }
      expect(find.byIcon(Icons.favorite), findsNothing);
    });
  });

  group('一键三连', () {
    Finder like() => find.descendant(of: find.byType(VideoActionBar), matching: find.byIcon(Icons.thumb_up));

    testWidgets('按住点赞转满一圈才三连，中途松手不算', (tester) async {
      final client = FakeBiliClient();
      await openPage(tester, const Size(1010, 704), client: client);
      client.posts.clear();
      final early = await tester.startGesture(tester.getCenter(like()));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
      await early.up();
      await tester.pump(const Duration(seconds: 1));
      expect(client.posts, isEmpty, reason: '松手就取消，也不能当成点赞');

      final full = await tester.startGesture(tester.getCenter(like()));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump();
      await full.up();
      await tester.pump(const Duration(seconds: 1));
      expect(client.posts.map((post) => post.path), ['/x/web-interface/archive/like/triple']);
    });
  });

  group('进度条', () {
    testWidgets('拖动时只预览，松手才跳转一次', (tester) async {
      await openPage(tester, const Size(1344, 804));
      final bar = rectOf(tester, VideoProgressBar);
      final gesture = await tester.startGesture(bar.centerLeft + const Offset(10, 0));
      for (final fraction in [0.2, 0.4, 0.5]) {
        await gesture.moveTo(Offset(bar.left + bar.width * fraction, bar.center.dy));
        await tester.pump();
        expect(player.seeks, isEmpty);
      }
      // 时间跟着圆点走，实际进度还没动
      expect(find.text('01:40 / 03:20'), findsOneWidget);
      expect(find.byKey(const ValueKey('video-seek-bubble')), findsOneWidget);
      player.emit(position: const Duration(seconds: 21));
      await tester.pump();
      expect(find.text('01:40 / 03:20'), findsOneWidget);

      await gesture.up();
      await tester.pump();
      expect(player.seeks, hasLength(1));
      expect(player.seeks.single.inMilliseconds, closeTo(100000, 600));
    });

    testWidgets('点一下直接跳到那里', (tester) async {
      await openPage(tester, const Size(1344, 804));
      final bar = rectOf(tester, VideoProgressBar);
      await tester.tapAt(Offset(bar.left + bar.width * 0.25, bar.center.dy));
      await tester.pump(const Duration(milliseconds: 400));
      expect(player.seeks, hasLength(1));
      expect(player.seeks.single.inMilliseconds, closeTo(50000, 600));
      expect(player.toggled, 0, reason: '点进度条不能顺带暂停');
    });

    testWidgets('拖动被系统打断时不跳转', (tester) async {
      await openPage(tester, const Size(1344, 804));
      final bar = rectOf(tester, VideoProgressBar);
      final gesture = await tester.startGesture(bar.center);
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.cancel();
      await tester.pump();
      expect(player.seeks, isEmpty);
      expect(find.text('00:20 / 03:20'), findsOneWidget);
    });
  });

  group('接口失败', () {
    testWidgets('取不到粉丝数时只是不显示，页面其他部分照常', (tester) async {
      await openPage(tester, const Size(1344, 804), client: FakeBiliClient()..upCardFails = true);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('粉丝'), findsNothing);
      expect(find.descendant(of: find.byType(UploaderCard), matching: find.text('猫耳机研究所')), findsOneWidget);
      expect(find.byType(RelatedVideoTile), findsNWidgets(20));
      expect(find.text('评论'), findsOneWidget);
      expect(player.opened, 1);
    });

    testWidgets('取得到时显示粉丝数和投稿数', (tester) async {
      await openPage(tester, const Size(1344, 804));
      expect(find.text('32.6万 粉丝 · 184 个视频'), findsOneWidget);
    });

    testWidgets('推荐取不到不影响播放，过几秒再试一次', (tester) async {
      final client = FakeBiliClient()..relatedFails = true;
      await openPage(tester, const Size(1344, 804), client: client);
      expect(tester.takeException(), isNull);
      expect(find.byType(RelatedVideoTile), findsNothing);
      expect(player.opened, 1);
      client.relatedFails = false;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.byType(RelatedVideoTile), findsWidgets);
    });

    test('名片接口缺字段时报错，而不是当成 0', () {
      expect(
        parseUpCard({
          'code': 0,
          'data': {'follower': 29066, 'archive_count': 31},
        }).follower,
        29066,
      );
      expect(() => parseUpCard({'code': 0, 'data': null}), throwsA(isA<BiliException>()));
      expect(
        () => parseUpCard({
          'code': 0,
          'data': {'follower': 1},
        }),
        throwsA(isA<BiliException>()),
      );
    });
  });

  group('播放器实例', () {
    testWidgets('进出全屏不重建画面，全屏里有弹幕开关和输入框', (tester) async {
      await openPage(tester, const Size(1344, 804));
      await tester.tap(find.byTooltip('全屏'));
      await tester.pump();
      await tester.pump();
      expect(videoFullscreen.value, isTrue);
      expect(rectOf(tester, FakeVideoView).size, const Size(1344, 804));
      expect(find.byTooltip('弹幕设置'), findsOneWidget);
      expect(find.byType(DanmakuInput), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(videoFullscreen.value, isFalse);
      expect(find.byType(DanmakuBar), findsOneWidget);
      expect(FakeVideoView.created, 1);
    });

    testWidgets('往下看评论时缩成小窗继续播，滚回来恢复原位', (tester) async {
      await openPage(tester, const Size(1344, 804));
      final before = rectOf(tester, FakeVideoView);
      final scroll = tester.widget<VideoWatchLayout>(find.byType(VideoWatchLayout)).controller;
      scroll.jumpTo(900);
      await tester.pump();
      await tester.pump();
      final mini = rectOf(tester, FakeVideoView);
      expect(mini.width, 340);
      expect(mini.bottom, lessThanOrEqualTo(804));
      expect(find.byType(VideoProgressBar), findsNothing);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      expect(rectOf(tester, FakeVideoView).bottom, lessThanOrEqualTo(0));
      expect(player.toggled, 0);

      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(rectOf(tester, FakeVideoView), before);
      expect(FakeVideoView.created, 1);
    });
  });

  testWidgets('视频信息没到时，页面、推荐、评论都已经在了', (tester) async {
    final client = FakeBiliClient()..detailGate = Completer<void>();
    await openPage(tester, const Size(1344, 804), client: client);
    expect(client.detailCalls, hasLength(1));
    expect(player.opened, 0);
    expect(find.text(sampleVideo.title), findsOneWidget);
    expect(find.text(sampleVideo.upName), findsWidgets);
    expect(find.byType(RelatedVideoTile), findsWidgets);
    expect(client.requestsTo('/x/v2/reply/main'), hasLength(1));
    client.detailGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(player.opened, 1);
    expect(client.requestsTo('/x/v2/reply/main'), hasLength(1), reason: '信息到了不用重取评论');
    expect(find.text('9.6万'), findsOneWidget, reason: '点赞数补上了');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('画面出来之前垫着封面', (tester) async {
    await openPage(tester, const Size(1344, 804));
    Finder poster() => find.descendant(
      of: find.byType(VideoStage),
      matching: find.byWidgetPredicate((widget) => widget is Image && widget.colorBlendMode == BlendMode.srcATop),
    );
    expect(poster(), findsNothing);
    unawaited(hub.session!.open(sampleVideos(1).single));
    await tester.pump();
    expect(poster(), findsOneWidget);
    await tester.pump();
    player.emit(duration: const Duration(seconds: 200), position: const Duration(milliseconds: 30));
    await tester.pump();
    await tester.pump();
    expect(poster(), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  group('控制', () {
    testWidgets('键盘快捷键', (tester) async {
      await openPage(tester, const Size(1344, 804));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(player.toggled, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(player.seeks, const [Duration(seconds: 30), Duration(seconds: 10)]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      expect(store.settings.danmaku.enabled, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(player.volumes.last, 95);
      expect(store.settings.volume, 95);
      expect(find.text('音量 95%'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      expect(player.volumes.last, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      expect(player.volumes.last, 95, reason: '取消静音回到原来的音量');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('音量 95%'), findsNothing);
    });

    testWidgets('按住右方向键或画面 3 倍速，松开恢复', (tester) async {
      await openPage(tester, const Size(1344, 804));
      hub.session!.setRate(1.25);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      expect(player.rates.last, 1.25);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(player.rates.last, 3);
      expect(find.text('3.0× 倍速播放中'), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(player.rates.last, 1.25);
      expect(find.text('3.0× 倍速播放中'), findsNothing);
      expect(player.seeks, isEmpty, reason: '按住过就不再当成前进 10 秒');

      final press = await tester.startGesture(tester.getCenter(find.byType(FakeVideoView)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(player.rates.last, 3);
      await press.up();
      await tester.pump(const Duration(milliseconds: 400));
      expect(player.rates.last, 1.25);
      expect(player.toggled, 0, reason: '长按不算点击');
      expect(store.settings.rate, 1.25);
    });

    testWidgets('按着右方向键时焦点去了别处，倍速照样恢复', (tester) async {
      await openPage(tester, const Size(1344, 804));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      expect(player.rates.last, 3);
      await tester.tap(find.descendant(of: find.byType(DanmakuInput), matching: find.byType(TextField)));
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(player.rates.last, 1);
      expect(player.seeks, isEmpty);
    });

    testWidgets('正在输入弹幕时按键不当快捷键，点回画面后恢复', (tester) async {
      await openPage(tester, const Size(1344, 804));
      await tester.tap(find.descendant(of: find.byType(DanmakuInput), matching: find.byType(TextField)));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(player.toggled, 0);
      expect(player.volumes, hasLength(1), reason: '只有开播前设的那一次');
      expect(videoFullscreen.value, isFalse);

      await tester.tapAt(tester.getCenter(find.byType(FakeVideoView)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(player.toggled, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(player.toggled, 2);
    });

    testWidgets('鼠标移到倍速上弹出菜单，选中后生效并收起', (tester) async {
      await openPage(tester, const Size(1344, 804));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('倍速')));
      await tester.pump();
      await tester.pump();
      expect(find.text('1.5x'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(find.text('1.5x')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('1.5x'));
      await tester.pump();
      expect(player.rates.last, 1.5);
      expect(store.settings.rate, 1.5);
      expect(find.text('2.0x'), findsNothing);
      expect(find.text('1.5x'), findsOneWidget, reason: '按钮上显示当前倍速');
    });

    testWidgets('清晰度菜单切换后从当前位置重新打开', (tester) async {
      await openPage(tester, const Size(1344, 804));
      await tester.tap(find.text('1080P'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('高清 720P'));
      await tester.pump();
      await tester.pump();
      expect(store.settings.quality, 64);
      expect(player.opened, 2);
    });
  });

  // Windows 上界面每画一次都要重画、拷贝整个窗口，窗口大的时候很贵
  testWidgets('放着视频不动鼠标时，界面一秒只重画几次', (tester) async {
    await openPage(tester, const Size(1664, 984));
    store.updateSettings(store.settings.copyWith(danmaku: store.settings.danmaku.copyWith(enabled: false)));
    player.emit(playing: true);
    for (var second = 0; second < 8; second++) {
      await tester.pump(const Duration(seconds: 1));
    }

    /// 一段 25 帧的视频放三秒，界面自己排了几帧。
    Future<int> frames(int from) async {
      var count = 0;
      for (var step = 0; step < 75; step++) {
        player.emit(position: Duration(seconds: from, milliseconds: step * 40));
        await tester.idle();
        if (tester.binding.hasScheduledFrame) count++;
        await tester.pump(const Duration(milliseconds: 40));
      }
      return count;
    }

    expect(tester.binding.transientCallbackCount, 0, reason: '没有一直在转的动画');
    expect(await frames(30), lessThanOrEqualTo(15));
  });

  testWidgets('简介默认收起，可以展开再收起', (tester) async {
    await openPage(tester, const Size(812, 900));
    final collapsed = rectOf(tester, VideoDescription).height;
    await tester.ensureVisible(find.text('展开'));
    await tester.pump();
    await tester.tap(find.text('展开'));
    await tester.pump();
    expect(rectOf(tester, VideoDescription).height, greaterThan(collapsed));
    expect(find.text('收起'), findsOneWidget);
  });

  testWidgets('转载标记只在对应的投稿上显示', (tester) async {
    Future<void> pump({bool reprint = false, bool noReprint = false}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoWatchHeader(
            title: '标题',
            views: 1,
            danmakuCount: 1,
            pubdate: 0,
            reprint: reprint,
            noReprint: noReprint,
            onBack: () {},
          ),
        ),
      ),
    );
    await pump();
    expect(find.textContaining('转载'), findsNothing);
    await pump(reprint: true);
    expect(find.text('转载'), findsOneWidget);
    await pump(noReprint: true);
    expect(find.text('未经作者授权，禁止转载'), findsOneWidget);
  });

  testWidgets('封面卡片：数据压在封面上，没有数据时不写 0', (tester) async {
    Future<void> pump(BiliVideo video) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              height: 210,
              child: VideoGridCard(video: video, onTap: () {}),
            ),
          ),
        ),
      ),
    );
    await pump(sampleVideos(1).single);
    final cover = tester.getRect(find.byType(AspectRatio));
    for (final text in ['9600', '90', '01:35']) {
      expect(cover.contains(tester.getCenter(find.text(text))), isTrue, reason: text);
    }
    expect(tester.getTopLeft(find.textContaining('阿黄的录音棚')).dy, greaterThan(cover.bottom));
    await pump(const BiliVideo(bvid: 'BV1', aid: 1, title: '标题', cover: '', upName: 'UP'));
    expect(find.text('0'), findsNothing);
    expect(find.text('UP'), findsOneWidget);
  });

  test('音量设置：旧版本存的设置没有这一项时按 100', () {
    final old = VideoSettings.fromJson({'quality': 64, 'rate': 1.5});
    expect(old.volume, 100);
    expect(old.muted, isFalse);
    final saved = VideoSettings.fromJson(old.copyWith(volume: 35, muted: true).toJson());
    expect((saved.volume, saved.muted, saved.quality), (35, true, 64));
  });

  test('发布日期', () {
    final seconds = DateTime(2025, 3, 7, 9, 5, 2).millisecondsSinceEpoch ~/ 1000;
    expect(formatPubdate(seconds), '2025-03-07 09:05:02');
    expect(formatPubdate(seconds, full: false, now: DateTime(2025, 12)), '03-07');
    expect(formatPubdate(seconds, full: false, now: DateTime(2026)), '2025-03-07');
    expect(formatPubdate(0), '');
  });

  testWidgets('弹幕有实心的填充色，不是只剩描边', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RepaintBoundary(
          key: key,
          child: const ColoredBox(
            color: Color(0xFF0000FF),
            child: DanmakuOverlay(
              items: [BiliDanmaku(progressMs: 0, mode: 5, fontSize: 25, color: 0xFFFFFF, content: 'AAAA')],
              settings: DanmakuSettings(opacity: 1),
              position: Duration(seconds: 1),
              duration: Duration(minutes: 1),
            ),
          ),
        ),
      ),
    );
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    var white = 0;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      for (var offset = 0; offset < data.lengthInBytes; offset += 4) {
        if (data.getUint8(offset) > 240 && data.getUint8(offset + 1) > 240) white++;
      }
    });
    // 测试字体的每个字是一个 15×15 的实心方块：四个字大约 900 像素，只剩描边时是 0
    expect(white, greaterThan(500));
  });
}
