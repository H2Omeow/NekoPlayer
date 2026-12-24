import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_session.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

late FakeVideoPlayer player;
late FakeBiliClient client;
late VideoSettingsStore store;
late VideoHub hub;
late VideoSession session;
var created = 0;

/// 会话自己不需要界面；放一个空页面是为了让定时器跟着测试一起结束。
Future<void> start(WidgetTester tester, {BiliDetail? detail, BiliAccount account = guest}) async {
  useAccount(account);
  created = 0;
  player = FakeVideoPlayer();
  client = FakeBiliClient();
  if (detail != null) client.details[detail.video.bvid] = detail;
  store = await VideoSettingsStore.open();
  hub = VideoHub(
    client: client,
    store: store,
    probe: (_) async => true,
    createSurface: ({required VoidCallback onOutputError}) {
      created++;
      return fakeSurface(player)(onOutputError: onOutputError);
    },
  );
  session = hub.session!;
  await tester.pumpWidget(HubHost(hub: hub, child: const SizedBox()));
}

Future<void> settle(WidgetTester tester) async {
  for (var index = 0; index < 6; index++) {
    await tester.pump();
  }
}

Future<void> finish(WidgetTester tester, {int seconds = 200}) async {
  player.emit(position: Duration(seconds: seconds), playing: false, completed: true);
  await settle(tester);
}

Future<void> loaded(WidgetTester tester, {int seconds = 200, int at = 0}) async {
  player.emit(
    duration: Duration(seconds: seconds),
    position: Duration(seconds: at),
  );
  await settle(tester);
}

