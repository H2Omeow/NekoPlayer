// Renders key screens to PNG for visual review:
//   NEKO_UI_PREVIEW_DIR=/tmp/neko-preview flutter test test/ui_preview_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as pictures;
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/cloud/cit_source.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_public.dart';
import 'package:nekoplayer_desktop/cloud/cloud_thumb_cache.dart';
import 'package:nekoplayer_desktop/cloud/cloud_thumbs.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/data/plugin_subscriptions.dart';
import 'package:nekoplayer_desktop/data/plugins/plugin_runtime.dart';
import 'package:nekoplayer_desktop/domain/music_plugin.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/i18n/app_language.dart';
import 'package:nekoplayer_desktop/i18n/tr.dart';
import 'package:nekoplayer_desktop/local/local_library.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/search_controller.dart' as online;
import 'package:nekoplayer_desktop/ui/cloud_files_page.dart';
import 'package:nekoplayer_desktop/ui/festival/countdown_card.dart';
import 'package:nekoplayer_desktop/ui/local/local_media_dialogs.dart';
import 'package:nekoplayer_desktop/ui/local/local_media_page.dart';
import 'package:nekoplayer_desktop/ui/neko_app.dart';
import 'package:nekoplayer_desktop/data/audio_cache.dart';
import 'package:nekoplayer_desktop/storage/storage_book.dart';
import 'package:nekoplayer_desktop/storage/storage_controller.dart';
import 'package:nekoplayer_desktop/storage/storage_rules.dart';
import 'package:nekoplayer_desktop/storage/storage_shelves.dart';
import 'package:nekoplayer_desktop/ui/storage/storage_labels.dart';
import 'package:nekoplayer_desktop/ui/storage/storage_page.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/settings/hotfix_prompts.dart';
import 'package:nekoplayer_desktop/ui/settings/settings_browser.dart';
import 'package:nekoplayer_desktop/ui/widgets/settings_list.dart';
import 'package:nekoplayer_desktop/update/hotfix_state.dart';
import 'package:nekoplayer_desktop/update/update_checker.dart' show ReleaseInfo;
import 'package:nekoplayer_desktop/update/update_controller.dart';
import 'package:nekoplayer_desktop/ui/online_search_page.dart';
import 'package:nekoplayer_desktop/ui/social/social_profile.dart';
import 'package:nekoplayer_desktop/ui/video/advanced_danmaku_editor.dart';
import 'package:nekoplayer_desktop/ui/video/comment_pictures.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_article_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_login_dialog.dart';
import 'package:nekoplayer_desktop/domain/lyric_source.dart';
import 'package:nekoplayer_desktop/ui/video/video_messages_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_mine_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_search_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_stage.dart';
import 'package:nekoplayer_desktop/ui/video/video_watch_layout.dart';
import 'package:nekoplayer_desktop/ui/wallpaper/wallpaper_page.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:nekoplayer_desktop/video/bili_live_chat.dart';
import 'package:nekoplayer_desktop/video/bili_music.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'cit_fakes.dart';
import 'cloud_fakes.dart';
import 'fakes.dart';
import 'festival_fakes.dart';
import 'festival_stage.dart';
import 'live_fakes.dart';
import 'local_fakes.dart';
import 'social_fakes.dart';
import 'video_fakes.dart';
import 'wallpaper_fakes.dart';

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
    '../shared_assets/assets/music_plugins/animemusic.json',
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

