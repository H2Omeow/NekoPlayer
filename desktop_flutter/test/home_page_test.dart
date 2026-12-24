import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/festival/countdown_card.dart';
import 'package:nekoplayer_desktop/ui/festival/festival_ticker.dart';
import 'package:nekoplayer_desktop/ui/festival/lantern.dart';
import 'package:nekoplayer_desktop/ui/library/home_page.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/widgets/page_layout.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';
import 'festival_fakes.dart';
import 'social_fakes.dart';

void main() {
  late FakeEngine engine;
  late PlayerController player;
  final navigator = GlobalKey<NavigatorState>();

  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  // 要在用例里面建：在外面建的，里面等不到它
  Future<void> openPlayer() async {
    engine = FakeEngine();
    player = PlayerController(engine: engine, store: MemoryStore());
    await player.initialize();
    player.setFadePlayback(enabled: false);
  }

  Future<void> show(WidgetTester tester, {AppearanceController? appearance, Size size = const Size(1100, 900)}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = MaterialApp(
      navigatorKey: navigator,
      theme: nekoTheme(festive: appearance?.festive ?? false),
      builder: (context, child) =>
          appearance == null ? child! : AppearanceScope(controller: appearance, child: child!),
      home: Scaffold(
        body: HomePage(
          player: player,
          onOpenPlayer: () {},
          onOpenPlaylist: (_) {},
          onCreatePlaylist: () {},
          onDiscover: () {},
        ),
      ),
    );
    return tester.pumpWidget(app);
  }

  Future<AppearanceController> festival(WidgetTester tester, FestivalRig rig) async {
    await openPlayer();
    final appearance = AppearanceController(festival: rig.clock())..readable = false;
    await appearance.festival.start();
    await tester.pump();
    return appearance;
  }

  Future<void> close(WidgetTester tester, AppearanceController appearance) async {
    await tester.pumpWidget(const SizedBox());
    appearance.dispose();
    player.dispose();
  }

  String digits(WidgetTester tester) => tester.widget<SteadyDigits>(find.byType(SteadyDigits).first).text;

  testWidgets('放歌时进度走动不重建主页，暂停和换歌才重建', (tester) async {
    await openPlayer();
    final tracks = [socialTrack('1', '夜曲', '周杰伦'), socialTrack('2', '晴天', '周杰伦')];
    await player.play(tracks, 0);
    await show(tester);
    await tester.pump();
    expect(find.text('正在播放'), findsOneWidget);

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (_, _) => rebuilt++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    for (var tick = 1; tick <= 20; tick++) {
      engine.position = Duration(milliseconds: 50 * tick);
      engine.emit();
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(rebuilt, 0);

    await player.pause();
    await tester.pump();
    expect(rebuilt, greaterThan(0));
    expect(find.text('继续播放'), findsOneWidget);
    await player.play(tracks, 1);
    await tester.pump();
    expect(find.text('晴天'), findsWidgets);
    debugOnRebuildDirtyWidget = null;
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets('平时没有倒计时；没有外观设置的界面也照常', (tester) async {
    await openPlayer();
    await show(tester);
    expect(find.byType(CountdownCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    final appearance = await festival(tester, FestivalRig(tester, beijing(2027, 6, 1)));
    await show(tester, appearance: appearance);
    expect(find.byType(CountdownCard), findsNothing);
    expect(find.byType(Lantern), findsNothing);
    await close(tester, appearance);
  });

  testWidgets('每秒走一下，最后一分钟只数秒，到点变成新年快乐', (tester) async {
    final rig = FestivalRig(tester, beijing(2026, 12, 28, 19, 54, 54));
    final appearance = await festival(tester, rig);
    await show(tester, appearance: appearance);
    expect(find.text('距离 2027 年还有'), findsOneWidget);
    expect(find.text('网络时间 · UTC+8'), findsOneWidget);
    expect(digits(tester), '3 天 04:05:06');

    final rebuilt = <Type>{};
    debugOnRebuildDirtyWidget = (element, _) => rebuilt.add(element.widget.runtimeType);
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.pump(const Duration(milliseconds: 1010));
    debugOnRebuildDirtyWidget = null;
    expect(digits(tester), '3 天 04:05:05');
    expect(rebuilt, contains(FestivalTicker));
    expect(rebuilt.intersection({CountdownCard, Lantern, MediaCard, PageHeader}), isEmpty, reason: '只重画数字那一小块');

    await tester.pump(const Duration(days: 3, hours: 4, minutes: 5));
    await tester.pump();
    expect(digits(tester), '5');
    expect(find.text('一起数'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5, milliseconds: 50));
    await tester.pump();
    expect(find.text('2027 年，新年快乐'), findsOneWidget);
    expect(find.text('新年好'), findsOneWidget);
    expect(find.text('新一年的第一首歌，想听什么？'), findsOneWidget);

    await tester.pump(const Duration(days: 3));
    await tester.pump();
    expect(find.byType(CountdownCard), findsNothing);
    await close(tester, appearance);
  });

  testWidgets('页面被盖住、窗口收起时停下，回来马上对上', (tester) async {
    final appearance = await festival(tester, FestivalRig(tester, beijing(2026, 12, 30, 12)));
    await show(tester, appearance: appearance);
    showWindow(tester);
    await tester.pump();
    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (_, _) => rebuilt++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    hideWindow(tester);
    await tester.pump(const Duration(seconds: 30));
    showWindow(tester);
    await tester.pump();
    expect(digits(tester), '1 天 11:59:30');

    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('别的页'))));
    await tester.pumpAndSettle();
    rebuilt = 0;
    await tester.pump(const Duration(seconds: 30));
    expect(rebuilt, 0);
    debugOnRebuildDirtyWidget = null;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(digits(tester), startsWith('1 天 11:58:5'));
    await close(tester, appearance);
  });

  testWidgets('点开卡片选时间来源和时区，马上生效', (tester) async {
    final rig = FestivalRig(tester, beijing(2026, 12, 31, 20))..ahead = const Duration(minutes: 1);
    final appearance = await festival(tester, rig);
    await show(tester, appearance: appearance);
    expect(digits(tester), '03:59:00');
    await tester.tap(find.byType(CountdownCard));
    await tester.pumpAndSettle();
    expect(find.text('跟随本机；本机时间不准时看网络位置'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '本机时间'));
    await tester.pumpAndSettle();
    expect(appearance.festival.source, FestivalSource.device);
    await tester.scrollUntilVisible(find.text('东京、首尔'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('东京、首尔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('本机时间 · UTC+9'), findsOneWidget);
    expect(digits(tester), startsWith('02:59:5'));
    await close(tester, appearance);
  });

  testWidgets('节日主题三选一：关了就没有倒计时，一直打开只管颜色', (tester) async {
    final appearance = await festival(tester, FestivalRig(tester, beijing(2026, 12, 30)));
    expect(appearance.festive, isTrue);
    await show(tester, appearance: appearance);
    expect(find.byType(CountdownCard), findsOneWidget);

    appearance.update(festivalMode: FestivalTheme.off);
    await tester.pump();
    expect(appearance.festive, isFalse);
    expect(find.byType(CountdownCard), findsNothing);
    expect(find.text('新年好'), findsNothing);

    appearance.update(festivalMode: FestivalTheme.on);
    await tester.pump(const Duration(days: 30));
    expect(appearance.festive, isTrue);
    await show(tester, appearance: appearance);
    await tester.pumpAndSettle();
    expect(find.byType(CountdownCard), findsNothing);
    expect(find.byType(Lantern), findsOneWidget, reason: '灯笼挂到标题旁边');
    await close(tester, appearance);
  });

  testWidgets('窄窗口和放大的文字都不溢出', (tester) async {
    final appearance = await festival(tester, FestivalRig(tester, beijing(2026, 12, 28, 12)));
    for (final size in const [Size(360, 640), Size(720, 700)]) {
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, appearance: appearance, size: size);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await close(tester, appearance);
  });
}
