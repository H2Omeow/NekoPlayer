// Renders key screens to PNG for visual review:
//   NEKO_UI_PREVIEW_DIR=/tmp/neko-preview flutter test test/ui_preview_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/data/plugin_subscriptions.dart';
import 'package:nekoplayer_desktop/data/plugins/plugin_runtime.dart';
import 'package:nekoplayer_desktop/domain/music_plugin.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/cloud_files_page.dart';
import 'package:nekoplayer_desktop/ui/festival/countdown_card.dart';
import 'package:nekoplayer_desktop/ui/neko_app.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/social/social_profile.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_login_dialog.dart';
import 'package:nekoplayer_desktop/domain/lyric_source.dart';
import 'package:nekoplayer_desktop/ui/video/video_mine_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_search_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_stage.dart';
import 'package:nekoplayer_desktop/ui/video/video_watch_layout.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:nekoplayer_desktop/video/bili_music.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'cloud_fakes.dart';
import 'fakes.dart';
import 'festival_fakes.dart';
import 'festival_stage.dart';
import 'social_fakes.dart';
import 'video_fakes.dart';

final String? _output = Platform.environment['NEKO_UI_PREVIEW_DIR'];

Future<void> _loadFont(String family, String path) async {
  final bytes = await File(path).readAsBytes();
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await loader.load();
}

// 有的页面一直有动画（加载占位、转动的唱片），等不到静止：最多等 5 秒，之后截当前这一帧。
Future<void> _settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  } on FlutterError {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

// 子页面不一定有标准返回按钮：找不到就直接弹出最内层能返回的导航。
Future<void> _back(WidgetTester tester) async {
  if (find.byType(BackButton).evaluate().isNotEmpty) {
    await tester.pageBack();
  } else {
    final navigators = tester.stateList<NavigatorState>(find.byType(Navigator));
    for (final navigator in navigators.toList().reversed) {
      if (navigator.canPop()) {
        navigator.pop();
        break;
      }
    }
  }
  await _settle(tester);
}

Future<void> _capture(WidgetTester tester, String name) async {
  await _settle(tester);
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('preview-root')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '${_output!}/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
  });
}

/// 截图用的 B 站数据：弹幕、多 P + 合集、互动视频、搜索推荐。
FakeBiliClient _previewClient() {
  final client = FakeBiliClient(
    danmakuItems: [
      for (var index = 0; index < 60; index++)
        BiliDanmaku(
          progressMs: 60000 + index * 700,
          mode: index % 12 == 5 ? 5 : 1,
          fontSize: 25,
          color: index % 4 == 1 ? 0xFFD54F : 0xFFFFFF,
          content: const ['前方高能', '这个配置真不错', '哈哈哈哈哈', '已三连', 'BGM 好听'][index % 5],
        ),
    ],
  );
  final videos = sampleVideos(6);
  client.details[videos[0].bvid] = detailOf(
    video: videos[0],
    cid: 101,
    pages: [
      for (var page = 1; page <= 24; page++)
        BiliPart(
          cid: 100 + page,
          page: page,
          title: page == 3 ? '这一节的名字特别特别长，用来看看列表里会不会把时长挤出去' : '第 $page 节 基础练习',
          durationSec: 754,
        ),
    ],
    season: BiliSeason(
      id: 1,
      title: '从零开始的录音教程',
      episodes: [
        for (final video in videos)
          BiliEpisode(
            bvid: video.bvid,
            aid: video.aid,
            cid: 1,
            title: video.title,
            durationSec: video.durationSec,
          ),
      ],
    ),
  );
  client.details[videos[1].bvid] = detailOf(
    video: videos[1],
    interactive: true,
  );
  client.routes['/x/player/wbi/v2'] = (_) => {
    'code': 0,
    'data': {
      'interaction': {'graph_version': 1},
    },
  };
  client.routes['/x/stein/edgeinfo_v2'] = (_) => {
    'code': 0,
    'data': {
      'edge_id': 1,
      'hidden_vars': [
        {'id_v2': r'$a', 'value': 3, 'type': 1, 'is_show': 1, 'name': '好感度'},
      ],
      'edges': {
        'questions': [
          {
            'type': 1,
            'start_time_r': 8000,
            'duration': 60000,
            'pause_video': 1,
            'title': '接下来去哪里？',
            'choices': [
              {'id': 2, 'cid': 22, 'option': '去天台看星星', 'is_default': 1},
              {'id': 3, 'cid': 33, 'option': '回家写作业'},
              {'id': 4, 'cid': 44, 'option': '去便利店买一份很长很长名字的限定布丁'},
            ],
          },
        ],
      },
    },
  };
  client.routes['/main/suggest'] = (_) => {
    'code': 0,
    'result': {
      'tag': [
        for (final word in ['和老鼠', 'meme', '咪', '猫头', '之茗', '娘跳舞', '箱', '鼠游戏'])
          {'value': '猫$word', 'name': '<em class="suggest_high_light">猫</em>$word'},
      ],
    },
  };
  return client;
}

