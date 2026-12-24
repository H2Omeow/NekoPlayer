import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';
import 'package:nekoplayer_desktop/ui/festival/festival_host.dart';
import 'package:nekoplayer_desktop/ui/library/home_page.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';

import 'cloud_fakes.dart';
import 'fakes.dart';
import 'festival_fakes.dart';
import 'social_fakes.dart';
import 'video_fakes.dart';

/// 和外壳一样的骨架：主页在内容区的导航里，元旦的活动包在最外面。
class FestivalStage {
  FestivalStage(this.tester, {this.brightness = Brightness.dark, this.frame});

  final WidgetTester tester;
  final Brightness brightness;

  /// 截图时包住整个界面的那一层。
  final Widget Function(Widget app)? frame;

  final content = GlobalKey<NavigatorState>();
  final profiles = <String>[];
  int logins = 0;
  Future<CloudState> Function() cards = () async => (FakeCloudClient()..gifts = const {'five', 'week'}).current;

  late FestivalRig time;
  late AppearanceController appearance;
  late SocialRig social;
  late FakeVideoPlayer core;
  late FakeBiliClient client;
  late VideoHub hub;

  FakeEngine get engine => social.player.engine as FakeEngine;
  FestivalHostState get host => tester.state(find.byType(FestivalHost));

  /// [frames] 是账号里已经有的头像框。
  Future<void> open(
    DateTime start, {
    bool signedIn = true,
    List<String> frames = const [],
    MidnightVideo? video = MidnightVideo.builtIn,
    List<Track> playing = const [],
    Size size = const Size(1100, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    time = FestivalRig(tester, start)..video = video;
    appearance = AppearanceController(festival: time.clock())..readable = false;
    await appearance.festival.start();
    social = await SocialRig.create();
    if (frames.isNotEmpty) {
      social.site.prefs = {...social.site.prefs, 'frame': frames.first, 'frames': frames};
    }
    if (playing.isNotEmpty) await social.player.play(playing, 0);
    if (signedIn) social.social.start('me');
    core = FakeVideoPlayer();
    client = FakeBiliClient()
      ..details[MidnightVideo.builtIn.bvid] = detailOf(
        video: BiliVideo(
          bvid: MidnightVideo.builtIn.bvid,
          aid: 9,
          title: '刘德华《恭喜发财》',
          cover: '',
          upName: '华仔音乐',
          durationSec: 215,
        ),
      );
    // 和真的一样，每次重新打开视频都是新的播放器
    hub = await fakeHub(player: core, client: client, nextPlayer: () => core = FakeVideoPlayer());
    final app = MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: nekoTheme(brightness: brightness, festive: true),
      builder: (context, child) => AppearanceScope(controller: appearance, child: child!),
      home: HubHost(
        hub: hub,
        child: FestivalHost(
          player: social.player,
          social: social.social,
          accounts: social.accounts,
          videoHub: hub,
          navigator: content,
          onLogin: () => logins++,
          onOpenProfile: profiles.add,
          loadCards: () => cards(),
          child: Scaffold(
            body: Navigator(
              key: content,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: HomePage(
                    player: social.player,
                    onOpenPlayer: () {},
                    onOpenPlaylist: (_) {},
                    onCreatePlaylist: () {},
                    onDiscover: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(frame?.call(app) ?? app);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    social.dispose();
    appearance.dispose();
    await tester.pump();
  }

  /// 走到当地的 [target]，多走一点点，让整秒的那次刷新落下来。
  Future<void> until(DateTime target) async {
    await tester.pump(target.difference(appearance.festival.local) + const Duration(milliseconds: 30));
    await tester.pump();
  }

  Future<void> settle() async {
    for (var index = 0; index < 12; index++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}
