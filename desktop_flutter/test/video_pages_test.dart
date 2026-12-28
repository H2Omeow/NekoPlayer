import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/video_dynamic_card.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_mine_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_search_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_space_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_widgets.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';
import 'video_fakes.dart';

late FakeVideoPlayer player;
late FakeBiliClient client;
late VideoHub hub;

Future<void> open(
  WidgetTester tester,
  Widget Function(VideoHub hub) page, {
  Size size = const Size(1280, 900),
  BiliAccount account = guest,
  FakeBiliClient? using,
  bool withMusic = false,
  double textScale = 1,
}) async {
  useAccount(account);
  client = using ?? FakeBiliClient();
  player = FakeVideoPlayer();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  PlayerController? music;
  if (withMusic) {
    music = PlayerController(engine: FakeEngine(), store: MemoryStore());
    await music.initialize();
  }
  hub = await fakeHub(player: player, client: client, music: music);
  await tester.pumpWidget(
    MaterialApp(
      theme: nekoTheme(),
      builder: (context, child) => HubHost(
        hub: hub,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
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

Map<String, dynamic> suggestJson(List<String> words, String hit) => {
  'code': 0,
  'result': {
    'tag': [
      for (final word in words)
        {'value': word, 'name': word.replaceFirst(hit, '<em class="suggest_high_light">$hit</em>')},
    ],
  },
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => useAccount(guest));

  group('搜索推荐', () {
    const path = '/main/suggest';
    final list = find.byKey(const ValueKey('suggestions'));
    Finder row(String word) => find.descendant(of: list, matching: find.text(word, findRichText: true));

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }

    testWidgets('第一个字就有推荐，占满一行，匹配的部分用主色', (tester) async {
      await open(tester, (hub) => VideoSearchPage(hub: hub));
      client.routes[path] = (_) => suggestJson(['猫和老鼠', '猫咪'], '猫');
      await type(tester, '猫');
      expect(client.requestsTo(path), isEmpty, reason: '停一下再问');
      await tester.pump(const Duration(milliseconds: 160));
      await settle(tester);
      expect(client.requestsTo(path).single.queryParameters['term'], '猫');
      expect(row('猫和老鼠'), findsOneWidget);
      expect(tester.getSize(find.ancestor(of: row('猫和老鼠'), matching: find.byType(InkWell)).first).width, 1280);
      final span = tester.widget<RichText>(row('猫和老鼠')).text as TextSpan;
      final colors = <String, Color?>{};
      span.visitChildren((child) {
        if (child is TextSpan && child.text != null) colors[child.text!] = child.style?.color;
        return true;
      });
      final primary = Theme.of(tester.element(list)).colorScheme.primary;
      expect((colors['猫'], colors['和老鼠'] == primary), (primary, false));
    });

    testWidgets('连着打字只问最后一次', (tester) async {
      await open(tester, (hub) => VideoSearchPage(hub: hub));
      client.routes[path] = (uri) => suggestJson(['${uri.queryParameters['term']}推荐'], '');
      for (final text in ['n', 'ne', 'nek', 'neko']) {
        await type(tester, text);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await settle(tester);
      expect(client.requestsTo(path).map((uri) => uri.queryParameters['term']), ['neko']);
      expect(row('neko推荐'), findsOneWidget);
    });

    testWidgets('先问的后回来，不会盖掉后问的', (tester) async {
      await open(tester, (hub) => VideoSearchPage(hub: hub));
      final slow = Completer<Map<String, dynamic>>();
      client.routes[path] = (uri) => uri.queryParameters['term'] == '旧' ? slow.future : suggestJson(['新词条'], '新');
      await type(tester, '旧');
      await tester.pump(const Duration(milliseconds: 160));
      await type(tester, '新');
      await settle(tester);
      expect(row('新词条'), findsOneWidget);
      slow.complete(suggestJson(['旧词条'], '旧'));
      await settle(tester);
      expect(row('旧词条'), findsNothing);
      expect(row('新词条'), findsOneWidget);
    });

    testWidgets('点一行直接搜；点右边的箭头只填进去', (tester) async {
      await open(tester, (hub) => VideoSearchPage(hub: hub));
      client.routes[path] = (_) => suggestJson(['猫和老鼠', '猫咪'], '猫');
      await type(tester, '猫');
      await settle(tester);
      await tester.tap(find.byTooltip('填入搜索框').last);
      await settle(tester);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '猫咪');
      expect(find.byType(VideoGridCard), findsNothing);
      await tester.tap(row('猫和老鼠'));
      await settle(tester);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '猫和老鼠');
      expect(list, findsNothing);
      expect(find.byType(VideoGridCard), findsWidgets);
    });

    testWidgets('取不到推荐时安安静静；清空后不再显示', (tester) async {
      await open(tester, (hub) => VideoSearchPage(hub: hub));
      client.routes[path] = (_) => throw const BiliException('', -412);
      await type(tester, '猫');
      await settle(tester);
      expect((list.evaluate().length, find.byType(SnackBar).evaluate().length), (0, 0));
      expect(find.text('大家都在搜'), findsOneWidget);
      client.routes[path] = (_) => suggestJson(['猫咪'], '猫');
      await type(tester, '猫咪');
      await settle(tester);
      expect(list, findsOneWidget);
      await type(tester, '');
      await settle(tester);
      expect(list, findsNothing);
    });
  });

  group('选集', () {
    final parts = [
      for (var page = 1; page <= 30; page++)
        BiliPart(cid: 100 + page, page: page, title: '第 $page 节', durationSec: 300),
    ];
    final season = BiliSeason(
      id: 1,
      title: '从零开始',
      episodes: [
        const BiliEpisode(bvid: 'BV1sample0001', aid: 1, cid: 101, title: '第一集', section: '上篇'),
        const BiliEpisode(bvid: 'BV1second', aid: 2, cid: 21, title: '第二集', section: '下篇'),
      ],
    );

    Future<void> openDetail(WidgetTester tester, BiliDetail detail, {Size size = const Size(1344, 900)}) async {
      final using = FakeBiliClient()..details[detail.video.bvid] = detail;
      await open(
        tester,
        (hub) {
          unawaited(hub.session!.open(sampleVideo));
          return VideoPlayerPage(hub: hub);
        },
        size: size,
        using: using,
      );
    }

    testWidgets('显示当前第几 P，点另一 P 切过去；合集点另一集换视频', (tester) async {
      await openDetail(tester, detailOf(cid: 101, pages: parts, season: season));
      expect(tester.takeException(), isNull);
      expect(find.text('1/30'), findsOneWidget);
      expect(find.text('合集 · 从零开始'), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);
      expect(find.text('下篇'), findsOneWidget);
      expect(find.text('自动连播'), findsOneWidget);
      await tester.tap(find.text('第 3 节'));
      await settle(tester);
      expect((hub.session!.cid, find.text('3/30').evaluate().length), (103, 1));
      client.details['BV1second'] = detailOf(
        video: const BiliVideo(bvid: 'BV1second', aid: 2, title: '换成第二集了', cover: '', upName: 'UP'),
        cid: 21,
        season: season,
      );
      await tester.tap(find.text('第二集'));
      await settle(tester);
      expect(find.text('换成第二集了'), findsWidgets);
      expect(find.text('2/2'), findsOneWidget);
      expect(find.text('视频选集'), findsNothing);
      expect(client.requestsTo('/x/v2/reply/main').last.queryParameters['oid'], '2', reason: '评论跟着换');
    });

    testWidgets('窄窗口也不溢出；只有一个视频时不显示', (tester) async {
      await openDetail(
        tester,
        detailOf(cid: 101, pages: parts, season: season),
        size: const Size(420, 800),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await openDetail(tester, detailOf());
      expect(find.text('视频选集'), findsNothing);
      expect(find.text('自动连播'), findsNothing);
    });

    testWidgets('互动视频：选项在画面上，不显示选集；结局有两个按钮', (tester) async {
      final using = FakeBiliClient()
        ..details['BV1sample0001'] = detailOf(pages: parts, season: season, interactive: true);
      using.routes['/x/player/wbi/v2'] = (_) => {
        'code': 0,
        'data': {
          'interaction': {'graph_version': 1},
        },
      };
      using.routes['/x/stein/edgeinfo_v2'] = (uri) => {
        'code': 0,
        'data': {
          'edge_id': 1,
          'is_leaf': uri.queryParameters['edge_id'] == null ? 0 : 1,
          'hidden_vars': [
            {'id_v2': r'$a', 'value': 3, 'type': 1, 'is_show': 1, 'name': '好感度'},
          ],
          'edges': {
            'dimension': {'width': 1920, 'height': 1080},
            'questions': [
              if (uri.queryParameters['edge_id'] == null)
                {
                  'type': 2,
                  'start_time_r': 8000,
                  'duration': -1,
                  'pause_video': 1,
                  'choices': [
                    {'id': 2, 'cid': 22, 'option': '左边的门', 'x': 480, 'y': 540},
                    {'id': 3, 'cid': 33, 'option': '右边的门', 'x': 1900, 'y': 1070},
                  ],
                },
            ],
          },
        },
      };
      await open(
        tester,
        (hub) {
          unawaited(hub.session!.open(sampleVideo));
          return VideoPlayerPage(hub: hub);
        },
        size: const Size(1344, 900),
        using: using,
      );
      player.emit(duration: const Duration(seconds: 100));
      await settle(tester);
      expect(find.text('视频选集'), findsNothing);
      expect(find.text('好感度 3'), findsOneWidget);
      player.emit(position: const Duration(seconds: 95));
      await settle(tester);
      final picture = tester.getRect(find.byType(FakeVideoView));
      final left = tester.getCenter(find.text('左边的门'));
      expect(left.dx, closeTo(picture.left + picture.width / 4, 2));
      expect(left.dy, closeTo(picture.center.dy, 2));
      final right = tester.getRect(find.text('右边的门'));
      expect(right.right, lessThanOrEqualTo(picture.right), reason: '贴边的选项往里收');
      await tester.tap(find.text('左边的门'));
      await settle(tester);
      expect(hub.session!.cid, 22);
      player.emit(duration: const Duration(seconds: 50), position: const Duration(seconds: 50));
      await settle(tester);
      player.emit(completed: true, playing: false);
      await settle(tester);
      expect(find.text('回到上一个选择'), findsOneWidget);
      await tester.tap(find.text('从头开始'));
      await settle(tester);
      expect(hub.session!.cid, 9);
      expect(tester.takeException(), isNull);
    });

    testWidgets('续播提示可以点「从头播放」', (tester) async {
      await open(tester, (hub) {
        unawaited(hub.session!.open(sampleVideo, start: const Duration(seconds: 125)));
        return VideoPlayerPage(hub: hub);
      });
      expect(find.text('已跳到上次看到的 02:05'), findsOneWidget);
      await tester.tap(find.text('从头播放'));
      await settle(tester);
      expect(player.seeks.last, Duration.zero);
      expect(find.text('已跳到上次看到的 02:05'), findsNothing);
    });

    testWidgets('在评论框里打字时空格不会暂停视频，点时间会跳转', (tester) async {
      await open(tester, (hub) {
        unawaited(hub.session!.open(sampleVideo));
        return VideoPlayerPage(hub: hub);
      }, size: const Size(1344, 2200));
      player.emit(duration: const Duration(seconds: 700));
      await settle(tester);
      await tester.tap(
        find.descendant(of: find.byKey(const ValueKey('comment-composer')), matching: find.byType(TextField)),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect((player.toggled, player.seeks.length), (0, 0));
    });
  });

  group('UP 主主页', () {
    Widget page(VideoHub hub) => VideoSpacePage(hub: hub, mid: 42, name: '先用这个名字');

    testWidgets('头部、排序、主页内搜索、翻页', (tester) async {
      await open(tester, page);
      expect(tester.takeException(), isNull);
      expect(find.text('猫耳机研究所'), findsOneWidget);
      expect(find.text('LV6'), findsOneWidget);
      expect(find.text('32.6万 粉丝'), findsOneWidget);
      expect(find.text('视频 40'), findsOneWidget);
      const path = '/x/space/wbi/arc/search';
      await tester.tap(find.text('最多播放'));
      await settle(tester);
      expect(client.requestsTo(path).last.queryParameters['order'], 'click');
      await tester.enterText(find.byKey(const ValueKey('space-search')), '耳机');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(client.requestsTo(path).last.queryParameters['keyword'], '耳机');
      expect(client.requestsTo(path).last.queryParameters['pn'], '1');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -6000));
      await settle(tester);
      expect(client.requestsTo(path).last.queryParameters['pn'], '2');
    });

    testWidgets('关注：成功后粉丝数跟着变，失败说明原因', (tester) async {
      await open(tester, page, account: member);
      await tester.tap(find.widgetWithText(FilledButton, '关注'));
      await settle(tester);
      expect(client.postsTo('/x/relation/modify').single['fid'], '42');
      expect(find.text('已关注'), findsOneWidget);
      client.postFailure = const BiliException('操作过于频繁', 22015);
      await tester.tap(find.text('已关注'));
      await settle(tester);
      expect(find.textContaining('操作过于频繁'), findsOneWidget);
      expect(find.text('已关注'), findsOneWidget);
    });

    testWidgets('动态的各种类型都能显示，认不出的给「在 B 站查看」', (tester) async {
      final opened = <Uri>[];
      final original = openBiliWeb;
      openBiliWeb = (uri) async {
        opened.add(uri);
        return true;
      };
      addTearDown(() => openBiliWeb = original);
      await open(tester, page, size: const Size(1000, 4200));
      await tester.tap(find.text('动态'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(DynamicCard), findsNWidgets(6));
      Finder card(String id) => find.byKey(ValueKey('dynamic-$id'));
      Finder inside(String id, String text) => find.descendant(of: card(id), matching: find.text(text));
      expect(inside('1001', '小房间声学处理实测：花 200 块能改善多少'), findsOneWidget);
      expect(inside('1002', '桌面近况'), findsOneWidget);
      expect(find.descendant(of: card('1002'), matching: find.bySemanticsLabel('查看图片')), findsNWidgets(5));
      expect(inside('1003', '@声学小课堂'), findsOneWidget);
      expect(inside('1004', '原动态已被删除'), findsOneWidget);
      expect(inside('1005', '无损播放链路检查清单'), findsOneWidget);
      expect(inside('1006', '这种动态暂时无法在软件里显示'), findsOneWidget);
      await tester.tap(inside('1006', '在 B 站查看'));
      await settle(tester);
      expect(opened.single.toString(), 'https://t.bilibili.com/1006');
      await tester.tap(inside('1001', '小房间声学处理实测：花 200 块能改善多少'));
      await settle(tester);
      expect(client.detailCalls.last, 'BV1dynamic01');
      expect(find.byType(VideoPlayerPage), findsOneWidget);
    });

    testWidgets('被 B 站限制时说明并给登录和重试', (tester) async {
      final using = FakeBiliClient();
      final good = using.routes['/x/space/wbi/arc/search']!;
      using.routes['/x/space/wbi/arc/search'] = (_) => throw const BiliException('风控校验失败', -352);
      await open(tester, page, using: using);
      expect(find.text('B 站暂时限制了访问，登录后再试'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
      using.routes['/x/space/wbi/arc/search'] = good;
      await tester.tap(find.text('重试'));
      await settle(tester);
      expect(find.byType(VideoGridCard), findsWidgets);
    });

    for (final size in const [Size(1600, 900), Size(760, 700), Size(380, 700)]) {
      testWidgets('不溢出 $size', (tester) async {
        await open(tester, page, size: size, textScale: 1.3);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('动态'));
        await settle(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
        await settle(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('我的 B 站', () {
    Widget page(VideoHub hub) => VideoMinePage(hub: hub);

    testWidgets('头部和历史分组；点历史带着分 P 和进度', (tester) async {
      await open(tester, page, account: member, size: const Size(1280, 1600));
      expect(tester.takeException(), isNull);
      expect(find.text('示例账号'), findsOneWidget);
      expect(find.text('LV5'), findsOneWidget);
      expect(find.text('128.5 硬币'), findsOneWidget);
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('昨天'), findsOneWidget);
      expect(find.text('更早'), findsOneWidget);
      expect(find.textContaining('已看完'), findsWidgets);
      client.details['BV1related000'] = detailOf(
        video: sampleVideos(1).single,
        cid: 6999,
        pages: const [
          BiliPart(cid: 6999, page: 1, title: '一', durationSec: 95),
          BiliPart(cid: 7000, page: 2, title: '二', durationSec: 95),
        ],
      );
      await tester.tap(find.byType(VideoGridCard).first);
      await settle(tester);
      expect(client.playCalls.single, (bvid: 'BV1related000', cid: 7000));
      expect(player.sources.single.start, const Duration(seconds: 35));
    });

    testWidgets('收藏夹：失效的点不开，可以全部当音乐播放', (tester) async {
      await open(tester, page, account: member, withMusic: true);
      await tester.tap(find.text('收藏夹'));
      await settle(tester);
      expect(client.requestsTo('/x/v3/fav/folder/created/list-all').single.queryParameters['up_mid'], '7');
      await tester.tap(find.text('默认收藏夹'));
      await settle(tester);
      expect(find.text('B 站收藏夹 · 22 个视频'), findsOneWidget);
      await tester.tap(find.text('已失效视频'));
      await settle(tester);
      expect(find.text('这个视频已经失效了'), findsOneWidget);
      expect(client.playCalls, isEmpty);
      await tester.tap(find.text('全部当音乐播放'));
      await settle(tester);
      expect(client.requestsTo('/x/v3/fav/resource/list').map((uri) => uri.queryParameters['pn']), ['1', '2']);
      expect(hub.music!.queue, hasLength(21), reason: '两页一共 22 个，去掉一个失效的');
    });

    testWidgets('稍后再看和关注', (tester) async {
      await open(tester, page, account: member, withMusic: true);
      await tester.tap(find.text('稍后再看'));
      await settle(tester);
      expect(find.byType(VideoGridCard), findsNWidgets(3));
      expect(find.textContaining('看到 00:40'), findsOneWidget);
      await tester.tap(find.text('全部当音乐播放'));
      await settle(tester);
      expect(hub.music!.queue, hasLength(3));
      await tester.tap(find.widgetWithText(ChoiceChip, '关注'));
      await settle(tester);
      await tester.tap(find.text('代码与猫'));
      await settle(tester);
      expect(tester.widget<VideoSpacePage>(find.byType(VideoSpacePage)).mid, 301);
      expect(client.posts, isEmpty, reason: '只读，不改账号里的东西');
    });

    testWidgets('登录失效时给登录入口', (tester) async {
      final using = FakeBiliClient();
      using.routes['/x/web-interface/history/cursor'] = (_) => {'code': -101};
      using.routes['/x/web-interface/nav'] = (_) => {'code': -101};
      await open(tester, page, account: member, using: using);
      expect(find.text('登录状态已失效，请重新登录 B 站账号'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
    });

    testWidgets('没登录只有本机记录和登录入口', (tester) async {
      await open(tester, page);
      expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '历史记录'), findsNothing);
      expect(find.text('还没有观看记录'), findsOneWidget);
      expect(client.requests, isEmpty);
      hub.store!.recordWatch(
        bvid: 'BV1local',
        title: '本机看过的',
        cover: '',
        upName: 'UP',
        durationSec: 300,
        positionMs: 65000,
        cid: 3,
        page: 2,
      );
      await settle(tester);
      expect(find.text('P2 · 已观看 01:05 / 05:00'), findsOneWidget);
    });

    testWidgets('视频设置里的开关', (tester) async {
      await open(tester, page);
      await tester.tap(find.byTooltip('视频设置'));
      await settle(tester);
      await tester.tap(find.text('同步观看记录到 B 站'));
      await tester.tap(find.text('自动连播'));
      await settle(tester);
      expect((hub.store!.settings.syncHistory, hub.store!.settings.autoplayNext), (false, false));
    });

    for (final size in const [Size(1600, 900), Size(760, 700), Size(380, 700)]) {
      testWidgets('不溢出 $size', (tester) async {
        await open(tester, page, account: member, withMusic: true, size: size, textScale: 1.3);
        expect(tester.takeException(), isNull);
        for (final tab in ['收藏夹', '稍后再看', '关注', '本机记录']) {
          await tester.tap(find.widgetWithText(ChoiceChip, tab));
          await settle(tester);
          expect(tester.takeException(), isNull, reason: tab);
        }
      });
    }
  });

  for (final (name, page) in [
    ('首页', (VideoHub hub) => Scaffold(body: VideoPage(hub: hub))),
    ('搜索', (VideoHub hub) => VideoSearchPage(hub: hub, initialQuery: '猫')),
  ]) {
    testWidgets('视频$name：窗口很高时自动加载到填满，窗口变大了接着补', (tester) async {
      int cards() => tester.widget<SliverGrid>(find.byType(SliverGrid)).delegate.estimatedChildCount!;
      final many = FakeBiliClient()..listPages = 20;
      await open(tester, page, using: many, size: const Size(1600, 900));
      final small = cards();
      expect(small, lessThan(24 * 20), reason: '没滚动就不用全部加载');
      tester.view.physicalSize = const Size(3840, 2160);
      await settle(tester);
      expect(cards(), greaterThan(small));
      final position = tester.state<ScrollableState>(
        find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
      ).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(cards(), lessThan(24 * 20));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('切到别的页面再回来还是原来的视频和位置；收起很久再打开才换新的', (tester) async {
    var now = DateTime(2026, 12, 27, 20);
    final many = FakeBiliClient()..listPages = 20;
    await open(tester, (hub) => _TabHost(hub: hub), using: many);
    hub.home.now = () => now;
    ScrollPosition position() => tester.state<ScrollableState>(
      find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    ).position;
    position().jumpTo(700);
    await settle(tester);
    final pages = many.popularCalls.toList();

    await tester.tap(find.byType(Switch));
    await settle(tester);
    expect(find.byType(VideoPage), findsNothing);
    await tester.tap(find.byType(Switch));
    await settle(tester);
    expect(position().pixels, 700);
    expect(many.popularCalls, pages, reason: '没有重新加载');

    void window(AppLifecycleState state) => tester.binding.handleAppLifecycleStateChanged(state);
    Future<void> away(Duration time) async {
      window(AppLifecycleState.inactive);
      window(AppLifecycleState.hidden);
      now = now.add(time);
      window(AppLifecycleState.inactive);
      window(AppLifecycleState.resumed);
      await settle(tester);
    }

    await away(const Duration(minutes: 5));
    expect(many.popularCalls, pages);
    await away(const Duration(minutes: 31));
    expect(many.popularCalls.skip(pages.length), contains(1));
    expect(position().pixels, 0);
  });

  testWidgets('打不开视频时画面上有重试', (tester) async {
    await open(tester, (hub) => Scaffold(body: VideoPage(hub: hub)));
    client.playFailure = const BiliException('连不上');
    await tester.tap(find.byType(VideoGridCard).first);
    await settle(tester);
    expect(find.textContaining('连不上'), findsOneWidget);
    client.playFailure = null;
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect(find.textContaining('连不上'), findsNothing);
    expect(player.opened, 1);
    expect(player.isPlaying, isTrue);
  });

  testWidgets('登录后评论从头再取，点赞状态也跟着更新', (tester) async {
    await open(tester, (hub) => Scaffold(body: VideoPage(hub: hub)));
    await tester.tap(find.byType(VideoGridCard).first);
    await settle(tester);
    final before = client.requestsTo('/x/v2/reply/main').length;
    await BiliSession.instance.saveAccount(member);
    await settle(tester);
    expect(client.requestsTo('/x/v2/reply/main').length, before + 1);
    await BiliSession.instance.saveAccount(member);
    await settle(tester);
    expect(client.requestsTo('/x/v2/reply/main').length, before + 1);
  });

  testWidgets('视频首页：点账号进我的 B 站，点卡片进播放页', (tester) async {
    await open(tester, (hub) => Scaffold(body: VideoPage(hub: hub)));
    expect(find.byType(VideoGridCard), findsWidgets);
    await tester.tap(find.text('登录'));
    await settle(tester);
    expect(find.byType(VideoMinePage), findsOneWidget);
    Navigator.of(tester.element(find.byType(VideoMinePage))).pop();
    await settle(tester);
    await tester.tap(find.byType(VideoGridCard).first);
    await settle(tester);
    expect(find.byType(VideoPlayerPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// 用开关代替左边栏：关上就换成别的页面。
class _TabHost extends StatefulWidget {
  const _TabHost({required this.hub});

  final VideoHub hub;

  @override
  State<_TabHost> createState() => _TabHostState();
}

class _TabHostState extends State<_TabHost> {
  bool shown = true;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(actions: [Switch(value: shown, onChanged: (value) => setState(() => shown = value))]),
    body: shown ? VideoPage(hub: widget.hub) : const SizedBox.expand(),
  );
}
