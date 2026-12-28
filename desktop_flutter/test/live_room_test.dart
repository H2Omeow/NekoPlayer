import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_bar.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_chat_log.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_home.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_prefs.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_room_page.dart';
import 'package:nekoplayer_desktop/ui/video/live/live_session.dart';
import 'package:nekoplayer_desktop/ui/video/video_article_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_search_page.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_live.dart';
import 'package:nekoplayer_desktop/video/bili_live_chat.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';
import 'live_fakes.dart';
import 'video_fakes.dart';

late FakeVideoPlayer player;
late FakeBiliClient client;
late PlayerController music;
late VideoHub hub;
var status = 1;
final content = GlobalKey<NavigatorState>();

Future<void> openShell(WidgetTester tester, {Size size = const Size(1280, 800), bool keepPlaying = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  player = FakeVideoPlayer();
  client = FakeBiliClient();
  serveLive(client, status: () => status);
  music = PlayerController(engine: FakeEngine(), store: MemoryStore());
  await music.initialize();
  hub = await fakeHub(player: player, client: client, music: music, nextPlayer: () => player = FakeVideoPlayer());
  hub.store!.updateSettings(hub.store!.settings.copyWith(keepPlaying: keepPlaying));
  await tester.pumpWidget(
    MaterialApp(
      theme: nekoTheme(),
      home: HubHost(
        hub: hub,
        child: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: Navigator(
                  key: content,
                  onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const Text('首页')),
                ),
              ),
              ListenableBuilder(
                listenable: hub,
                builder: (context, _) => hub.live == null || !hub.showVideo
                    ? const SizedBox()
                    : LiveBar(
                        hub: hub,
                        session: hub.live!,
                        onOpen: () => hub.showLivePage(content.currentState!),
                      ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openRoom(WidgetTester tester, [int id = 5001]) async {
  hub.openRoom(content.currentContext!, id);
  await settle(tester);
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    useAccount(const BiliAccount());
    status = 1;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
  });

  test('慢得多就快放追上，慢太多重新取流', () {
    Duration at(int seconds) => Duration(seconds: seconds);
    expect(catchUpSpeed(at(2), 1), 1);
    expect(catchUpSpeed(at(5), 1), 1);
    expect(catchUpSpeed(at(9), 1), 1.1);
    expect(catchUpSpeed(at(5), 1.1), 1.1);
    expect(catchUpSpeed(at(3), 1.1), 1);
    expect(catchUpSpeed(at(31), 1), isNull);
    expect([for (var n = 0; n < 8; n++) reconnectDelay(n).inSeconds], [0, 1, 2, 4, 8, 15, 15, 15]);
  });

  group('会话', () {
    late LiveSession session;

    Future<void> open(WidgetTester tester) async {
      player = FakeVideoPlayer();
      client = FakeBiliClient();
      serveLive(client, status: () => status);
      session = LiveSession(
        client: client,
        store: await VideoSettingsStore.open(),
        roomId: 6,
        createSurface: fakeSurface(player),
        chatFeed: (_, id) => silentChat(id),
      );
      await settle(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await session.close(afterFrame: false);
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('打开就放第一条线路，断了换一条再连', (tester) async {
      await open(tester);
      expect(session.realId, 5001);
      expect(player.sources.single.uri, contains('a.example.test/live/264.flv'));
      player.emit(position: const Duration(seconds: 1));
      await tester.pump();
      expect(session.stalled, isFalse);
      player.emit(completed: true);
      await tester.pump();
      expect(session.reconnecting, isTrue);
      await settle(tester);
      expect(player.sources.last.uri, contains('b.example.test/live/264.flv'));
      await close(tester);
    });

    testWidgets('一直没有数据会重连，几次不行就停下，手动刷新能再来', (tester) async {
      await open(tester);
      await tester.pump(const Duration(minutes: 4));
      expect(player.opened, 1 + LiveSession.maxReconnects);
      expect(session.playError, isNotNull);
      await session.refresh();
      await tester.pump();
      expect(session.playError, isNull);
      expect(player.opened, 2 + LiveSession.maxReconnects);
      await close(tester);
    });

    testWidgets('攒了太多就加速，追上后恢复；暂停再播回到最新', (tester) async {
      await open(tester);
      player.emit(position: const Duration(seconds: 5), buffer: const Duration(seconds: 17));
      await tester.pump(const Duration(seconds: 1));
      expect(player.rates.last, 1.1);
      player.emit(position: const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 1));
      expect(player.rates.last, 1);
      final opened = player.opened;
      await session.pause();
      expect(player.isPlaying, isFalse);
      await tester.pump(const Duration(seconds: 30));
      expect(player.opened, opened);
      await session.resume();
      expect(player.opened, opened + 1);
      await close(tester);
    });

    testWidgets('下播、轮播、再开播', (tester) async {
      await open(tester);
      session.receive([const LiveStopped(round: false)]);
      expect(session.status, LiveStatus.offline);
      expect(player.stopped, 1);
      expect(session.watchable, isFalse);
      status = 2;
      await session.openStream(fresh: true);
      expect(session.status, LiveStatus.round);
      expect(session.round!.title, '上次的录像');
      expect(player.sources.last.start, const Duration(seconds: 65));
      status = 1;
      session.receive([const LiveStarted()]);
      await settle(tester);
      expect(session.status, LiveStatus.live);
      await close(tester);
    });

    testWidgets('人数、标题跟着消息变；没登录按最短的长度发弹幕', (tester) async {
      await open(tester);
      session.receive([
        const LiveWatched('3万人看过'),
        const LiveOnline(9),
        const LiveLikes(50000),
        const LiveRoomChanged('换个标题', '', ''),
        const LiveNotice('注意言行', cut: false),
      ]);
      expect((session.watched, session.online, session.likes), ('3万人看过', 9, 50000));
      expect((session.room!.title, session.room!.area, session.notice), ('换个标题', '编程', '注意言行'));
      expect(session.danmakuLength, liveDanmakuLength);
      useAccount(const BiliAccount(isLogin: true, mid: 7, name: '我'));
      session.refreshAccount();
      await tester.pump();
      expect(session.danmakuLength, 30);
      await close(tester);
    });
  });

  testWidgets('离开页面接着放，底部能回来、能关掉', (tester) async {
    await openShell(tester);
    await openRoom(tester);
    expect(find.byType(LiveRoomPage), findsOneWidget);
    player.emit(position: const Duration(seconds: 1));
    content.currentState!.pop();
    await settle(tester);
    expect(find.byType(LiveBar), findsOneWidget);
    expect(hub.live!.closed, isFalse);
    await tester.tap(find.byKey(const ValueKey('live-bar-open')));
    await settle(tester);
    expect(find.byType(LiveRoomPage), findsOneWidget);
    expect(player.opened, 1);
    await tester.tap(find.byTooltip('关闭直播'));
    await settle(tester);
    expect(find.byType(LiveRoomPage), findsNothing);
    expect(hub.live, isNull);
    expect(player.disposed, isTrue);
  });

  testWidgets('没开「离开后继续播放」或者没开播，返回就关掉', (tester) async {
    await openShell(tester, keepPlaying: false);
    await openRoom(tester);
    content.currentState!.pop();
    await settle(tester);
    expect(hub.live, isNull);
    hub.store!.updateSettings(hub.store!.settings.copyWith(keepPlaying: true));
    status = 0;
    await openRoom(tester);
    expect(find.textContaining('未开播'), findsWidgets);
    content.currentState!.pop();
    await settle(tester);
    expect(hub.live, isNull);
  });

  testWidgets('直播、点播和音乐同时只有一个在放', (tester) async {
    await openShell(tester);
    unawaited(music.play([
      Track.fromOnline(const OnlineSong(provider: MusicProvider.netease, id: '1', title: '歌', artist: '歌手')),
    ], 0));
    await settle(tester);
    await openRoom(tester);
    expect(music.playing, isFalse);
    final live = hub.live!;
    expect(hub.remote!.title, live.room!.title);
    unawaited(music.toggle());
    await settle(tester);
    expect(live.wanted, isFalse);
    await live.resume();
    await settle(tester);
    expect(music.playing, isFalse);

    hub.openVideo(content.currentContext!, sampleVideo);
    await settle(tester);
    expect(live.closed, isTrue);
    expect(hub.live, isNull);
    expect(find.byType(VideoPlayerPage), findsOneWidget);
    // 从视频返回直播间，重新进房
    content.currentState!.pop();
    await settle(tester);
    expect(hub.live, isNotNull);
    expect(hub.session!.active, isFalse);
    expect(find.byType(LiveRoomPage), findsOneWidget);
  });

  testWidgets('窄窗口和宽窗口都放得下，快捷键能用', (tester) async {
    await openShell(tester, size: const Size(520, 700));
    await openRoom(tester);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1600, 900);
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(hub.live!.wanted, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    expect(hub.live!.volume, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    expect(hub.live!.settings.danmaku.enabled, isFalse);
    await tester.tap(find.text('高能榜'));
    await settle(tester);
    expect(find.text('听众 1'), findsOneWidget);
    await tester.tap(find.text('大航海 23'));
    await settle(tester);
    expect(find.text('船员 1'), findsOneWidget);
  });

  testWidgets('往上翻聊天时不自己滚回去', (tester) async {
    await openShell(tester);
    await openRoom(tester);
    final live = hub.live!;
    void say(int from, int count) => live.receive([
      for (var index = from; index < from + count; index++) LiveDanmaku(name: '甲', text: '第 $index 条'),
    ]);
    say(0, 100);
    await settle(tester);
    expect(find.textContaining('第 99 条'), findsWidgets);
    await tester.drag(find.textContaining('第 95 条').last, const Offset(0, 300));
    await settle(tester);
    expect(live.chat.following, isFalse);
    final visible = find.textContaining('第 85 条').last;
    final at = tester.getTopLeft(visible);
    say(100, 150);
    await settle(tester);
    expect(tester.getTopLeft(find.textContaining('第 85 条').last), at);
    expect(live.chat.lines, hasLength(LiveChatLog.keep));
    await tester.tap(find.text('150 条新消息'));
    await settle(tester);
    expect(find.textContaining('第 249 条'), findsWidgets);
  });

  testWidgets('直播分区：选分区、不感兴趣、没登录的提示', (tester) async {
    await openShell(tester);
    content.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => Scaffold(body: LiveHome(hub: hub, placeholder: const SizedBox()))),
    );
    await settle(tester);
    expect(find.text('登录后看看关注的人谁在直播'), findsOneWidget);
    expect(find.textContaining('猫耳机研究所'), findsWidgets);
    final asked = <Uri>[];
    final route = client.routes['/room/v3/area/getRoomList']!;
    client.routes['/room/v3/area/getRoomList'] = (uri) {
      asked.add(uri);
      return route(uri);
    };
    await tester.tap(find.widgetWithText(ChoiceChip, '知识'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '编程'));
    await settle(tester);
    expect(asked.last.queryParameters['parent_area_id'], '11');
    expect(asked.last.queryParameters['area_id'], '1101');
    expect(LivePrefs.instance.visible([parseLiveCard(liveCardJson(0))]), hasLength(1));
    LivePrefs.instance.hide(42);
    expect(LivePrefs.instance.visible([parseLiveCard(liveCardJson(0))]), isEmpty);
    LivePrefs.instance.unhide(42);

    // 切走再回来还是原来的分区和内容，不重新加载
    asked.clear();
    content.currentState!.pop();
    await settle(tester);
    content.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => Scaffold(body: LiveHome(hub: hub, placeholder: const SizedBox()))),
    );
    await settle(tester);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '编程')).selected, isTrue);
    expect(find.textContaining('猫耳机研究所'), findsWidgets);
    expect(asked, isEmpty);
    hub.home.live.refresh();
    await settle(tester);
    expect(asked, isNotEmpty);
  });

  testWidgets('搜索各类分开翻，专栏在应用里看', (tester) async {
    await openShell(tester);
    content.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => VideoSearchPage(hub: hub, initialQuery: '猫')),
    );
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '用户'));
    await settle(tester);
    expect(find.text('知名宠物 UP 主'), findsWidgets);
    await tester.tap(find.widgetWithText(ChoiceChip, '直播'));
    await settle(tester);
    expect(find.text('猫的直播间 0'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '番剧'));
    await settle(tester);
    expect(find.text('猫的报恩'), findsWidgets);
    await tester.tap(find.widgetWithText(ChoiceChip, '专栏'));
    await settle(tester);
    await tester.tap(find.textContaining('给猫听的歌单：').first);
    await settle(tester);
    expect(find.byType(VideoArticlePage), findsOneWidget);
    expect(find.text('大提琴独奏', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
