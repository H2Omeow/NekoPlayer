import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/library/home_page.dart';
import 'package:nekoplayer_desktop/ui/neko_app.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/online_search_page.dart';
import 'package:nekoplayer_desktop/ui/shell/destinations.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';
import 'video_fakes.dart';

class ShellEngine extends FakeEngine {
  final asked = <String>[];
  String? trouble;

  @override
  String? get error => trouble;
  @override
  void clearError() {
    trouble = null;
    notifyListeners();
  }

  void fail(String reason) {
    trouble = reason;
    notifyListeners();
  }

  @override
  Future<void> next() async => asked.add('next');
  @override
  Future<void> previous() async => asked.add('previous');
}

late ShellEngine engine;
late PlayerController music;
late VideoHub hub;
late FakeVideoPlayer video;

Future<void> openApp(WidgetTester tester, {Size size = const Size(1280, 800)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  engine = ShellEngine();
  music = PlayerController(engine: engine, store: MemoryStore());
  await music.initialize();
  music.setFadePlayback(enabled: false);
  video = FakeVideoPlayer();
  hub = await fakeHub(player: video, music: music);
  await tester.pumpWidget(
    MaterialApp(
      theme: nekoTheme(),
      home: PlayerShell(controller: music, createVideoHub: (_) => hub),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> closeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  music.dispose();
}

Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> playSong() => music.play([
  Track.fromOnline(const OnlineSong(provider: MusicProvider.netease, id: '1', title: '夜曲', artist: '歌手')),
], 0);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('放不了的原因马上显示出来，点「知道了」就收起', (tester) async {
    await openApp(tester);
    engine.fail('连不上音源');
    await tester.pump();
    expect(find.text('连不上音源'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pump();
    expect(find.text('连不上音源'), findsNothing);

    engine.fail('连不上音源');
    await tester.pump();
    engine.clearError();
    await tester.pump();
    expect(find.text('连不上音源'), findsNothing, reason: '又能放了，原因自己消失');
    await closeApp(tester);
  });

  testWidgets('全屏播放页也显示放不了的原因', (tester) async {
    await openApp(tester);
    await playSong();
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜曲').first);
    await tester.pumpAndSettle();
    expect(find.byType(FullPlayer), findsOneWidget);
    engine.fail('连不上音源');
    await tester.pump();
    expect(find.descendant(of: find.byType(FullPlayer), matching: find.text('连不上音源')), findsOneWidget);
    await closeApp(tester);
  });

  testWidgets('跳过放不了的歌时说一声', (tester) async {
    await openApp(tester);
    engine.onNotice!('「夜曲」放不了，已换到下一首');
    await tester.pump();
    expect(find.text('「夜曲」放不了，已换到下一首'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await closeApp(tester);
  });

  testWidgets('Ctrl+方向键换歌；光标在输入框里时留给输入框；Ctrl+F 直接能打字', (tester) async {
    await openApp(tester);
    await playSong();
    await ctrl(tester, LogicalKeyboardKey.arrowRight);
    await ctrl(tester, LogicalKeyboardKey.arrowLeft);
    expect(engine.asked, ['next', 'previous']);

    await ctrl(tester, LogicalKeyboardKey.keyF);
    expect(find.byType(OnlineSearchPage), findsOneWidget);
    final field = find.descendant(of: find.byType(OnlineSearchPage), matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await tester.enterText(field, 'neko player');
    await ctrl(tester, LogicalKeyboardKey.arrowLeft);
    await ctrl(tester, LogicalKeyboardKey.space);
    expect(engine.asked, ['next', 'previous'], reason: '正在打字');
    expect(engine.playing, isTrue);
    expect(tester.widget<EditableText>(field).controller.selection.baseOffset, lessThan(11), reason: '光标动了');
    await closeApp(tester);
  });

  testWidgets('全屏播放页里的快捷键', (tester) async {
    await openApp(tester);
    await playSong();
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜曲').first);
    await tester.pumpAndSettle();
    await ctrl(tester, LogicalKeyboardKey.arrowRight);
    await ctrl(tester, LogicalKeyboardKey.arrowLeft);
    expect(engine.asked, ['next', 'previous']);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(engine.playing, isFalse);
    await ctrl(tester, LogicalKeyboardKey.space);
    expect(engine.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(FullPlayer), findsNothing);
    await closeApp(tester);
  });

  testWidgets('放着视频时快捷键控制视频；睡眠定时到了视频也停', (tester) async {
    await openApp(tester);
    await playSong();
    hub.openVideo(tester.element(find.byType(HomePage)), sampleVideo);
    await tester.pumpAndSettle();
    expect(video.isPlaying, isTrue);
    expect(hub.showVideo, isTrue);
    await ctrl(tester, LogicalKeyboardKey.space);
    expect(video.isPlaying, isFalse);
    expect(engine.playing, isFalse);
    await ctrl(tester, LogicalKeyboardKey.space);
    expect(video.isPlaying, isTrue);
    music.onSleep!();
    await tester.pump();
    expect(video.isPlaying, isFalse);
    await closeApp(tester);
  });

  testWidgets('没登录时公开歌单：提示登录，点了就去登录的地方', (tester) async {
    await openApp(tester);
    music.createPlaylist('夏夜');
    final shell = tester.state(find.byType(PlayerShell)) as dynamic;
    shell.navigate(Destination(Section.playlist, music.playlists.single.id));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('公开歌单'));
    await tester.pumpAndSettle();
    expect(find.text('登录后才能公开歌单。'), findsOneWidget);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect((shell.destination as Destination).section, Section.settings);
    await closeApp(tester);
  });
}