/// 截图里不执行插件，只要内置订阅里的音源列表。
class _IdleRuntime implements PluginScriptRuntime {
  @override
  Future<Map<String, dynamic>> inspect(
    String script,
    Uri url, {
    String? format,
  }) async => const {};
  @override
  Future<Object?> invoke(
    MusicPluginSource source,
    String method,
    List<Object?> args,
  ) async => null;
}

Future<PlayerController> _sampleController() async {
  // 和正式版一样带上内置插件订阅，发现页的音源标签才和实际一致。
  // 同步读文件：测试的假时钟里等不到真实的异步 IO。
  final manifest = File(
    'assets/music_plugins/animemusic.json',
  ).readAsStringSync();
  final subscriptions = PluginSubscriptions(
    bundled: () async => manifest,
    runtime: _IdleRuntime(),
  );
  await subscriptions.initialize();
  final controller = PlayerController(
    engine: FakeEngine(),
    store: MemoryStore(),
    onlineSource: NativeMusicCatalog(
      initializeSessions: false,
      subscriptions: subscriptions,
    ),
  );
  await controller.initialize();
  const songs = [
    ('晴天', '周杰伦'),
    ('夜に駆ける', 'YOASOBI'),
    ('Blinding Lights', 'The Weeknd'),
    ('稻香', '周杰伦'),
    ('打上花火', 'DAOKO / 米津玄師'),
    ('起风了', '买辣椒也用券'),
    ('Shape of You', 'Ed Sheeran'),
    ('平凡之路', '朴树'),
  ];
  final tracks = [
    for (var index = 0; index < songs.length; index++)
      Track.fromOnline(
        OnlineSong(
          provider: MusicProvider.netease,
          id: '${index + 1}',
          title: songs[index].$1,
          artist: songs[index].$2,
          album: '示例专辑',
        ),
      ),
  ];
  await controller.importPlaybackQueue(
    tracks,
    PlaybackSession(
      paths: [for (final track in tracks) track.path],
      index: 0,
      position: const Duration(seconds: 42),
    ),
  );
  for (final track in tracks.take(3)) {
    controller.toggleFavorite(track);
  }
  final id = controller.createPlaylist('通勤路上')!;
  controller.createPlaylist('深夜循环');
  for (final track in tracks.skip(2).take(4)) {
    controller.addToPlaylist(id, track);
  }
  controller.history = [for (final track in tracks.reversed) track.path];
  controller.lyrics = parseLrc(
    '[00:30.00]故事的小黄花\n[00:34.00]从出生那年就飘着\n[00:38.00]童年的荡秋千\n'
    '[00:42.00]随记忆一直晃到现在\n[00:47.00]Re So So Si Do Si La\n'
    '[00:51.00]So La Si Si Si Si La Si La So\n[00:55.00]吹着前奏望着天空',
  );
  return controller;
}

