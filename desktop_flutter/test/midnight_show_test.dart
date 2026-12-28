import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';
import 'package:nekoplayer_desktop/festival/midnight_plan.dart';
import 'package:nekoplayer_desktop/festival/midnight_show.dart';
import 'package:nekoplayer_desktop/festival/new_year.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/festival/midnight_players.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';
import 'festival_fakes.dart';
import 'social_fakes.dart';
import 'video_fakes.dart';

/// 和真的播放器一样有延迟：打开、跳转、继续都要过一会儿才动起来。
class SlowPlayer extends MidnightPlayer {
  SlowPlayer(this.now, {this.early = Duration.zero, this.rate = 1, this.onlyFromStart = false});

  final DateTime Function() now;
  final log = <String>[];

  /// 只会从头放，像视频那样。
  final bool onlyFromStart;
  @override
  final Duration early;
  @override
  double rate;
  Duration loading = const Duration(milliseconds: 700);
  bool broken = false;
  bool closed = false;
  bool saved = false;

  Duration? _from;
  DateTime? _moving;

  @override
  Duration? get position {
    final moving = _moving;
    if (moving == null || now().isBefore(moving)) return null;
    return _from! + now().difference(moving) * rate;
  }

  void _run(Duration from, Duration lag) {
    _from = from;
    _moving = now().add(lag);
  }

  int count(String name) => log.where((entry) => entry.startsWith(name)).length;

  @override
  bool get failed => false;
  @override
  bool get abandoned => closed;
  @override
  Future<void> prepare() async => log.add('prepare');
  @override
  Future<void> open(Duration start) async {
    log.add('open $start');
    if (!broken) _run(onlyFromStart ? Duration.zero : start, loading);
  }

  @override
  Future<void> hold() async {
    log.add('hold');
    _moving = null;
  }

  @override
  Future<void> go() async {
    log.add('go');
    _run(_from!, const Duration(milliseconds: 200));
  }

  @override
  Future<void> seek(Duration position) async {
    log.add('seek');
    _moving == null ? _from = position : _run(position, const Duration(milliseconds: 100));
  }

  @override
  Future<bool> rescue() async {
    log.add('rescue');
    return saved;
  }
}