/// 存储管理用的假数据：什么都有一点，有一首名字很长。
List<StorageShelf> sampleShelves(Directory folder, List<Uint8List> pictures) {
  final now = DateTime.now();
  int ago(int days) => now.subtract(Duration(days: days, hours: 1)).millisecondsSinceEpoch;
  StorageItem song(String id, String title, String artist, double size, int days, {bool inUse = false}) => StorageItem(
    kind: StorageKind.music,
    id: id,
    title: title,
    detail: '$artist · ${tr('无损 SQ')}',
    size: (size * storageMegabyte).round(),
    used: ago(days),
    inUse: inUse,
    song: OnlineSong(provider: MusicProvider.netease, id: id, title: title, artist: artist),
  );
  return [
    MemoryShelf(StorageKind.music, [
      song('m1', '稻香', '周杰伦', 34.2, 0, inUse: true),
      song('m2', '平凡之路', '朴树', 51.7, 3),
      song('m3', '一首名字特别特别长、长到一行放不下、只好用省略号收尾的歌（Live 版）', '好几位歌手 / 还有乐队 / 还有合唱团', 88.4, 45),
      for (var index = 4; index < 12; index++) song('m$index', '起风了 $index', '买辣椒也用券', 60.0 - index * 4, index * 20),
    ]),
    MemoryShelf(StorageKind.wallpaper, [
      for (final (index, bytes) in pictures.indexed)
        StorageItem(
          kind: StorageKind.wallpaper,
          id: 'w$index',
          title: index.isEven ? '海边的列车 $index' : '12 月 $index 日的壁纸',
          size: ((9.5 - index) * storageMegabyte).round(),
          used: ago(index * 9),
          inUse: index == 1,
          path: (File('${folder.path}/w$index.png')..writeAsBytesSync(bytes)).path,
        ),
    ]),
    MemoryShelf(StorageKind.download, [
      StorageItem(
        kind: StorageKind.download,
        id: 'file:1',
        title: '【4K】跨年晚会全程回放 [BV1xx411c7mD].mp4',
        detail: '/home/neko/视频/下载',
        size: 1890 * storageMegabyte,
        used: ago(2),
        path: '/home/neko/视频/下载/a.mp4',
      ),
      StorageItem(
        kind: StorageKind.download,
        id: 'song:1',
        title: '晴天',
        detail: '周杰伦 · ${tr('无损 SQ')}',
        size: 41 * storageMegabyte,
        used: ago(80),
        path: '/home/neko/音乐/a.flac',
        song: const OnlineSong(provider: MusicProvider.netease, id: '9', title: '晴天', artist: '周杰伦'),
      ),
      StorageItem(
        kind: StorageKind.download,
        id: 'video:2',
        title: '没下完的演唱会.mp4',
        size: 230 * storageMegabyte,
        used: ago(0),
        inUse: true,
      ),
    ]),
    MemoryShelf(StorageKind.other, [
      StorageItem(kind: StorageKind.other, id: 'updates', title: tr('更新安装包'), detail: tr('装好以后就没用了'), size: 96 * storageMegabyte, used: ago(12)),
      StorageItem(kind: StorageKind.other, id: 'web', title: tr('动态歌词的网页缓存'), detail: tr('删了会自动重新生成'), size: 21 * storageMegabyte, used: ago(1)),
      StorageItem(kind: StorageKind.other, id: 'logs', title: tr('运行日志'), detail: tr('反馈问题时用得到'), size: 820000, used: ago(0)),
    ]),
    MemoryShelf(StorageKind.account, [
      StorageItem(kind: StorageKind.account, id: 'site', title: tr('NekoPlayer 账号'), detail: '小猫', size: 640),
      StorageItem(kind: StorageKind.account, id: 'netease', title: tr('网易云音乐'), detail: '听歌的猫', size: 1830),
      StorageItem(kind: StorageKind.account, id: 'bili', title: tr('哔哩哔哩'), size: 900),
    ]),
    MemoryShelf(StorageKind.app, [
      StorageItem(kind: StorageKind.app, id: 'program', title: tr('软件本体'), detail: tr('卸载软件才会删掉'), size: 212 * storageMegabyte),
      StorageItem(kind: StorageKind.app, id: 'data', title: tr('收藏、歌单和设置'), detail: tr('都是你存的内容，这里不删'), size: 353000),
    ]),
  ];
}