/// 截图用的网络图片：按地址给一张固定的渐变图，封面上的文字才看得出效果。
class _GradientImages implements HttpClient {
  _GradientImages(this.images);
  final List<Uint8List> images;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _ImageRequest(
    images[(int.tryParse(url.pathSegments.last) ?? 0) % images.length],
  );
  @override
  set autoUncompress(bool value) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ImageRequest implements HttpClientRequest {
  _ImageRequest(this.bytes);
  final Uint8List bytes;
  @override
  final HttpHeaders headers = _NoHeaders();
  @override
  Future<HttpClientResponse> close() async => _ImageResponse(bytes);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ImageResponse extends Stream<List<int>> implements HttpClientResponse {
  _ImageResponse(this.bytes);
  final Uint8List bytes;
  @override
  int get statusCode => HttpStatus.ok;
  @override
  int get contentLength => bytes.length;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<List<Uint8List>> _gradients() async {
  final images = <Uint8List>[];
  for (var index = 0; index < 7; index++) {
    final recorder = ui.PictureRecorder();
    final hue = index * 51.0;
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 320, 180),
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(320, 180), [
          HSVColor.fromAHSV(1, hue, 0.45, 0.85).toColor(),
          HSVColor.fromAHSV(1, (hue + 60) % 360, 0.6, 0.5).toColor(),
        ]),
    );
    final image = await recorder.endRecording().toImage(320, 180);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    images.add(data!.buffer.asUint8List());
  }
  return images;
}

