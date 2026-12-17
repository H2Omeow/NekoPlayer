import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/shell/player_bar.dart';
import 'package:nekoplayer_desktop/ui/video/video_bar.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_music_actions.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_space_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_widgets.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';
import 'video_fakes.dart';

late FakeVideoPlayer player;
late FakeBiliClient client;
late FakeEngine engine;
late PlayerController music;
late VideoHub hub;

/// 从底部播放条打开音乐播放器的次数。
var playerOpened = 0;
final content = GlobalKey<NavigatorState>();

Track song(String id) =>
    Track.fromOnline(OnlineSong(provider: MusicProvider.netease, id: id, title: '歌 $id', artist: '歌手'));

/// 和外壳一样的骨架：内容区有自己的导航栈，底部是播放条。
Future<void> openShell(WidgetTester tester, {
  Size size = const Size(1280, 800),
  BiliDetail? detail,
  bool keepPlaying = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  player = FakeVideoPlayer();
  client = FakeBiliClient();
  if (detail != null) client.details[detail.video.bvid] = detail;
  engine = FakeEngine();
  music = PlayerController(engine: engine, store: MemoryStore());
  await music.initialize();
  hub = await fakeHub(player: player, client: client, music: music, nextPlayer: () => player);
  hub.openPlayer = () => playerOpened++;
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
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (context) => Scaffold(
                      body: ListView(
                        children: [
                          VideoListRow(video: sampleVideo, hub: hub, onTap: () => hub.openVideo(context, sampleVideo)),
                          VideoListRow(
                            video: const BiliVideo(
                              bvid: 'BV1menu',
                              aid: 3,
                              title: '右键这个',
                              cover: '',
                              upName: '阿黄',
                              upMid: 5,
                            ),
                            hub: hub,
                            onTap: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: hub,
                builder: (context, _) => hub.showVideo
                    ? VideoBar(
                        hub: hub,
                        onOpen: () => hub.showPage(content.currentState!),
                        onOpenPlayer: () async {
                          if (await hub.continueAsMusic()) playerOpened++;
                        },
                      )
                    : PlayerBar(controller: music, onOpenPlayer: () {}),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var index = 0; index < 20; index++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> play(WidgetTester tester, {int at = 40}) async {
  await tester.tap(find.text(sampleVideo.title));
  await settle(tester);
  player.emit(
    duration: const Duration(seconds: 754),
    position: Duration(seconds: at),
  );
  await settle(tester);
}

Future<void> leave(WidgetTester tester) async {
  unawaited(content.currentState!.maybePop());
  await settle(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FakeVideoView.created = 0;
    playerOpened = 0;
  });

  group('底部播放条', () {
    testWidgets('默认返回就停掉视频，进度记着', (tester) async {
      await openShell(tester, keepPlaying: false);
      await play(tester);
      await leave(tester);
      expect((player.disposed, hub.session!.active), (true, false));
      expect(find.byType(PlayerBar), findsOneWidget);
      expect(hub.store!.positionOf(sampleVideo.bvid), isNotNull);
    });

    testWidgets('开了「返回后接着放」时离开播放页继续播，点「回到视频」回来不重新加载', (tester) async {
      await openShell(tester);
      expect(find.byType(PlayerBar), findsOneWidget);
      await play(tester);
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect(find.byType(VideoBar), findsOneWidget);
      await leave(tester);
      expect(find.byType(VideoPlayerPage), findsNothing);
      expect((player.isPlaying, player.disposed), (true, false));
      expect(find.byType(VideoBar), findsOneWidget);

      await tester.tap(find.byIcon(Icons.open_in_full_rounded));
      await settle(tester);
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect((player.opened, client.detailCalls.length), (1, 1));
      expect(hub.session!.position, const Duration(seconds: 40));
      expect(tester.takeException(), isNull);
    });

    testWidgets('播放条的暂停、进度、音量作用在视频上', (tester) async {
      await openShell(tester);
      await play(tester);
      await leave(tester);
      final volume = engine.volume;
      await tester.tap(find.byTooltip('暂停'));
      await settle(tester);
      expect(player.isPlaying, isFalse);
      expect(find.byType(VideoBar), findsOneWidget, reason: '暂停着也还是显示视频');
      final bar = find.byType(VideoBar);
      expect(find.descendant(of: bar, matching: find.text('00:40')), findsOneWidget);
      expect(find.descendant(of: bar, matching: find.text('12:34')), findsOneWidget);
      final sliders = find.descendant(of: bar, matching: find.byType(Slider));
      await tester.tapAt(tester.getCenter(sliders.first));
      await settle(tester);
      expect(player.seeks.single.inSeconds, closeTo(377, 8));
      await tester.tapAt(tester.getCenter(sliders.last));
      await settle(tester);
      expect(player.volumes.last, closeTo(50, 5));
      expect(engine.volume, volume);
    });

    testWidgets('关闭按钮停止并释放，播放条变回音乐', (tester) async {
      await openShell(tester);
      await play(tester);
      await leave(tester);
      await tester.tap(find.byTooltip('关闭视频'));
      await settle(tester);
      expect((player.disposed, hub.session!.active), (true, false));
      expect(find.byType(PlayerBar), findsOneWidget);
    });

    testWidgets('在播放页里点关闭，播放页一起关掉', (tester) async {
      await openShell(tester);
      await play(tester);
      await tester.tap(find.byTooltip('关闭视频'));
      await settle(tester);
      expect(find.byType(VideoPlayerPage), findsNothing);
      expect((player.disposed, tester.takeException()), (true, null));
    });

    for (final size in const [Size(1280, 800), Size(800, 600), Size(700, 600), Size(380, 700)]) {
      testWidgets('任何宽度都不溢出 $size', (tester) async {
        await openShell(tester, size: size);
        await play(tester);
        await leave(tester);
        expect(find.byType(VideoBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('和音乐互相让位', () {
    testWidgets('放视频时音乐暂停；不在播放页时放音乐，视频直接关掉', (tester) async {
      await openShell(tester);
      unawaited(music.play([song('1'), song('2')], 0));
      await settle(tester);
      expect(engine.playing, isTrue);
      await play(tester);
      expect((engine.playing, hub.showVideo), (false, true));
      await leave(tester);
      unawaited(music.toggle());
      await settle(tester);
      expect((engine.playing, player.disposed, hub.session!.active), (true, true, false));
      expect(find.byType(PlayerBar), findsOneWidget);
    });

    testWidgets('在播放页时放音乐只暂停视频；再点播放又换回来', (tester) async {
      await openShell(tester);
      unawaited(music.play([song('1')], 0));
      await settle(tester);
      await play(tester);
      unawaited(music.toggle());
      await settle(tester);
      expect((engine.playing, player.isPlaying, player.disposed), (true, false, false));
      expect(find.byType(PlayerBar), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
      expect((engine.playing, player.isPlaying), (false, true));
      expect(find.byType(VideoBar), findsOneWidget);
    });

    testWidgets('音乐在放的时候离开播放页，暂停着的视频不留在后台', (tester) async {
      await openShell(tester);
      unawaited(music.play([song('1')], 0));
      await settle(tester);
      await play(tester);
      unawaited(music.toggle());
      await settle(tester);
      await leave(tester);
      expect((player.disposed, engine.playing), (true, true));
    });
  });

  testWidgets('从 UP 主主页又点开视频时，播放页只有一个', (tester) async {
    await openShell(tester, keepPlaying: false);
    await play(tester);
    hub.openSpace(tester.element(find.byType(VideoPlayerPage)), 42, name: '猫耳机研究所');
    await settle(tester);
    expect(find.byType(VideoSpacePage), findsOneWidget);
    expect((hub.pageOpen, hub.pageVisible), (true, false));
    hub.openVideo(tester.element(find.byType(VideoSpacePage)), sampleVideo);
    await settle(tester);
    expect(find.byType(VideoPlayerPage, skipOffstage: false), findsOneWidget);
    expect(player.opened, 1, reason: '还是同一个视频，不重新加载');
    expect(tester.takeException(), isNull);
    await leave(tester);
    expect(find.byType(VideoSpacePage), findsOneWidget);
  });

  group('当音乐播放', () {
    const parts = [
      BiliPart(cid: 9, page: 1, title: '开场', durationSec: 200),
      BiliPart(cid: 10, page: 2, title: '正片', durationSec: 300),
    ];

    testWidgets('「听视频」从当前进度接着放，视频停掉', (tester) async {
      await openShell(tester, detail: detailOf(pages: parts));
      await play(tester, at: 40);
      await hub.session!.playPart(parts[1]);
      await settle(tester);
      player.emit(duration: const Duration(seconds: 300), position: const Duration(seconds: 66));
      await settle(tester);
      await tester.tap(find.byTooltip('转成音乐接着放，视频停掉'));
      await settle(tester);
      expect((player.disposed, find.byType(VideoPlayerPage).evaluate().length), (true, 0));
      expect(playerOpened, 1);
      expect(music.current!.online!.id, 'BV1sample0001_p2');
      expect(music.current!.title, startsWith('正片 - '));
      expect(engine.position, const Duration(seconds: 66));
      expect(engine.playing, isTrue);
      expect(find.byType(PlayerBar), findsOneWidget);
    });

    Future<void> tapBar(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('video-bar-open')));
      await settle(tester);
    }

    testWidgets('点播放条里的视频：转成音乐接着放并打开播放器，原来的播放列表还在', (tester) async {
      await openShell(tester, detail: detailOf(pages: parts));
      unawaited(music.play([song('1'), song('2')], 0));
      await settle(tester);
      await play(tester, at: 40);
      await hub.session!.playPart(parts[1]);
      await settle(tester);
      player.emit(duration: const Duration(seconds: 300), position: const Duration(seconds: 66));
      await settle(tester);
      await leave(tester);
      expect(find.byTooltip('打开播放器'), findsOneWidget);
      await tapBar(tester);
      expect((playerOpened, player.disposed, hub.showVideo), (1, true, false));
      expect(music.current!.online!.id, 'BV1sample0001_p2');
      expect((engine.position, engine.playing), (const Duration(seconds: 66), true));
      expect(music.queue.map((track) => track.online!.id), ['1', 'BV1sample0001', 'BV1sample0001_p2', '2']);

      // 回到画面：同一个分 P、同一个位置
      player = FakeVideoPlayer();
      unawaited(hub.watchFrom(content.currentState!, sampleVideo, page: 2, start: const Duration(seconds: 70)));
      await settle(tester);
      player.emit(duration: const Duration(seconds: 300));
      await settle(tester);
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect((hub.session!.cid, player.sources.last.start), (10, const Duration(seconds: 70)));
      expect((engine.playing, hub.showVideo), (false, true));

      // 再点一次不会越加越多
      await leave(tester);
      await tapBar(tester);
      expect((playerOpened, music.queue.length, music.queueIndex), (2, 4, 2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('视频暂停着时打开播放器也保持暂停', (tester) async {
      await openShell(tester);
      await play(tester, at: 40);
      await leave(tester);
      await tester.tap(find.byTooltip('暂停'));
      await settle(tester);
      await tapBar(tester);
      expect((playerOpened, engine.playing, hub.showVideo), (1, false, false));
      expect((music.current!.online!.id, engine.position), ('BV1sample0001', const Duration(seconds: 40)));
    });

    testWidgets('转不成音乐时视频接着放', (tester) async {
      await openShell(tester);
      await play(tester, at: 40);
      await leave(tester);
      engine.failOpen = true;
      await tapBar(tester);
      expect((playerOpened, hub.showVideo, player.disposed, player.isPlaying), (0, true, false, true));
    });

    testWidgets('互动视频没法当音乐放，点播放条仍回到视频', (tester) async {
      await openShell(tester, detail: detailOf(interactive: true));
      await play(tester, at: 40);
      await leave(tester);
      expect(hub.canContinueAsMusic, isFalse);
      await tapBar(tester);
      expect((playerOpened, find.byType(VideoPlayerPage).evaluate().length), (0, 1));
    });

    testWidgets('更多菜单：加入播放列表、全部分 P、收藏，不影响正在看的视频', (tester) async {
      await openShell(tester, detail: detailOf(pages: parts));
      await play(tester);
      Future<void> choose(String label) async {
        await tester.tap(find.byIcon(Icons.more_horiz));
        await settle(tester);
        expect(find.text(videoMusicHint), findsOneWidget);
        await tester.tap(find.text(label));
        await settle(tester);
      }

      await choose('加入播放列表');
      expect(music.queue.map((track) => track.online!.id), ['BV1sample0001']);
      await choose('全部分 P 加入播放列表');
      expect(music.queue.map((track) => track.online!.id), ['BV1sample0001', 'BV1sample0001', 'BV1sample0001_p2']);
      await choose('收藏为歌曲');
      expect(music.favorites, contains(music.queue.first.path));
      await choose('从「我喜欢」移除');
      expect(music.favorites, isEmpty);
      expect((engine.playing, player.isPlaying, hub.showVideo), (false, true, true));
      expect(client.posts, isEmpty, reason: '和 B 站收藏夹无关');
    });

    testWidgets('视频卡片右键和长按都有菜单', (tester) async {
      await openShell(tester);
      client.details['BV1menu'] = detailOf(
        video: const BiliVideo(bvid: 'BV1menu', aid: 3, title: '右键这个', cover: '', upName: '阿黄'),
        cid: 5,
      );
      await tester.tap(find.text('右键这个'), buttons: 2);
      await settle(tester);
      await tester.tap(find.text('当音乐播放'));
      await settle(tester);
      expect((music.current!.online!.id, engine.playing), ('BV1menu', true));
      await tester.longPress(find.widgetWithText(VideoListRow, '右键这个'));
      await settle(tester);
      expect(find.text('添加到歌单…'), findsOneWidget);
      await tester.tap(find.text('查看 UP 主主页'));
      await settle(tester);
      expect(tester.widget<VideoSpacePage>(find.byType(VideoSpacePage)).mid, 5);
    });

    testWidgets('整个收藏夹一起当音乐播放', (tester) async {
      await openShell(tester);
      unawaited(hub.playAllAsMusic(sampleVideos(3)));
      await settle(tester);
      expect((music.queue.length, engine.playing), (3, true));
      expect(music.queue.first.artist, '阿黄的录音棚');
    });
  });
}