void main() {
  if (_output == null) return;
  late List<Uint8List> gradients;
  // NEKO_UI_PREVIEW_LANG=en（或 ja、zh-TW）看别的语言有没有被挤、被截断
  if (Platform.environment['NEKO_UI_PREVIEW_LANG'] case final language?) {
    setUp(() => AppLanguage.debugOverride = language);
  }
  setUpAll(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    // 部分页面还在用旧版接口
    SharedPreferences.setMockInitialValues({});
    Directory(_output!).createSync(recursive: true);
    gradients = await _gradients();
    await _loadFont('packages/shared_assets/Neko CJK', '../shared_assets/assets/fonts/NotoSansCJKsc-Regular.otf');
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
        final settingsSearch = find.descendant(of: find.byType(SettingsBrowser), matching: find.byType(TextField));
        if (settingsSearch.evaluate().isNotEmpty) {
          await tester.enterText(settingsSearch, '歌词');
          await _capture(tester, 'settings-search-$suffix');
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
        ]) {
          // 窄侧栏只有图标，上面没点进设置
          if (settingsSearch.evaluate().isEmpty) break;
          // 设置分了类，用搜索找最快
          await tester.enterText(settingsSearch, label);
          await _settle(tester);
          final target = find.widgetWithText(SettingsTile, label);
          if (target.evaluate().isEmpty) continue;
          await tester.ensureVisible(target.first);
          await _settle(tester);
          await tester.tap(target.first);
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
        if (find.text(tr('歌词')).evaluate().isNotEmpty) await tester.tap(find.text(tr('歌词')).first);
        await _settle(tester);
        if (find.text(tr('调歌词')).evaluate().isNotEmpty) {
          (controller.engine as FakeEngine)
            ..playing = true
            ..buffered = controller.position + const Duration(seconds: 70)
            ..buffering = true
            ..bufferSpeed = 86 * 1024
            ..emit();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(seconds: 2));
          await tester.tap(find.text(tr('调歌词')).last);
          await _settle(tester);
          await _capture(tester, 'player-tuning-$suffix');
          final save = find.text(tr('保存…'));
          if (save.evaluate().isNotEmpty) {
            await tester.tap(save);
            await _capture(tester, 'player-lyric-save-$suffix');
            await tester.tap(find.text(tr('只存本机')));
            await tester.pump(const Duration(seconds: 5));
          }
          await tester.tap(find.text(tr('修改歌词')).last);
          await _capture(tester, 'player-lyric-editor-$suffix');
        }
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        debugDisableShadows = true;
      });
    }
  }

  // 视频播放页：放在真实外壳里（侧栏和底部播放条都占地方），数据和画面是假的。
  for (final (brightness, size) in const [
    (Brightness.dark, Size(1440, 900)),
    (Brightness.light, Size(1000, 760)),
    (Brightness.dark, Size(420, 860)),
    (Brightness.light, Size(420, 860)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('wallpaper $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      AppLanguage.debugOverride = Platform.environment['NEKO_UI_PREVIEW_LANG'];
      addTearDown(() => AppLanguage.debugOverride = null);
      addTearDown(tester.view.reset);
      final rig = WallpaperRig(
        site: [
          for (var i = 0; i < 14; i++) siteRow('w$i', category: i % 3),
          for (var i = 0; i < 6; i++) siteRow('tall$i', tall: true),
        ],
      )..categories = [
        {'id': 1, 'name': '甘城猫猫'},
        {'id': 2, 'name': '明日方舟'},
      ];
      addTearDown(rig.clean);
      final appearance = AppearanceController(
        wallpapers: (controller) => rig.library(
          onShow: controller.displayWallpaper,
          isEnabled: () => controller.wallpaperEnabled,
          signedIn: true,
        ),
      )..readable = false;
      final library = appearance.wallpapers..reshape(size.width, size.height);
      Future<void> io() async {
        for (var i = 0; i < 80; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        }
      }

      // 文件读写要靠外面推进，不能在 runAsync 里等
      Future<void> finish(Future<void> Function() work) async {
        var done = false;
        unawaited(work().whenComplete(() => done = true));
        for (var i = 0; i < 20 && !done; i++) {
          await io();
        }
      }

      Future<void> page() => tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            builder: (context, child) => AppearanceScope(controller: appearance, child: child!),
            home: WallpaperPage(
              appearance: appearance,
              pick: () async => ['/home/me/图片/海边的傍晚.png'],
              onPublicLibrary: () {},
            ),
          ),
        ),
      );

      await page();
      await io();
      await _capture(tester, 'wallpaper-first-$suffix');
      await finish(() async {
        await library.use(library.catalog.items.firstWhere((item) => item.side == library.side));
        await library.importFile(rig.local('海边的傍晚.mp4').path);
        await library.upload(await library.importFile(rig.local('自己画的.png', fill: 5).path));
        await library.save('Token1234567');
      });
      await io();
      await _capture(tester, 'wallpaper-used-$suffix');
      await tester.ensureVisible(find.text(tr('我的壁纸库')).last);
      await tester.tap(find.text(tr('我的壁纸库')).last);
      await io();
      // 两张样品都是横的，竖窗口要先切过去才看得到
      await tester.tap(find.text(tr('横屏')).last);
      await io();
      await tester.ensureVisible(find.byKey(ValueKey(library.mine.last.id)));
      await io();
      await _capture(tester, 'wallpaper-mine-$suffix');
      await tester.tap(find.byKey(ValueKey(library.mine.last.id)));
      await io();
      await _capture(tester, 'wallpaper-detail-$suffix');
      await tester.tap(find.text(tr('分享')));
      await io();
      await _capture(tester, 'wallpaper-share-$suffix');
      await tester.tap(find.text(tr('存到云端并复制链接')));
      for (var i = 0; i < 20 && find.text(tr('取消分享')).evaluate().isEmpty; i++) {
        await io();
      }
      await _capture(tester, 'wallpaper-sharing-$suffix');
      await tester.tap(find.text(tr('关闭')));
      await io();
      await tester.tap(find.widgetWithText(FilledButton, tr('从本机添加')));
      await io();
      await _capture(tester, 'wallpaper-add-$suffix');
      await tester.tap(find.text(tr('取消')));
      await io();
      await finish(() async {
        for (final item in library.mine.toList()) {
          await library.removeFromMine(item);
        }
      });
      await io();
      await _capture(tester, 'wallpaper-empty-$suffix');
      await tester.pumpWidget(const SizedBox());
      await io();
      appearance.dispose();
      await io();
      debugDisableShadows = true;
    });
  }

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
      final entry = find.text(tr('视频'));
      await tester.tap(
        entry.evaluate().isEmpty ? find.byTooltip(tr('视频')) : entry.last,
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
        await tester.tap(find.byTooltip(tr('全屏')));
        await _capture(tester, 'video-player-fullscreen-$suffix');
        await tester.tap(find.byTooltip(tr('退出全屏')).last);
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

  // 本地媒体：列表、菜单、文件信息、播放器、新设备上的提醒。
  for (final (brightness, size) in [
    (Brightness.dark, const Size(1440, 900)),
    (Brightness.light, const Size(1000, 760)),
    (Brightness.dark, const Size(420, 860)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('local media $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final appearance = AppearanceController()..readable = false;
      Future<PlayerController> open(LocalLibrary library, List<Track> synced) async {
        final controller = await _sampleController();
        controller.setFadePlayback(enabled: false);
        controller.tracks = [...controller.tracks, ...synced];
        controller.playlists = [
          LocalPlaylist(id: 'mine', name: '家里的歌', paths: [for (final track in synced) track.path]),
        ];
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: MaterialApp(
              key: UniqueKey(),
              debugShowCheckedModeBanner: false,
              theme: nekoTheme(brightness: brightness),
              builder: (context, child) => AppearanceScope(controller: appearance, child: child!),
              home: PlayerShell(controller: controller, localLibrary: library),
            ),
          ),
        );
        await _settle(tester);
        return controller;
      }

      Future<void> go(String name) async {
        final label = tr(name);
        var target = find.text(label);
        if (target.evaluate().isEmpty) target = find.byTooltip(label);
        if (target.evaluate().isEmpty) {
          await tester.tap(find.text(tr('音乐库')).last);
          await _settle(tester);
          target = find.text(label);
        }
        await tester.tap(target.last);
        await _settle(tester);
      }

      final fresh = await open(fakeLocal(const [], folders: const []), [
        missingSong(21, title: '家里的歌'),
        missingSong(22, title: '云存储里也有', cloudId: 'c22'),
      ]);
      await _capture(tester, 'local-reminder-$suffix');
      await tester.tap(find.text(tr('以后再说')));
      await _settle(tester);
      await go('本地媒体');
      await _capture(tester, 'local-empty-$suffix');
      await tester.pumpWidget(const SizedBox());
      fresh.dispose();

      final library = fakeLocal(sampleLocal);
      final controller = await open(library, [
        Track.fromLocal(sampleLocal.first),
        missingSong(22, title: '云存储里也有', cloudId: 'c22'),
      ]);
      if (find.text(tr('以后再说')).evaluate().isNotEmpty) {
        await tester.tap(find.text(tr('以后再说')));
        await _settle(tester);
      }
      await go('本地媒体');
      await _capture(tester, 'local-music-$suffix');
      library.progress = const ScanProgress(found: 320, done: 120, total: 300);
      library.notifyListeners();
      await _capture(tester, 'local-scanning-$suffix');
      library.progress = null;
      await tester.tap(find.byTooltip(tr('歌曲操作')).first);
      await _capture(tester, 'local-menu-$suffix');
      await tester.tap(find.text(tr('文件信息')));
      await _capture(tester, 'local-info-$suffix');
      await tester.tap(find.text(tr('关闭')));
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.movie_outlined).first);
      await _capture(tester, 'local-video-$suffix');
      unawaited(showScanSources(tester.element(find.byType(LocalMediaPage)), library));
      await _capture(tester, 'local-sources-$suffix');
      await tester.tap(find.text(tr('关闭')));
      await _settle(tester);
      await go('家里的歌');
      await _capture(tester, 'local-playlist-$suffix');
      for (final (file, name) in [(library.music.first, 'song'), (library.videos.first, 'video')]) {
        await controller.play([library.trackOf(file)], 0, skip: true);
        await _settle(tester);
        await tester.tap(find.text(file.media.title).last);
        await _capture(tester, 'local-player-$name-$suffix');
        await tester.tap(find.byTooltip(tr('返回')));
        await _settle(tester);
      }
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      debugDisableShadows = true;
    });
  }

  // 直播、专栏和各类搜索结果。
  for (final (brightness, size) in [
    (Brightness.dark, const Size(1280, 800)),
    (Brightness.light, const Size(1600, 900)),
    (Brightness.light, const Size(420, 860)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('live pages $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      debugNetworkImageHttpClientProvider = () => _GradientImages(gradients);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      useAccount(member);
      final controller = await _sampleController();
      var status = 1;
      final client = _previewClient();
      serveLive(client, status: () => status);
      late VideoHub hub;
      late FakeVideoPlayer player;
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
                createSurface: ({required onOutputError}) =>
                    fakeSurface(player = FakeVideoPlayer())(onOutputError: onOutputError),
                probe: (_) async => true,
              ),
            ),
          ),
        ),
      );
      final entry = find.text(tr('视频'));
      await tester.tap(entry.evaluate().isEmpty ? find.byTooltip(tr('视频')) : entry.last);
      await _settle(tester);
      useAccount(member);
      Future<void> shot(String name) async {
        await _settle(tester);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _capture(tester, 'live-$name-$suffix');
      }

      await tester.tap(find.widgetWithText(ChoiceChip, tr('直播')));
      await shot('home');
      final home = tester.element(find.byType(VideoPage));
      final navigator = Navigator.of(home);

      hub.store!.updateSettings(hub.store!.settings.copyWith(keepPlaying: true));
      hub.openRoom(home, 5001);
      await _settle(tester);
      player.emit(position: const Duration(seconds: 3));
      hub.live!.chatConnected = true;
      for (var round = 0; round < 6; round++) {
        hub.live!.receive([
          LiveDanmaku(name: '夜***', text: const ['前方高能', '这歌好听', '主播晚上好', '哈哈哈哈'][round % 4], color: 0xFFFFFF),
          LiveDanmaku(name: '橘***', text: '第一次来，请问这个播放器在哪里能下载到呀，想装在旧电脑上试试看', guardLevel: round == 2 ? 3 : 0),
          if (round == 3) const LiveGift('阿黄', '小花花', 5),
          if (round == 4)
            const LiveSuperChat(id: 8, name: '夜猫子', text: '祝直播间越办越好', price: 50, endsAt: 4000000000),
          const LiveEnter('新来的朋友'),
        ]);
        await tester.pump(const Duration(milliseconds: 700));
      }
      await shot('room');
      if (find.text(tr('主播')).evaluate().isNotEmpty) {
        await tester.tap(find.text(tr('主播')));
        await shot('host');
      }
      await tester.tap(find.text(tr('高能榜')));
      await shot('rank');
      await tester.tap(find.byTooltip(tr('更多')));
      await _settle(tester);
      await tester.tap(find.text(tr('举报直播间')).last);
      await shot('report');
      await tester.tap(find.text(tr('取消')).last);
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await shot('fullscreen');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      navigator.pop();
      await shot('bar');
      hub.closeVideo();
      await _settle(tester);
      status = 0;
      hub.openRoom(home, 5001);
      await shot('offline');
      navigator.pop();
      await _settle(tester);

      hub.openSpace(home, 42, name: '猫耳机研究所');
      await shot('space');
      navigator.pop();
      await _settle(tester);

      navigator.push(MaterialPageRoute<void>(builder: (_) => VideoSearchPage(hub: hub, initialQuery: '猫')));
      await shot('search-video');
      for (final (label, name) in const [
        ('直播', 'rooms'),
        ('用户', 'users'),
        ('专栏', 'articles'),
        ('番剧', 'bangumi'),
      ]) {
        await tester.tap(find.widgetWithText(ChoiceChip, tr(label)).last);
        await shot('search-$name');
      }
      navigator.pop();
      await _settle(tester);
      openArticle(home, hub, 100);
      await shot('article');
      navigator.pop();
      await _settle(tester);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      debugNetworkImageHttpClientProvider = null;
      debugDisableShadows = true;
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
      final entry = find.text(tr('视频'));
      await tester.tap(
        entry.evaluate().isEmpty ? find.byTooltip(tr('视频')) : entry.last,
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
      await tester.tap(find.widgetWithText(ChoiceChip, tr('动态')));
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
      if (find.byTooltip(tr('下载视频、音频或弹幕')).evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip(tr('下载视频、音频或弹幕')).last);
        await shot('download');
        await tester.tap(find.text(tr('取消')).last);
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

  for (final (brightness, size, festive, scale) in const [
    (Brightness.dark, Size(1440, 900), false, 1.0),
    (Brightness.light, Size(1000, 760), false, 1.0),
    (Brightness.dark, Size(420, 860), false, 1.0),
    (Brightness.light, Size(420, 860), false, 1.4),
    (Brightness.light, Size(1000, 760), true, 1.0),
  ]) {
    final suffix = '${festive ? 'festive-' : ''}${brightness.name}-${size.width.toInt()}';
    testWidgets('storage $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final folder = Directory.systemTemp.createTempSync('neko-storage-shots-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final player = PlayerController(engine: FakeEngine(), store: MemoryStore());
      final book = StorageBook(MemoryStore())
        ..setRule(StorageKind.download, const StorageRule(limit: 5120 * storageMegabyte, order: StorageOrder.largest, idleDays: 90))
        ..recordTidy(StorageKind.music, 3, 45 * storageMegabyte);
      final storage = StorageController(book: book, shelves: sampleShelves(folder, gradients));
      storage.touch(StorageKind.music, 'm1');
      book.keep(StorageKind.music, 'm2', true);
      final cache = AudioCache(directory: folder, store: MemoryStore())..enabled = true;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness, festive: festive),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: StoragePage(storage: storage, player: player, cache: cache),
          ),
        ),
      );
      await _capture(tester, 'storage-$suffix');
      for (final kind in StorageKind.values) {
        await tester.tap(find.text(storageKindLabel(kind)));
        if (kind == StorageKind.wallpaper) {
          // 缩略图真的要从硬盘上读
          await _settle(tester);
          bool loading() => tester.widgetList<RawImage>(find.byType(RawImage)).any((image) => image.image == null);
          for (var round = 0; round < 40 && loading(); round++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
            await tester.pump();
          }
          expect(find.byType(RawImage), findsWidgets);
          expect(loading(), isFalse);
        }
        await _capture(tester, 'storage-${kind.name}-$suffix');
        if (kind == StorageKind.music) {
          await tester.tap(find.text(tr('最多占用')));
          await _capture(tester, 'storage-limit-$suffix');
          await tester.tap(find.text(tr('自定义')));
          await _capture(tester, 'storage-custom-$suffix');
          await tester.tap(find.text(tr('取消')));
          await _settle(tester);
          await tester.ensureVisible(find.text(tr('清空')));
          await tester.tap(find.text(tr('清空')));
          await _capture(tester, 'storage-clear-$suffix');
          await tester.tap(find.text(tr('取消')));
          await _settle(tester);
          await tester.tap(find.text(tr('多选')));
          await _settle(tester);
          await tester.tap(find.text(tr('全选')));
          await _capture(tester, 'storage-select-$suffix');
        }
        await _back(tester);
      }
      await tester.pumpWidget(const SizedBox());
      debugDisableShadows = true;
      storage.dispose();
      cache.dispose();
      player.dispose();
    });
  }

  for (final (brightness, size) in const [
    (Brightness.dark, Size(1440, 900)),
    (Brightness.light, Size(1280, 800)),
    (Brightness.dark, Size(720, 900)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('bili interact $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      debugNetworkImageHttpClientProvider = () => _GradientImages(gradients);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      useAccount(const BiliAccount(mid: 7, name: '示例账号', face: '', isLogin: true, vip: true));
      final player = FakeVideoPlayer();
      final client = _previewClient();
      final hub = await fakeHub(player: player, client: client);
      final pictures = [gradients.first, gifBytes()];
      final realPicker = pickPictures;
      pickPictures = ({required many}) async => [
        for (final bytes in pictures) XFile.fromData(bytes, name: 'a'),
      ];
      addTearDown(() => pickPictures = realPicker);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            builder: (_, child) => HubHost(hub: hub, child: child!),
            home: VideoMinePage(hub: hub),
          ),
        ),
      );
      Future<void> shot(String name) async {
        await _settle(tester);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _capture(tester, 'interact-$name-$suffix');
      }

      final home = tester.element(find.byType(VideoMinePage));
      final navigator = Navigator.of(home);
      await shot('mine');
      openVideoMessages(home, hub);
      await shot('sessions');
      await tester.tap(find.byKey(const ValueKey('session-1-42')));
      await shot('chat');
      navigator.popUntil((route) => route.isFirst);
      await _settle(tester);

      hub.openVideo(home, sampleVideo);
      await _settle(tester);
      player.emit(duration: const Duration(seconds: 754), position: const Duration(seconds: 88));
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.format_color_text));
      await shot('danmaku-style');
      await tester.tap(find.text(tr('高级弹幕…')));
      await shot('advanced');
      await tester.tap(find.text(tr('改原文')));
      await shot('advanced-raw');
      await tester.tap(
        find.descendant(of: find.byType(AdvancedDanmakuEditor), matching: find.byTooltip(tr('关闭'))),
      );
      await _settle(tester);

      final list = find.descendant(of: find.byType(VideoWatchLayout), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.byTooltip(tr('加图片')), 200, scrollable: list);
      await tester.tap(find.byTooltip(tr('加图片')));
      await _settle(tester);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('sub-202')), 200, scrollable: list);
      await shot('comments');
      await tester.ensureVisible(find.byKey(const ValueKey('more-101')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('more-101')));
      await _settle(tester);
      await tester.tap(find.text(tr('举报')));
      await shot('report');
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
      final dir = Directory.systemTemp.createTempSync('neko-cloud-shot');
      addTearDown(() => dir.deleteSync(recursive: true));
      final oldThumbs = CloudThumbCache.shared;
      addTearDown(() => CloudThumbCache.shared = oldThumbs);
      CloudThumbCache.shared = CloudThumbCache(root: () async => dir, load: (_) async => throw StateError('offline'));
      await tester.runAsync(() async {
        File('${dir.path}/说明.md').writeAsStringSync('# 使用说明\n\n1. 解压后双击运行\n2. 第一次打开要选文件夹\n3. 设置在右上角\n\n更新记录\n- 修了几个小问题');
        final page = (await makeCloudThumb('${dir.path}/说明.md', '说明.md'))!;
        final cover = pictures.Image(width: 256, height: 256);
        for (final pixel in cover) {
          pixel.setRgb(60 + pixel.x ~/ 2, 90, 200 - pixel.y ~/ 2);
        }
        Directory('${dir.path}/${CloudThumbCache.folder}').createSync();
        for (final (key, bytes) in [('page', page), ('cover', pictures.encodeJpg(cover))]) {
          File('${dir.path}/${CloudThumbCache.folder}/shotthumb-$key-0000000').writeAsBytesSync(bytes);
        }
      });
      CloudFile file(String id, String name, String category, [String thumb = '']) => CloudFile(
        id: id,
        name: name,
        size: 3 * 1024 * 1024,
        category: category,
        // 有缩略图的排在最前面
        createdAt: (thumb.isEmpty ? DateTime(2026, 12, 20) : DateTime(2027, 6, 1)).millisecondsSinceEpoch,
        thumb: thumb.isEmpty ? '' : '/cloud/thumb/shotthumb-$thumb-0000000',
      );
      client.items = [
        file('g1', '晚风.flac', 'audio', 'cover'),
        file('g2', '使用说明.md', 'custom', 'page'),
        ...client.items,
        for (final (i, name) in const [
          '测试版.apk', '安装程序.exe', '排班表.xlsx', '年终总结.pptx', '论文.docx', '合同.pdf', '系统镜像.iso', '小说.epub', //
          '字幕.ass', '配置.json', '手写体.ttf', '合集.torrent', '没有扩展名',
        ].indexed)
          file('k$i', name, 'custom'),
      ];
      client.mineOverride = MyPublic(
        tags: FakeCloudClient.tags,
        left: 18,
        newTag: const NewCategoryQuota(4),
        items: [
          MyPublicFile(client.library[2], fileId: 'f3', saves: 2, newTag: const NewCategory('歌单')),
          MyPublicFile(client.library[3], fileId: 'f4', newTag: const NewCategory('音乐盒', refused: true, reason: '和「音乐」重复')),
        ],
      );
      final transfers = fakeTransfers(client);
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
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await _capture(tester, 'cloud-files-$suffix');
      await tester.tap(find.byTooltip(tr('更多')).first);
      await _settle(tester);
      await tester.tap(find.text(tr('公开到文件库')));
      await _capture(tester, 'cloud-publish-$suffix');
      await tester.ensureVisible(find.text(tr('新建分类')));
      await tester.tap(find.text(tr('新建分类')));
      await _settle(tester);
      await tester.ensureVisible(find.textContaining(tr('审核前先放在「其他」，通过后自动归过去。')));
      await _capture(tester, 'cloud-newtag-$suffix');
      await tester.tap(find.text(tr('取消')));
      await _settle(tester);
      await tester.runAsync(() async {
        transfers.download(name: '夜航星 (Live).flac', size: 25165824, directory: dir.path, fileId: 'f0');
        final task = await transfers.upload(source.path, '毕业旅行混剪.mp4');
        transfers.pause(task);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      for (final (index, name) in const ['transfers', 'shares', 'quota', 'sponsor'].indexed) {
        final tab = find.byType(Tab).at(index + 2);
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await _capture(tester, 'cloud-$name-$suffix');
        if (name == 'quota') {
          await tester.tap(find.text(tr('预支')));
          await _capture(tester, 'cloud-borrow-$suffix');
          await tester.tap(find.text(tr('取消')));
          await _settle(tester);
        }
      }
      await tester.ensureVisible(find.byType(Tab).first);
      await tester.tap(find.byType(Tab).first);
      await _capture(tester, 'cloud-public-$suffix');
      await tester.tap(find.widgetWithText(ChoiceChip, tr('游戏')));
      await _capture(tester, 'cloud-public-tag-$suffix');
      await tester.tap(find.byTooltip(tr('更多')).first);
      await _settle(tester);
      await tester.tap(find.text(tr('举报')));
      await _capture(tester, 'cloud-public-report-$suffix');
      await tester.tap(find.text(tr('取消')));
      await _settle(tester);
      await tester.tap(find.text(tr('公开我的文件')));
      await _capture(tester, 'cloud-public-pick-$suffix');
      await tester.tap(find.text(tr('取消')));
      await _settle(tester);
      await tester.ensureVisible(find.byType(Tab).at(1));
      await tester.tap(find.byType(Tab).at(1));
      await _settle(tester);
      if (size.width > 500) {
        await tester.tap(find.byTooltip(tr('分享')).first);
        await _capture(tester, 'cloud-share-$suffix');
      }
      debugDisableShadows = true;
    });
  }

  for (final (brightness, size) in const [
    (Brightness.light, Size(1100, 900)),
    (Brightness.dark, Size(420, 900)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('公开文件库未登录 $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            home: CloudFilesPage(
              accounts: SignedOutAccounts(),
              transfers: fakeTransfers(FakeCloudClient()),
              onLogin: () {},
            ),
          ),
        ),
      );
      await _capture(tester, 'cloud-public-guest-$suffix');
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
      await tester.tap(find.text(tr('完成')));
      await _settle(tester);
      await tester.tap(find.text(tr('设置')).last);
      await _settle(tester);
      await tester.ensureVisible(find.text(tr('主题与背景')).last);
      await _settle(tester);
      await tester.tap(find.text(tr('主题与背景')).last);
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
      await tester.tap(find.text(tr('换成别的歌')));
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
      await tester.tap(find.text(tr('就这样')));
      await stage.settle();
      await shot(tester, 'festival-eve-song');
      await tester.tap(find.byTooltip(tr('取消')));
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
      await tester.tap(find.text(tr('拆')));
      await stage.settle();
      await shot(tester, 'festival-gifts');
      await tester.tap(find.text(tr('收下了')));
      await stage.settle();
      await shot(tester, 'festival-newyear');
      await tester.tap(find.text(tr('抽一签')));
      await stage.settle();
      await shot(tester, 'festival-fortune');
      await tester.tap(find.text(tr('关闭')));
      await stage.settle();
      stage.social.site.self = true;
      showSocialProfile(tester.element(find.byType(CountdownCard)), stage.social.social, 'me');
      await stage.settle();
      await shot(tester, 'festival-profile');
      await tester.tap(find.text(tr('头像框')));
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

  // Cit 音源：来源面板，和能用、次数用完、没登录、没赞赏几种样子。
  for (final (brightness, size) in [
    (Brightness.dark, const Size(1280, 800)),
    (Brightness.light, const Size(1280, 800)),
    (Brightness.dark, const Size(420, 800)),
    (Brightness.light, const Size(420, 800)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('preview cit $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.reset);
      for (final (name, state) in [
        ('ok', citState('ok', used: 18)),
        ('busy', citState('ok', used: 50, wait: 23000)),
        ('login', citState('login')),
        ('sponsor', citState('sponsor')),
        ('closed', citState('closed')),
      ]) {
        final cit = CitSource(token: () => 't', send: FakeCit([state]).send);
        final controller = online.SearchController(CitPageCatalog());
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: nekoTheme(brightness: brightness),
              home: Scaffold(
                body: OnlineSearchPage(
                  key: ValueKey(name),
                  controller: controller..selectProvider(MusicProvider.kugou, cit: name != 'closed'),
                  cit: cit,
                  onPlay: (_, _) {},
                  onLogin: () {},
                  onSponsor: () {},
                  onSubscriptions: () {},
                ),
              ),
            ),
          ),
        );
        await _settle(tester);
        if (name == 'ok') {
          cit.fellBack('Cit 没有找到这首歌，换个来源试试');
          await tester.enterText(find.byType(TextField), '夜曲');
          await tester.testTextInput.receiveAction(TextInputAction.search);
        }
        await _capture(tester, 'cit-$name-$suffix');
        if (name == 'ok' || name == 'closed') {
          await tester.tap(find.text(tr('选择源')));
          await _capture(tester, 'cit-sources-$name-$suffix');
        }
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      }
      debugDisableShadows = true;
    });
  }

  // 热更新：首次询问、关于页的开关、下好后和退回后的提示。
  for (final (brightness, size) in [
    (Brightness.dark, const Size(1440, 900)),
    (Brightness.light, const Size(1440, 900)),
    (Brightness.dark, const Size(420, 860)),
    (Brightness.light, const Size(420, 860)),
  ]) {
    final suffix = '${brightness.name}-${size.width.toInt()}';
    testWidgets('hotfix $suffix', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDisableShadows = false;
      addTearDown(tester.view.reset);
      addTearDown(() => HotfixRuntime.current = null);
      HotfixRuntime.current = HotfixRuntime(
        installed: '3.0.0',
        target: 'linux-x64',
        folder: HotfixFolder(Directory('/nonexistent/hotfix')),
      );
      final controller = await _sampleController();
      final appearance = AppearanceController()..readable = false;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: nekoTheme(brightness: brightness),
            builder: (context, child) => AppearanceScope(controller: appearance, child: child!),
            home: PlayerShell(controller: controller),
          ),
        ),
      );
      await _settle(tester);
      final shell = tester.element(find.byType(Scaffold).first);
      unawaited(askAboutHotfix(shell));
      await _capture(tester, 'hotfix-ask-$suffix');
      await tester.tap(find.text(tr('开启（推荐）')));
      await _settle(tester);
      await tester.tap(find.text(tr('设置')).last);
      await _settle(tester);
      await tester.ensureVisible(find.text(tr('热更新')));
      final updates = UpdateController(store: MemoryStore());
      addTearDown(updates.dispose);
      showHotfixReady(shell, updates, ReleaseInfo.fromTag('v3.0.0-fix'));
      await _capture(tester, 'hotfix-ready-$suffix');
      ScaffoldMessenger.of(shell)
        ..clearSnackBars()
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              tr('修复版 {version} 没能正常启动，已换回 {installed}', {'version': '3.0.0-fix', 'installed': '3.0.0'}),
            ),
          ),
        );
      await _capture(tester, 'hotfix-failed-$suffix');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      debugDisableShadows = true;
    });
  }
}