void main() {
  late FestivalRig rig;
  late FestivalClock clock;
  late SlowPlayer player;
  late List<MidnightPlan> troubles;
  final song = socialTrack('1', '夜曲', '周杰伦');

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    SharedPreferences.setMockInitialValues({});
    troubles = [];
  });

  Future<MidnightShow> open(WidgetTester tester, DateTime start, {bool Function()? enabled}) async {
    rig = FestivalRig(tester, start);
    clock = rig.clock();
    await clock.start();
    player = SlowPlayer(rig.now);
    final show = MidnightShow(
      clock: clock,
      enabled: enabled ?? () => true,
      videoPlayer: (_) => player,
      songPlayer: (_) => player,
      onTrouble: troubles.add,
    );
    await show.restore();
    return show;
  }

  void close(MidnightShow show) {
    show.dispose();
    clock.dispose();
  }

  /// 走到当地的 [target]。
  Future<void> until(WidgetTester tester, DateTime target) => tester.pump(target.difference(clock.local));

  /// 现在放到的地方和零点差多少。
  Duration off(Duration at) => (player.position! - (at - NewYear.toMidnight(clock.local) * player.rate)).abs();

  final midnight = DateTime.utc(2027);
  const video = MidnightPlan(year: 2027);
  final singing = MidnightPlan(year: 2027, track: song, at: const Duration(seconds: 93), line: '为你弹奏');

  testWidgets('视频提前打开，停在开头，零点正好放到那一刻', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 20));
    player = SlowPlayer(rig.now, early: const Duration(seconds: 3), onlyFromStart: true);
    show.choose(video);
    expect(show.at, MidnightVideo.builtIn.at);
    expect(show.startTime, DateTime.utc(2026, 12, 31, 23, 59, 34, 600));

    await until(tester, midnight.subtract(const Duration(minutes: 3)));
    expect(player.log, isEmpty);
    await until(tester, midnight.subtract(const Duration(minutes: 2)));
    expect(player.log, ['prepare']);
    await until(tester, midnight.subtract(const Duration(milliseconds: 28300)));
    expect(player.log, ['prepare', 'open 0:00:00.000000']);
    expect(show.showing, isTrue);

    await until(tester, midnight);
    expect(off(show.at ?? MidnightVideo.builtIn.at), lessThan(MidnightTiming.tolerance));
    expect((player.count('hold'), player.count('go')), (1, 1));
    expect(player.count('seek'), lessThanOrEqualTo(2), reason: '回到开头一次，核对最多一次');
    await tester.pump(const Duration(seconds: 1));
    expect(show.plan, isNull, reason: '过了零点就作废');
    expect(troubles, isEmpty);
    close(show);
  });

  testWidgets('自己选的歌到点从头放，和零点核对一次', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 23));
    show.choose(singing);
    expect(show.startTime, DateTime.utc(2026, 12, 31, 23, 58, 27));
    await until(tester, midnight.subtract(const Duration(seconds: 94)));
    expect(player.count('open'), 0);
    await until(tester, midnight.subtract(const Duration(seconds: 60)));
    expect(player.log, ['prepare', 'open 0:00:00.000000', 'seek']);
    expect(off(singing.at), lessThan(MidnightTiming.tolerance));
    await until(tester, midnight);
    expect(off(singing.at), lessThan(MidnightTiming.tolerance));
    expect(player.count('seek'), 1, reason: '只对齐一次，不来回跳');
    close(show);
  });

  testWidgets('选得晚了就从该放到的地方开始；倍速也算进去', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 23, 59, 30));
    player.rate = 1.5;
    show.choose(singing);
    // 离零点 30 秒，1.5 倍速还能放 45 秒
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.log.single, startsWith('open 0:00:48'), reason: '来不及预先取了，直接打开');
    await until(tester, midnight);
    expect(off(singing.at), lessThan(MidnightTiming.tolerance));
    close(show);
  });

  testWidgets('电脑睡到零点前才醒，半分钟内接上', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 20));
    show.choose(singing);
    rig.slept = const Duration(hours: 3, minutes: 58, seconds: 40);
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 2));
    expect(player.count('open'), 1);
    expect(off(singing.at), lessThan(MidnightTiming.tolerance));
    close(show);
  });

  testWidgets('中途对准了时间，跟着改', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 22));
    show.choose(singing);
    // 原来本机慢了 40 秒
    rig.ahead = const Duration(seconds: 40);
    await tester.pump(const Duration(hours: 1, minutes: 1));
    await until(tester, midnight.subtract(const Duration(seconds: 92)));
    expect(player.count('open'), 1);
    await until(tester, midnight);
    expect(off(singing.at), lessThan(MidnightTiming.tolerance));
    close(show);
  });

  testWidgets('一直没动静就换个办法，还不行才说一声', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 23, 59));
    player.broken = true;
    show.choose(video);
    await until(tester, midnight.subtract(const Duration(seconds: 10)));
    expect(player.count('rescue'), 0);
    await tester.pump(const Duration(seconds: 12));
    expect(player.count('rescue'), 1);
    expect(troubles.single.year, 2027);
    expect(show.plan, isNull);
    close(show);

    final again = await open(tester, beijing(2026, 12, 31, 23, 59));
    player
      ..broken = true
      ..saved = true;
    again.choose(video);
    await tester.pump(const Duration(minutes: 2));
    expect((player.count('rescue'), troubles.length), (1, 1), reason: '换了一个能放的，不用说');
    close(again);
  });

  testWidgets('取消了就不放；打开以后自己关掉的，也不再管', (tester) async {
    final show = await open(tester, beijing(2026, 12, 31, 23, 50));
    show
      ..choose(singing)
      ..choose(null);
    await until(tester, midnight.subtract(const Duration(seconds: 30)));
    expect(player.log, isEmpty);

    show.choose(video);
    await tester.pump(const Duration(seconds: 5));
    expect(player.count('open'), 1);
    player.closed = true;
    await tester.pump(const Duration(seconds: 40));
    expect((player.count('open'), player.count('rescue'), troubles.length), (1, 0, 0));
    close(show);
  });

  testWidgets('重新打开软件还在；过了那一年就清掉', (tester) async {
    final show = await open(tester, beijing(2026, 12, 25));
    show.choose(singing);
    await tester.pump();
    close(show);

    final later = await open(tester, beijing(2026, 12, 30));
    expect(later.plan!.track!.path, song.path);
    expect((later.plan!.year, later.plan!.at, later.plan!.line), (2027, singing.at, '为你弹奏'));
    close(later);

    final missed = await open(tester, beijing(2027, 1, 1, 9));
    expect(missed.plan, isNull);
    expect(player.log, isEmpty, reason: '睡过去了就不补放');
    close(missed);
    final next = await open(tester, beijing(2027, 12, 28));
    expect(next.plan, isNull);
    close(next);
  });

  testWidgets('关了节日主题、服务器说没有推荐的视频，都不放', (tester) async {
    var enabled = false;
    final show = await open(tester, beijing(2026, 12, 31, 23, 58), enabled: () => enabled);
    show.choose(singing);
    await tester.pump(const Duration(seconds: 50));
    expect(player.log, isEmpty);
    enabled = true;
    show.refresh();
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.count('open'), 1);
    close(show);

    rig = FestivalRig(tester, beijing(2026, 12, 31, 23, 58))..video = null;
    clock = rig.clock();
    await clock.start();
    await tester.pump();
    player = SlowPlayer(rig.now);
    final hidden = MidnightShow(
      clock: clock,
      enabled: () => true,
      videoPlayer: (_) => player,
      songPlayer: (_) => player,
    )..choose(video);
    expect((hidden.at, hidden.startTime), (null, null));
    await tester.pump(const Duration(minutes: 3));
    expect(player.log, isEmpty);
    close(hidden);
  });

  group('自己选的歌', () {
    late FakeEngine engine;
    late PlayerController music;
    final queue = [socialTrack('2', '晴天', '周杰伦'), socialTrack('3', '稻香', '周杰伦')];

    Future<MidnightSongPlayer> openMusic() async {
      engine = FakeEngine();
      music = PlayerController(engine: engine, store: MemoryStore());
      await music.initialize();
      music.setFadePlayback(enabled: false);
      return MidnightSongPlayer(music, song);
    }

    testWidgets('插到正在放的后面，别的歌不动', (tester) async {
      final player = await openMusic();
      await music.play(queue, 0);
      expect(player.position, isNull);
      await player.open(const Duration(seconds: 5));
      expect(music.queue.map((track) => track.title), ['晴天', '夜曲', '稻香']);
      expect((music.queueIndex, engine.position, engine.playing), (1, const Duration(seconds: 5), true));
      expect(player.position, isNull, reason: '还没往前走，不算出声');
      engine
        ..position = const Duration(milliseconds: 5200)
        ..emit();
      expect(player.position, isNotNull);
      expect((player.failed, player.abandoned), (false, false));

      await player.hold();
      expect(engine.playing, isFalse);
      await player.go();
      expect(engine.playing, isTrue);
      await music.play(queue, 1);
      expect(player.abandoned, isTrue);
      music.dispose();
    });

    testWidgets('什么都没放时直接放；放不了时原来那首不受影响', (tester) async {
      var player = await openMusic();
      await player.open(Duration.zero);
      expect(music.queue.map((track) => track.title), ['夜曲']);
      music.dispose();

      player = await openMusic();
      await music.play(queue, 0);
      engine.failOpen = true;
      await player.open(Duration.zero);
      expect((player.failed, player.abandoned), (true, false));
      expect(music.current!.title, '晴天');
      expect(music.error, isNull, reason: '由踩点跨年说一次就够了');
      music.dispose();
    });
  });

  group('推荐的视频', () {
    late FakeVideoPlayer core;
    late _SearchClient client;
    late VideoHub hub;
    final content = GlobalKey<NavigatorState>();

    Future<MidnightVideoPlayer> openHub(WidgetTester tester) async {
      core = FakeVideoPlayer();
      client = _SearchClient();
      hub = await fakeHub(player: core, client: client, nextPlayer: () => core = FakeVideoPlayer());
      await tester.pumpWidget(
        MaterialApp(
          home: HubHost(
            hub: hub,
            child: Navigator(
              key: content,
              onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const Scaffold()),
            ),
          ),
        ),
      );
      return MidnightVideoPlayer(hub, () => content.currentState, MidnightVideo.builtIn);
    }

    Future<void> settle(WidgetTester tester) async {
      for (var index = 0; index < 20; index++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('在软件自己的视频页里从头放，看过一半的也从头', (tester) async {
      final player = await openHub(tester);
      hub.store!.savePosition(MidnightVideo.builtIn.bvid, 90000);
      hub.store!.updateSettings(hub.store!.settings.copyWith(rate: 1.25));
      expect(player.rate, 1.25);
      await player.open(Duration.zero);
      await settle(tester);
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect(client.detailCalls, contains(MidnightVideo.builtIn.bvid));
      expect(core.sources.last.start ?? Duration.zero, Duration.zero);
      core.emit(duration: const Duration(minutes: 4), position: const Duration(milliseconds: 200));
      await settle(tester);
      expect(player.position, isNotNull);
      await player.hold();
      await settle(tester);
      expect((core.isPlaying, player.position), (false, null));
      await player.go();
      await settle(tester);
      expect(core.isPlaying, isTrue);

      // 还留着的同一个视频，地址可能过期了，重新打开
      final asked = client.detailCalls.length;
      await player.open(Duration.zero);
      await settle(tester);
      expect(client.detailCalls.length, greaterThan(asked));
      expect(core.sources.last.start ?? Duration.zero, Duration.zero);
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect(player.abandoned, isFalse);

      hub.openVideo(content.currentContext!, sampleVideo);
      await settle(tester);
      expect(player.abandoned, isTrue, reason: '自己去看别的了');
    });

    testWidgets('视频没了就搜一个同名的', (tester) async {
      final player = await openHub(tester);
      client.found = [
        const BiliVideo(bvid: 'BV1other', aid: 5, title: '恭喜发财 翻唱', cover: '', upName: '', durationSec: 200),
        const BiliVideo(bvid: 'BV1long', aid: 6, title: '刘德华《恭喜发财》循环一小时', cover: '', upName: '', durationSec: 3600),
        const BiliVideo(bvid: 'BV1same', aid: 7, title: '刘德华《恭喜发财》4K', cover: '', upName: '', durationSec: 215),
      ];
      expect(await player.rescue(), isTrue);
      await settle(tester);
      expect(client.words, ['刘德华 恭喜发财']);
      expect(hub.session!.video!.bvid, 'BV1same');
      client.found = const [];
      expect(await player.rescue(), isFalse);
    });
  });
}

class _SearchClient extends FakeBiliClient {
  final words = <String>[];
  List<BiliVideo> found = const [];

  @override
  Future<BiliDetail> detail(String bvid) async {
    detailCalls.add(bvid);
    return detailOf(
      video: BiliVideo(bvid: bvid, aid: 1, title: '视频 $bvid', cover: '', upName: '', durationSec: 240),
    );
  }

  @override
  Future<List<BiliVideo>> search(String keyword, {int page = 1, String order = 'totalrank', int duration = 0}) async {
    words.add(keyword);
    return found;
  }
}