void main() {
  if (_output == null) return;
  late List<Uint8List> gradients;
  setUpAll(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    // 部分页面还在用旧版接口
    SharedPreferences.setMockInitialValues({});
    Directory(_output!).createSync(recursive: true);
    gradients = await _gradients();
    await _loadFont('Neko CJK', 'assets/fonts/NotoSansCJKsc-Regular.otf');
    final artifacts = File(Platform.resolvedExecutable).parent.parent.parent;
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      await _loadFont(
        'Roboto',
        '${artifacts.path}/material_fonts/Roboto-$weight.ttf',
      );
    }
    await _loadFont(
      'MaterialIcons',
      '${artifacts.path}/material_fonts/MaterialIcons-Regular.otf',
    );
  });

  for (final brightness in [Brightness.dark, Brightness.light]) {
    for (final size in [
      const Size(1440, 900),
      const Size(1000, 760),
      const Size(420, 860),
    ]) {
      final suffix = '${brightness.name}-${size.width.toInt()}';
      testWidgets('preview $suffix', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        // flutter_test draws shadows as solid shapes unless told otherwise.
        debugDisableShadows = false;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _sampleController();
        // 外观、性能等设置页要从 AppearanceScope 取控制器，和 NekoApp 一样放在 builder 里
        final appearance = AppearanceController()..readable = false;
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: nekoTheme(brightness: brightness),
              builder: (context, child) =>
                  AppearanceScope(controller: appearance, child: child!),
              home: PlayerShell(controller: controller),
            ),
          ),
        );
        await _capture(tester, 'home-$suffix');
        for (final (label, name) in [
          ('发现', 'discover'),
          ('视频', 'video'),
          ('社区', 'social'),
          ('我喜欢', 'favorites'),
          ('最近播放', 'recent'),
          ('全部歌曲', 'songs'),
          ('平台曲库', 'platform'),
          ('通勤路上', 'playlist'),
          ('音乐库', 'library'),
          ('设置', 'settings'),
        ]) {
          final target = find.text(label);
          if (target.evaluate().isEmpty) continue;
          await tester.tap(target.last);
          await _capture(tester, '$name-$suffix');
        }
        for (final (label, name) in [
          ('NekoPlayer 账号与云端同步', 'sync'),
          ('音乐平台账号', 'accounts'),
          ('桌面歌词与系统控制', 'desktop'),
          ('从旧版导入', 'legacy'),
          ('崩溃日志与诊断', 'diagnostics'),
          ('云存储', 'cloud'),
          ('音效', 'effects'),
          ('性能与动态歌词', 'performance'),
          ('音源与插件订阅', 'sources'),
          ('主题与背景', 'appearance'),
          ('下载管理', 'downloads'),
          ('离线缓存', 'cache'),
        ]) {
          final target = find.text(label);
          if (target.evaluate().isEmpty) continue;
          await tester.ensureVisible(target.last);
          await _settle(tester);
          await tester.tap(target.last);
          await _capture(tester, '$name-$suffix');
          await _back(tester);
        }
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: nekoTheme(brightness: brightness),
              home: FullPlayer(controller: controller),
            ),
          ),
        );
        await _capture(tester, 'player-$suffix');
        unawaited(controller.play([biliTrack(sampleVideo)], 0));
        await _settle(tester);
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: nekoTheme(brightness: brightness),
              home: FullPlayer(controller: controller, onWatchVideo: (_) {}),
            ),
          ),
        );
        await _capture(tester, 'player-bili-$suffix');
        controller
          ..lyrics = parseLrc('[00:00.00]故事的小黄花\n[00:04.00]从出生那年就飘着\n[00:08.00]童年的荡秋千\n[00:12.00]随记忆一直晃到现在')
          ..lyricSource = const SongLyric(origin: LyricOrigin.mine, owned: true)
          ..setLyricOffset(const Duration(milliseconds: -1300));
        await _settle(tester);
        // 上面直接改了字段，重新装一遍才会画出来
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: nekoTheme(brightness: brightness),
              home: FullPlayer(controller: controller, onWatchVideo: (_) {}),
            ),
          ),
        );
        await _settle(tester);
        if (find.text('歌词').evaluate().isNotEmpty) await tester.tap(find.text('歌词').first);
        await _settle(tester);
        if (find.text('调歌词').evaluate().isNotEmpty) {
          (controller.engine as FakeEngine)
            ..playing = true
            ..buffered = controller.position + const Duration(seconds: 70)
            ..buffering = true
            ..bufferSpeed = 86 * 1024
            ..emit();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(seconds: 2));
          await tester.tap(find.text('调歌词').last);
          await _settle(tester);
          await _capture(tester, 'player-tuning-$suffix');
          final save = find.text('保存…');
          if (save.evaluate().isNotEmpty) {
            await tester.tap(save);
            await _capture(tester, 'player-lyric-save-$suffix');
            await tester.tap(find.text('只存本机'));
            await tester.pump(const Duration(seconds: 5));
          }
          await tester.tap(find.text('修改歌词').last);
          await _capture(tester, 'player-lyric-editor-$suffix');
        }
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        debugDisableShadows = true;
      });
    }
  }

  // 视频播放页：放在真实外壳里（侧栏和底部播放条都占地方），数据和画面是假的。
  for (final (brightness, size) in [
    (Brightness.dark, const Size(1280, 800)),
    (Brightness.dark, const Size(1600, 900)),
    (Brightness.dark, const Size(1920, 1080)),
    (Brightness.dark, const Size(900, 760)),
    (Brightness.light, const Size(1600, 900)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('video player $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      debugNetworkImageHttpClientProvider = () => _GradientImages(gradients);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _sampleController();
      final appearance = AppearanceController()..readable = false;
      final player = FakeVideoPlayer();
      late VideoHub hub;
      final client = _previewClient();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            builder: (context, child) =>
                AppearanceScope(controller: appearance, child: child!),
            home: PlayerShell(
              controller: controller,
              createVideoHub: (music) => hub = VideoHub(
                client: client,
                music: music,
                createSurface: fakeSurface(player),
                probe: (_) async => true,
              ),
            ),
          ),
        ),
      );
      // 侧栏收成图标时没有文字，用悬停提示找
      final entry = find.text('视频');
      await tester.tap(
        entry.evaluate().isEmpty ? find.byTooltip('视频') : entry.last,
      );
      await _settle(tester);
      hub.openVideo(tester.element(find.byType(VideoPage)), sampleVideo);
      await _settle(tester);
      player.emit(
        duration: const Duration(seconds: 754),
        position: const Duration(seconds: 88),
        buffer: const Duration(seconds: 210),
      );
      await _settle(tester);
      // 网络图片的解码是真实的异步，假时钟等不到
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      await _capture(tester, 'video-player-$suffix');
      if (size.width == 1600 && brightness == Brightness.dark) {
        await tester.tap(find.text('1080P'));
        await _capture(tester, 'video-player-quality-$suffix');
        await tester.tapAt(const Offset(1400, 110));
        await tester.drag(
          find.byType(VideoWatchLayout),
          const Offset(0, -900),
          warnIfMissed: false,
        );
        await _capture(tester, 'video-player-mini-$suffix');
        await tester.drag(
          find.byType(VideoWatchLayout),
          const Offset(0, 900),
          warnIfMissed: false,
        );
        await _settle(tester);
        await tester.tap(find.byTooltip('全屏'));
        await _capture(tester, 'video-player-fullscreen-$suffix');
        await tester.tap(find.byTooltip('退出全屏').last);
        await _settle(tester);
      }
      if (size.width == 900) {
        await tester.drag(
          find.byType(VideoWatchLayout),
          const Offset(0, -560),
          warnIfMissed: false,
        );
        await _capture(tester, 'video-player-scrolled-$suffix');
      }
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      debugDisableShadows = true;
      debugNetworkImageHttpClientProvider = null;
    });
  }

  // B 站的其他页面：同样放在真实外壳里，宽窄都看。
  for (final (brightness, size) in [
    (Brightness.dark, const Size(1280, 800)),
    (Brightness.light, const Size(1600, 900)),
    (Brightness.dark, const Size(900, 760)),
    (Brightness.dark, const Size(420, 860)),
  ]) {
    final suffix =
        '${brightness.name}-${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('bili pages $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      debugNetworkImageHttpClientProvider = () => _GradientImages(gradients);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      useAccount(member);
      final controller = await _sampleController();
      final player = FakeVideoPlayer();
      final client = _previewClient();
      late VideoHub hub;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            home: PlayerShell(
              controller: controller,
              createVideoHub: (music) => hub = VideoHub(
                client: client,
                music: music,
                createSurface: fakeSurface(player),
                probe: (_) async => true,
              ),
            ),
          ),
        ),
      );
      final entry = find.text('视频');
      await tester.tap(
        entry.evaluate().isEmpty ? find.byTooltip('视频') : entry.last,
      );
      await _settle(tester);
      Future<void> shot(String name) async {
        await _settle(tester);
        // 网络图片的解码是真实的异步，假时钟等不到
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await _capture(tester, 'bili-$name-$suffix');
      }

      final navigator = Navigator.of(tester.element(find.byType(VideoPage)));
      final home = tester.element(find.byType(VideoPage));

      // 登录状态会被视频页从本机读一遍覆盖掉，这里再设成已登录
      useAccount(member);
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => VideoMinePage(hub: hub)),
      );
      await shot('mine-history');
      for (final (label, name) in [
        ('收藏夹', 'folders'),
        ('稍后再看', 'later'),
        ('关注', 'following'),
      ]) {
        await tester.tap(find.widgetWithText(ChoiceChip, label));
        await shot('mine-$name');
      }
      navigator.pop();
      await _settle(tester);

      hub.openSpace(home, 42, name: '猫耳机研究所');
      await shot('space-videos');
      await tester.tap(find.widgetWithText(ChoiceChip, '动态'));
      await shot('space-dynamics');
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -900),
      );
      await shot('space-dynamics-more');
      navigator.pop();
      await _settle(tester);

      navigator.push(
        MaterialPageRoute<void>(builder: (_) => VideoSearchPage(hub: hub)),
      );
      await _settle(tester);
      await tester.enterText(find.byType(TextField), '猫');
      await shot('search-suggest');
      navigator.pop();
      await _settle(tester);

      // 要拍离开后留在底部的播放条
      hub.store!.updateSettings(hub.store!.settings.copyWith(keepPlaying: true));
      // 多 P + 合集，右栏有选集；跳到上次的位置
      hub.openVideo(
        home,
        sampleVideos(1).single,
        start: const Duration(seconds: 125),
      );
      await _settle(tester);
      player.emit(
        duration: const Duration(seconds: 754),
        position: const Duration(seconds: 125),
        buffer: const Duration(seconds: 210),
      );
      await shot('watch-episodes');
      if (find.byTooltip('下载视频、音频或弹幕').evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip('下载视频、音频或弹幕').last);
        await shot('download');
        await tester.tap(find.text('取消').last);
        await _settle(tester);
      }
      final page = find.byType(VideoWatchLayout);
      await tester.drag(page, const Offset(0, -620), warnIfMissed: false);
      await shot('watch-comments');
      await tester.drag(page, const Offset(0, -500), warnIfMissed: false);
      await shot('watch-comments-more');
      navigator.pop();
      await shot('bar');

      // 互动视频
      hub.openVideo(home, sampleVideos(2).last);
      await _settle(tester);
      player.emit(
        duration: const Duration(seconds: 100),
        position: const Duration(seconds: 95),
      );
      await shot('story');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      useAccount(guest);
      debugDisableShadows = true;
      debugNetworkImageHttpClientProvider = null;
    });
  }

  testWidgets('video login and downloads', (tester) async {
    tester.view.physicalSize = const Size(1000, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Widget host(Widget child) => RepaintBoundary(
      key: const ValueKey('preview-root'),
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: nekoTheme(brightness: Brightness.dark), home: Scaffold(body: child)),
    );
    await tester.pumpWidget(host(BiliLoginDialog(client: FakeBiliClient())));
    await _capture(tester, 'bili-login');
    await tester.pumpWidget(
      host(
        const BrowserPicker(
          browsers: {'Chrome': [], 'Firefox': []},
          usual: 'Firefox',
          web: true,
        ),
      ),
    );
    await _capture(tester, 'bili-login-browsers');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('video search cards', (tester) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1;
    debugNetworkImageHttpClientProvider = () => _GradientImages(gradients);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final hub = await fakeHub(player: FakeVideoPlayer());
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: nekoTheme(brightness: Brightness.dark),
          home: HubHost(
            hub: hub,
            child: VideoSearchPage(hub: hub, initialQuery: '猫'),
          ),
        ),
      ),
    );
    await _settle(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 600)),
    );
    await _capture(tester, 'video-search-dark-1280x760');
    await tester.pumpWidget(const SizedBox());
    debugNetworkImageHttpClientProvider = null;
  });

  for (final (brightness, size) in const [
    (Brightness.dark, Size(1100, 900)),
    (Brightness.light, Size(420, 900)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('云存储 $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.reset);
      final client = FakeCloudClient();
      final transfers = fakeTransfers(client);
      final dir = Directory.systemTemp.createTempSync('neko-cloud-shot');
      addTearDown(() => dir.deleteSync(recursive: true));
      final source = File('${dir.path}/demo.mp4')..writeAsBytesSync([1, 2, 3]);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            home: CloudFilesPage(accounts: SignedInAccounts(), transfers: transfers),
          ),
        ),
      );
      await _capture(tester, 'cloud-files-$suffix');
      await tester.runAsync(() async {
        transfers.download(name: '夜航星 (Live).flac', size: 25165824, directory: dir.path, fileId: 'f0');
        final task = await transfers.upload(source.path, '毕业旅行混剪.mp4');
        transfers.pause(task);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      for (final (index, name) in const ['transfers', 'shares', 'quota', 'sponsor'].indexed) {
        final tab = find.byType(Tab).at(index + 1);
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await _capture(tester, 'cloud-$name-$suffix');
        if (name == 'quota') {
          await tester.tap(find.text('预支'));
          await _capture(tester, 'cloud-borrow-$suffix');
          await tester.tap(find.text('取消'));
          await _settle(tester);
        }
      }
      await tester.tap(find.byType(Tab).first, warnIfMissed: false);
      await _settle(tester);
      if (size.width > 500) {
        await tester.tap(find.byTooltip('分享').first);
        await _capture(tester, 'cloud-share-$suffix');
      }
      debugDisableShadows = true;
    });
  }

  // 元旦特别版：真实外壳里的主页和外观设置。
  for (final (brightness, size) in const [
    (Brightness.dark, Size(1440, 900)),
    (Brightness.light, Size(1440, 900)),
    (Brightness.light, Size(420, 860)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('festival shell $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.reset);
      final controller = await _sampleController();
      final appearance = AppearanceController(
        festival: FestivalRig(tester, beijing(2026, 12, 28, 19, 54, 54)).clock(),
      )..readable = false;
      appearance.theme = brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
      await appearance.festival.start();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness, festive: true),
            builder: (context, child) => AppearanceScope(controller: appearance, child: child!),
            home: PlayerShell(controller: controller),
          ),
        ),
      );
      await _capture(tester, 'festival-home-$suffix');
      await tester.tap(find.byType(CountdownCard));
      await _capture(tester, 'festival-time-$suffix');
      await tester.tap(find.text('完成'));
      await _settle(tester);
      await tester.tap(find.text('设置').last);
      await _settle(tester);
      await tester.ensureVisible(find.text('主题与背景').last);
      await _settle(tester);
      await tester.tap(find.text('主题与背景').last);
      await _capture(tester, 'festival-appearance-$suffix');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      appearance.dispose();
      debugDisableShadows = true;
    });
  }

  // 元旦前后每个阶段的卡片，和盖上来的画面。
  for (final (brightness, size) in const [
    (Brightness.dark, Size(1100, 800)),
    (Brightness.light, Size(420, 860)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    FestivalStage stageOf(WidgetTester tester) {
      debugDisableShadows = false;
      // 上一个用例拆过的红包、抽过的签不能留到这一个
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      SharedPreferences.setMockInitialValues({});
      return FestivalStage(
        tester,
        brightness: brightness,
        frame: (app) => RepaintBoundary(key: const ValueKey('preview-root'), child: app),
      );
    }

    final playing = [
      for (final (index, (title, artist)) in const [('稻香', '周杰伦'), ('平凡之路', '朴树'), ('起风了', '买辣椒也用券')].indexed)
        socialTrack('$index', title, artist),
    ];

    // 有倒计时在走，不能等它静止
    Future<void> shot(WidgetTester tester, String name) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('preview-root')));
      await tester.runAsync(() async {
        final data = await (await boundary.toImage()).toByteData(format: ui.ImageByteFormat.png);
        await File('${_output!}/$name-$suffix.png').writeAsBytes(data!.buffer.asUint8List());
      });
    }

    testWidgets('festival days $suffix', (tester) async {
      final stage = stageOf(tester);
      await stage.open(beijing(2026, 12, 28, 19, 54, 54), playing: playing, size: size);
      await shot(tester, 'festival-days');
      await stage.close();
      debugDisableShadows = true;
    });

    testWidgets('festival eve $suffix', (tester) async {
      final midnight = DateTime.utc(2027);
      final stage = stageOf(tester);
      await stage.open(beijing(2026, 12, 31, 19, 54, 54), playing: playing, size: size);
      await shot(tester, 'festival-eve');
      await tester.tap(find.byType(Switch));
      await stage.settle();
      await shot(tester, 'festival-eve-on');
      await tester.tap(find.text('换成别的歌'));
      await stage.settle();
      await shot(tester, 'festival-pick-song');
      stage.social.player.lyrics = parseLrc([
        for (final (index, line) in const [
          '对这个世界如果你有太多的抱怨',
          '跌倒了就不敢继续往前走',
          '为什么人要这么的脆弱 堕落',
          '请你打开电视看看',
          '多少人为生命在努力勇敢的走下去',
          '我们是不是该知足',
          '珍惜一切 就算没有拥有',
          '还记得你说家是唯一的城堡',
          '随着稻香河流继续奔跑',
          '微微笑 小时候的梦我知道',
        ].indexed)
          '[00:${'${index * 5 + 10}'.padLeft(2, '0')}.00]$line',
      ].join('\n'));
      await tester.tap(find.textContaining('正在放的这首'));
      await stage.settle();
      await shot(tester, 'festival-pick-line');
      await tester.tap(find.text('就这样'));
      await stage.settle();
      await shot(tester, 'festival-eve-song');
      await tester.tap(find.byTooltip('取消'));
      await stage.until(midnight.subtract(const Duration(seconds: 42)));
      await shot(tester, 'festival-last-minute');
      await stage.until(midnight.subtract(const Duration(seconds: 7)));
      await shot(tester, 'festival-count');
      await stage.until(midnight);
      await tester.pump(const Duration(milliseconds: 2500));
      await shot(tester, 'festival-fireworks');
      await stage.close();
      debugDisableShadows = true;
    });

    testWidgets('festival video $suffix', (tester) async {
      final midnight = DateTime.utc(2027);
      final stage = stageOf(tester);
      await stage.open(beijing(2026, 12, 31, 23, 58), size: size);
      await tester.tap(find.byType(Switch));
      await stage.until(midnight.subtract(const Duration(seconds: 28)));
      await stage.settle();
      stage.core.emit(duration: const Duration(seconds: 215), position: const Duration(milliseconds: 100));
      await stage.until(midnight.subtract(const Duration(seconds: 5)));
      await shot(tester, 'festival-video-count');
      tester.widget<VideoStage>(find.byType(VideoStage)).onToggleFullscreen();
      await stage.until(midnight.subtract(const Duration(seconds: 3)));
      await shot(tester, 'festival-video-full');
      tester.widget<VideoStage>(find.byType(VideoStage)).onToggleFullscreen();
      await stage.until(midnight);
      await tester.pump(const Duration(milliseconds: 2500));
      await shot(tester, 'festival-video-midnight');
      await stage.close();
      debugDisableShadows = true;
    });

    testWidgets('festival gifts $suffix', (tester) async {
      final stage = stageOf(tester);
      await stage.open(beijing(2027, 1, 1, 9), playing: playing, frames: const ['newyear2027'], size: size);
      await stage.settle();
      await shot(tester, 'festival-envelope');
      await tester.tap(find.text('拆'));
      await stage.settle();
      await shot(tester, 'festival-gifts');
      await tester.tap(find.text('收下了'));
      await stage.settle();
      await shot(tester, 'festival-newyear');
      await tester.tap(find.text('抽一签'));
      await stage.settle();
      await shot(tester, 'festival-fortune');
      await tester.tap(find.text('关闭'));
      await stage.settle();
      stage.social.site.self = true;
      showSocialProfile(tester.element(find.byType(CountdownCard)), stage.social.social, 'me');
      await stage.settle();
      await shot(tester, 'festival-profile');
      await tester.tap(find.text('头像框'));
      await stage.settle();
      await shot(tester, 'festival-frames');
      await stage.close();
      debugDisableShadows = true;
    });

    testWidgets('festival cloud $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.reset);
      final client = FakeCloudClient()
        ..weekCards = 2
        ..gifts = const {'five', 'week'}
        ..sale = true;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness, festive: true),
            home: CloudFilesPage(accounts: SignedInAccounts(), transfers: fakeTransfers(client)),
          ),
        ),
      );
      await _settle(tester);
      for (final (index, name) in const [(3, 'quota'), (4, 'sponsor')]) {
        await tester.ensureVisible(find.byType(Tab).at(index));
        await tester.tap(find.byType(Tab).at(index));
        await _capture(tester, 'festival-$name-$suffix');
      }
      debugDisableShadows = true;
    });
  }
}
