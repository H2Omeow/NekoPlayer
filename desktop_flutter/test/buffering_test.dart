import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/playback/buffer_speed.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/shell/player_bar.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/video/bili_music.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';
import 'video_fakes.dart';

Track _online(MusicProvider provider) =>
    Track.fromOnline(OnlineSong(provider: provider, id: '1', hash: '1', title: '歌', artist: '歌手'));

void main() {
  test('速度用合适的单位', () {
    expect(bufferSpeedLabel(0), '0 KB/s');
    expect(bufferSpeedLabel(86 * 1024), '86 KB/s');
    expect(bufferSpeedLabel(1258291), '1.2 MB/s');
  });

  group('放歌', () {
    late FakeEngine engine;
    late PlayerController controller;

    Future<void> open(WidgetTester tester, MusicProvider provider) async {
      tester.view.physicalSize = const Size(1200, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      engine = FakeEngine();
      controller = PlayerController(engine: engine, store: MemoryStore());
      await controller.initialize();
      unawaited(controller.playFrom([_online(provider)], 0, const Duration(seconds: 30)));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      engine
        ..buffered = const Duration(seconds: 60)
        ..buffering = true
        ..bufferSpeed = 86 * 1024
        ..emit();
      await tester.pumpWidget(
        MaterialApp(
          theme: nekoTheme(),
          home: Scaffold(body: PlayerBar(controller: controller, onOpenPlayer: () {})),
        ),
      );
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    }

    testWidgets('先显示速度，卡久了才建议降低音质；选完马上从原位置重新取', (tester) async {
      await open(tester, MusicProvider.netease);
      expect(tester.widget<Slider>(find.byType(Slider).first).secondaryTrackValue, 60000);
      expect(find.textContaining('正在缓冲'), findsNothing, reason: '短暂的缓冲不打扰');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('正在缓冲 86 KB/s'), findsOneWidget);
      expect(find.text('降低音质'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('降低音质'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('标准'));
      await tester.pumpAndSettle();
      expect((controller.preferredQuality, engine.position), ('standard', const Duration(seconds: 30)));
      expect(controller.canLowerQuality, isFalse);
      engine
        ..buffering = false
        ..emit();
      await tester.pump();
      expect(find.textContaining('正在缓冲'), findsNothing);
      expect(find.text('歌手'), findsOneWidget);
      await close(tester);
    });

    testWidgets('B 站歌曲只显示速度，不给音质按钮', (tester) async {
      await open(tester, biliMusicProvider);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('正在缓冲 86 KB/s'), findsOneWidget);
      expect(find.text('降低音质'), findsNothing);
      await close(tester);
    });
  });

  testWidgets('视频卡住：转圈、提示，卡久了能直接打开清晰度；暂停时不提示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1344, 804);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = FakeVideoPlayer();
    final hub = await fakeHub(player: player, store: await VideoSettingsStore.open());
    hub.session!.open(sampleVideo).ignore();
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: HubHost(
          hub: hub,
          child: VideoPlayerPage(hub: hub),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    player.emit(duration: const Duration(seconds: 200), position: const Duration(seconds: 20), buffering: true);
    await tester.pump();
    await tester.pump();
    final session = hub.session!;
    expect((session.loading, session.playing, session.buffering, session.error), (false, true, true, null));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.textContaining('正在缓冲'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('网速较慢，降低画质'));
    await tester.pump();
    player.emit(buffering: false);
    await tester.pump();
    await tester.pump();
    expect(find.text('网速较慢，降低画质'), findsOneWidget, reason: '菜单开着时不能撤掉');
    expect(hub.session!.stalled, isFalse);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('正在缓冲'), findsNothing);
    player.emit(playing: false, buffering: true);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('正在缓冲'), findsNothing);
  });
}