const parts = [
  BiliPart(cid: 9, page: 1, title: '开场', durationSec: 200),
  BiliPart(cid: 10, page: 2, title: '正片', durationSec: 300),
];
const second = BiliVideo(bvid: 'BV1second', aid: 2, title: '合集第二集', cover: '', upName: 'UP');
const season = BiliSeason(
  id: 5,
  title: '合集',
  episodes: [
    BiliEpisode(bvid: 'BV1sample0001', aid: 1, cid: 9, title: '第一集'),
    BiliEpisode(bvid: 'BV1second', aid: 2, cid: 21, title: '第二集'),
  ],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => useAccount(guest));

  group('分 P 与连播', () {
    testWidgets('切 P 只换音视频流和弹幕，不重建播放器、不重新取视频信息', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      await session.open(sampleVideo);
      await loaded(tester);
      expect((session.partIndex, session.part!.title), (0, '开场'));
      await session.playPart(parts[1]);
      await settle(tester);
      expect((session.cid, session.partIndex), (10, 1));
      expect(client.playCalls.map((call) => call.cid), [9, 10]);
      expect(client.detailCalls, hasLength(1));
      expect((created, player.disposed), (1, false));
      expect(session.position, Duration.zero);
    });

    testWidgets('播完接下一 P，再接合集下一个，最后一个播完停住', (tester) async {
      await start(
        tester,
        detail: detailOf(pages: parts, season: season),
      );
      client.details[second.bvid] = detailOf(video: second, cid: 21, season: season);
      await session.open(sampleVideo);
      await loaded(tester);
      await finish(tester);
      expect(session.cid, 10);
      await loaded(tester, seconds: 300);
      await finish(tester, seconds: 300);
      expect((session.video!.bvid, session.cid), ('BV1second', 21));
      expect(player.sources.last.start, isNull, reason: '连播从头开始');
      await loaded(tester);
      expect(session.hasNext, isFalse);
      await finish(tester);
      expect(player.opened, 3, reason: '不会自动放相关推荐');
      expect(created, 1);
    });

    testWidgets('关掉自动连播后播完停住，仍然可以手动下一个', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      session.setAutoplayNext(false);
      await session.open(sampleVideo);
      await loaded(tester);
      await finish(tester);
      expect(session.cid, 9);
      expect(session.hasNext, isTrue);
      expect(await session.playNext(), isTrue);
      await settle(tester);
      expect(session.cid, 10);
      expect((await VideoSettingsStore.open()).settings.autoplayNext, isFalse);
    });

    testWidgets('连续切换时先点的那一 P 晚回来也不会盖掉后点的', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      await session.open(sampleVideo);
      await loaded(tester);
      unawaited(session.playPart(parts[1]));
      unawaited(session.playPart(parts[0]));
      await settle(tester);
      expect(session.cid, 9);
      expect(player.sources.last.uri, contains('/9.m4s'));
    });
  });

  group('接着看', () {
    testWidgets('没登录用本机记录，跳过去有提示，可以从头播放', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      store.recordWatch(
        bvid: sampleVideo.bvid,
        title: '',
        cover: '',
        upName: '',
        durationSec: 300,
        positionMs: 125000,
        cid: 10,
        page: 2,
      );
      await session.open(sampleVideo);
      await settle(tester);
      expect(session.cid, 10);
      expect(player.sources.single.start, const Duration(seconds: 125));
      expect((session.resume.value!.position.inSeconds, session.resume.value!.page), (125, 2));
      expect(client.requestsTo('/x/player/wbi/v2').single.queryParameters['cid'], '10', reason: '只问这一段分了哪些章节');
      await session.playFromStart();
      await settle(tester);
      expect((session.cid, session.resume.value), (9, null));
    });

    testWidgets('登录后用 B 站的记录；离片尾不到 10 秒不跳', (tester) async {
      await start(
        tester,
        detail: detailOf(pages: parts),
        account: member,
      );
      var ms = 60000;
      client.routes['/x/player/wbi/v2'] = (_) => {
        'code': 0,
        'data': {'last_play_time': ms, 'last_play_cid': 9},
      };
      await session.open(sampleVideo);
      await settle(tester);
      expect(player.sources.last.start, const Duration(seconds: 60));
      unawaited(session.close());
      await settle(tester);
      player = FakeVideoPlayer();
      ms = 195000;
      await session.open(sampleVideo);
      await settle(tester);
      expect(player.sources.last.start, isNull);
      expect(session.resume.value, isNull);
    });

    testWidgets('从历史记录进来带着分 P 和进度', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      await session.open(sampleVideo, cid: 10, start: const Duration(seconds: 33));
      await settle(tester);
      expect((session.cid, player.sources.single.start), (10, const Duration(seconds: 33)));
    });

    testWidgets('提示 8 秒后自己消失', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      await session.open(sampleVideo, start: const Duration(seconds: 33));
      await settle(tester);
      expect(session.resume.value, isNotNull);
      await tester.pump(const Duration(seconds: 9));
      expect(session.resume.value, isNull);
    });
  });

  group('同步观看记录', () {
    const path = '/x/v2/history/report';

    testWidgets('登录后每 15 秒、暂停、离开时各报一次', (tester) async {
      await start(
        tester,
        detail: detailOf(pages: parts),
        account: member,
      );
      await session.open(sampleVideo);
      await loaded(tester, at: 14);
      await tester.pump(const Duration(seconds: 15));
      expect(client.postsTo(path).single, {'aid': '1', 'cid': '9', 'progress': '14'});
      player.emit(position: const Duration(seconds: 20));
      await tester.pump();
      await session.pause();
      await tester.pump();
      expect(client.postsTo(path).last['progress'], '20');
      await tester.pump(const Duration(seconds: 40));
      expect(client.postsTo(path), hasLength(2), reason: '暂停着不再报');
      player.emit(position: const Duration(seconds: 25));
      await tester.pump();
      unawaited(session.close());
      await settle(tester);
      expect(client.postsTo(path).last['progress'], '25');
      expect(client.postsTo(path), hasLength(3));
    });

    testWidgets('没登录或关掉开关时不报；失败不影响播放', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      await session.open(sampleVideo);
      await loaded(tester, at: 14);
      await tester.pump(const Duration(seconds: 16));
      expect(client.posts, isEmpty);

      useAccount(member);
      store.updateSettings(store.settings.copyWith(syncHistory: false));
      player.emit(position: const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 16));
      expect(client.posts, isEmpty);

      store.updateSettings(store.settings.copyWith(syncHistory: true));
      client.postFailure = const BiliException('失败', -400);
      final messages = <String>[];
      final sub = session.messages.listen(messages.add);
      await tester.pump(const Duration(seconds: 16));
      await settle(tester);
      expect(client.postsTo(path), hasLength(1));
      expect((session.error, messages.length, tester.takeException()), (null, 0, null));
      unawaited(sub.cancel());
    });
  });

  group('打不开和断线', () {
    testWidgets('取不到视频信息时可以重试，成功后照原来要的打开', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      client.detailFailure = const BiliException('连不上');
      await session.open(sampleVideo, cid: 10, start: const Duration(seconds: 50));
      await settle(tester);
      expect(session.error, contains('连不上'));
      client.detailFailure = null;
      await session.retry();
      await loaded(tester, seconds: 300, at: 50);
      expect(session.error, isNull);
      expect((session.cid, player.sources.single.start), (10, const Duration(seconds: 50)));
    });

    testWidgets('取不到播放地址时，点播放就是再试一次', (tester) async {
      await start(tester);
      client.playFailure = const BiliException('连不上');
      await session.open(sampleVideo, start: const Duration(seconds: 50));
      await settle(tester);
      expect(session.error, contains('连不上'));
      client.playFailure = null;
      await session.toggle();
      await loaded(tester, at: 50);
      expect((session.error, session.playing), (null, true));
      expect(player.sources.single.start, const Duration(seconds: 50));
    });

    testWidgets('播放器打不开地址时停下来，不会一直显示在放', (tester) async {
      await start(tester);
      await session.open(sampleVideo);
      await settle(tester);
      expect(session.playing, isTrue);
      player.emit(error: 'Failed to open https://example.test/9.m4s?token=1');
      await settle(tester);
      expect((session.error, session.playing), ('连不上视频服务器，请检查网络后重试。', false));
    });

    testWidgets('播放器点名打不开的地址，探测时又通了也换成备用的', (tester) async {
      await start(tester);
      client.playBackups = const ['https://backup.test/9.m4s'];
      await session.open(sampleVideo);
      await loaded(tester, at: 30);
      player.emit(error: 'Failed to open ${player.sources.single.uri}.');
      await settle(tester);
      expect(player.sources.last.uri, 'https://backup.test/9.m4s');
      expect(player.sources.last.start, const Duration(seconds: 30));
      expect(session.error, isNull);
    });

    testWidgets('放到一半断了：换个新地址从断的地方接着放；又断在同一处就算放完', (tester) async {
      await start(tester, detail: detailOf(pages: parts));
      await session.open(sampleVideo);
      await loaded(tester, at: 80);
      await finish(tester, seconds: 80);
      expect((session.cid, session.playing), (9, true));
      expect(client.playCalls, hasLength(2));
      expect(player.sources.last.start, const Duration(seconds: 80));
      await loaded(tester, at: 80);
      await finish(tester, seconds: 80);
      expect(session.cid, 10, reason: '不会在同一处来回试');
    });

    testWidgets('断了又连不上：说明原因，重试时从断的地方接着放', (tester) async {
      await start(tester);
      await session.open(sampleVideo);
      await loaded(tester, at: 80);
      client.playFailure = const BiliException('连不上');
      await finish(tester, seconds: 80);
      expect(session.error, contains('连不上'));
      client.playFailure = null;
      await session.retry();
      await settle(tester);
      expect(session.error, isNull);
      expect(player.sources.last.start, const Duration(seconds: 80));
    });

    testWidgets('报过错但还在往前放：提示自己消失', (tester) async {
      await start(tester);
      await session.open(sampleVideo);
      await loaded(tester, at: 80);
      player.emit(error: 'tcp: timed out');
      await settle(tester);
      expect((session.error, session.playing), ('tcp: timed out', true));
      player.emit(position: const Duration(milliseconds: 80900));
      await settle(tester);
      expect(session.error, isNotNull);
      player.emit(position: const Duration(milliseconds: 81100));
      await settle(tester);
      expect(session.error, isNull);
      expect(client.playCalls, hasLength(1));
    });

    testWidgets('登录后换成能看的更高清晰度，从现在的位置接着放', (tester) async {
      await start(tester);
      client.playQuality = 32;
      await session.open(sampleVideo);
      await loaded(tester, at: 60);
      client.playQuality = 80;
      await BiliSession.instance.saveAccount(member);
      await settle(tester);
      expect((session.source!.quality, player.opened), (80, 2));
      expect(player.sources.last.start, const Duration(seconds: 60));
      await loaded(tester, at: 60);

      // 登录信息刷新、清晰度没变时都不重新打开
      await BiliSession.instance.saveAccount(member);
      await BiliSession.instance.saveAccount(guest);
      await settle(tester);
      expect(player.opened, 2);
    });
  });

  testWidgets('关闭后释放播放器，再打开另建一个', (tester) async {
    await start(tester);
    await session.open(sampleVideo);
    await loaded(tester, at: 30);
    final first = player;
    unawaited(session.close());
    await settle(tester);
    expect((first.paused, first.disposed, session.active), (1, true, false));
    expect(store.positionOf(sampleVideo.bvid), 30000);
    player = FakeVideoPlayer();
    await session.open(sampleVideo);
    await settle(tester);
    expect((created, player.opened), (2, 1));
  });

  testWidgets('加载途中关闭，晚到的结果不会又放起来', (tester) async {
    await start(tester);
    unawaited(session.open(sampleVideo));
    unawaited(session.close());
    await settle(tester);
    expect((session.active, session.playing, player.opened), (false, false, 0));
  });

  group('互动视频', () {
    Map<String, dynamic> edge(
      int id, {
      List<Map<String, dynamic>> choices = const [],
      Map<String, dynamic> q = const {},
    }) => {
      'code': 0,
      'data': {
        'edge_id': id,
        'is_leaf': choices.isEmpty ? 1 : 0,
        'hidden_vars': [
          {'id_v2': r'$love', 'value': 0, 'type': 1, 'is_show': 1, 'name': '好感度'},
        ],
        'edges': {
          'dimension': {'width': 1920, 'height': 1080},
          'questions': [
            if (choices.isNotEmpty)
              {'type': 1, 'start_time_r': 8000, 'duration': -1, 'pause_video': 1, 'choices': choices, ...q},
          ],
        },
      },
    };

    late Map<int?, Map<String, dynamic>> graph;

    Future<void> open(WidgetTester tester) async {
      await start(
        tester,
        detail: detailOf(pages: parts, season: season, interactive: true),
        account: member,
      );
      client.routes['/x/player/wbi/v2'] = (_) => {
        'code': 0,
        'data': {
          'last_play_time': 60000,
          'last_play_cid': 9,
          'interaction': {'graph_version': 77},
        },
      };
      client.routes['/x/stein/edgeinfo_v2'] = (uri) {
        if (uri.queryParameters['graph_version'] != '77') throw StateError('剧情图版本不对：$uri');
        final node = graph[int.tryParse(uri.queryParameters['edge_id'] ?? '')];
        return node ?? (throw const BiliException('', -500));
      };
      await session.open(sampleVideo);
      await loaded(tester);
    }

    setUp(() {
      graph = {
        null: edge(
          1,
          choices: [
            {'id': 2, 'cid': 22, 'option': '送花', 'native_action': r'$love=$love+1'},
            {'id': 3, 'cid': 33, 'option': '走开', 'is_default': 1},
          ],
        ),
        2: edge(
          2,
          choices: [
            {'id': 4, 'cid': 44, 'option': '只有送过花才有', 'condition': r'$love>=1'},
            {'id': 5, 'cid': 55, 'option': '不该出现', 'condition': r'$love<1'},
          ],
        ),
        3: edge(3),
        4: edge(4),
      };
    });

    testWidgets('离片尾 8 秒出选项并暂停，选完换到那一段；结局可以退回和重来', (tester) async {
      await open(tester);
      expect(session.interactive, isTrue);
      expect((session.season, session.hasNext, session.resume.value), (null, false, null), reason: '不显示选集、不续播');
      player.emit(position: const Duration(seconds: 191));
      await settle(tester);
      expect(session.choosing, isFalse);
      player.emit(position: const Duration(seconds: 192, milliseconds: 100));
      await settle(tester);
      expect((session.choosing, player.paused), (true, 1));

      await session.choose(session.story!.choices.first);
      await loaded(tester);
      expect((session.cid, session.choosing, session.story!.shownValues.single.value), (22, false, 1));
      player.emit(position: const Duration(seconds: 195));
      await settle(tester);
      expect(session.story!.choices.single.text, '只有送过花才有');
      await session.choose(session.story!.choices.single);
      await loaded(tester);
      expect(session.storyEnded, isFalse);
      await finish(tester);
      expect((session.storyEnded, session.cid), (true, 44));

      await session.storyBack();
      await loaded(tester);
      expect((session.cid, session.storyEnded), (22, false));
      await session.storyRestart();
      await loaded(tester);
      expect((session.cid, session.story!.shownValues.single.value, session.story!.canGoBack), (9, 0, false));
      expect(client.postsTo('/x/v2/history/report'), isEmpty, reason: '互动视频不上报进度');
    });

    testWidgets('限时选择到点走默认项；往回拖时选项先收起来', (tester) async {
      graph[null] = edge(
        1,
        choices: [
          {'id': 2, 'cid': 22, 'option': '送花'},
          {'id': 3, 'cid': 33, 'option': '走开', 'is_default': 1},
        ],
        q: {'duration': 3000, 'pause_video': 0},
      );
      await open(tester);
      player.emit(position: const Duration(seconds: 193));
      await settle(tester);
      expect((session.choosing, player.paused), (true, 0));
      player.emit(position: const Duration(seconds: 100));
      await settle(tester);
      expect(session.choosing, isFalse);
      await tester.pump(const Duration(seconds: 4));
      expect(session.cid, 9, reason: '收起来之后倒计时也停了');
      player.emit(position: const Duration(seconds: 193));
      await settle(tester);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(session.cid, 33);
    });

    testWidgets('类型 0 在片尾直接走默认项，不显示选项', (tester) async {
      graph[null] = edge(
        1,
        choices: [
          {'id': 3, 'cid': 33, 'option': '', 'is_default': 1},
        ],
        q: {'type': 0},
      );
      await open(tester);
      player.emit(position: const Duration(seconds: 196));
      await settle(tester);
      expect(session.choosing, isFalse);
      await finish(tester);
      expect(session.cid, 33);
    });

    testWidgets('下一段取不到时留在原地，可以再选一次', (tester) async {
      await open(tester);
      final saved = graph.remove(2)!;
      player.emit(position: const Duration(seconds: 195));
      await settle(tester);
      final messages = <String>[];
      final sub = session.messages.listen(messages.add);
      final choice = session.story!.choices.first;
      await session.choose(choice);
      await settle(tester);
      expect((session.cid, session.choosing, messages.single), (9, true, '剧情加载失败，请重试'));
      graph[2] = saved;
      await session.choose(choice);
      await settle(tester);
      expect(session.cid, 22);
      expect(session.story!.values['love'], 1, reason: '失败的那次没有执行动作');
      unawaited(sub.cancel());
    });
  });
}
