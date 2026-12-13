import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_app.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/shell/sidebar.dart';
import 'package:nekoplayer_desktop/ui/video/video_fullscreen.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';

/// 代替播放页：只用来确认全屏切换时内容区里的页面状态没有被重建。
class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  tearDown(() => videoFullscreen.value = false);

  testWidgets(
    'video fullscreen hides the shell chrome and keeps the open page',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // 原生端：只接 setFullscreen，其他方法照旧当作未实现。没有模拟时，
      // 测试里等待真实平台通道的回复会一直卡住。
      const channel = MethodChannel('top.nekoh2o/desktop');
      final native = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'setFullscreen') throw MissingPluginException();
        native.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = PlayerController(
        engine: FakeEngine(),
        store: MemoryStore(),
      );
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: nekoTheme(),
          home: PlayerShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsOneWidget);
      expect(find.byType(PlayerBar), findsOneWidget);

      // 和播放页一样，推到内容区自己的导航栈里
      final content = tester
          .stateList<NavigatorState>(find.byType(Navigator))
          .last;
      content.push(MaterialPageRoute<void>(builder: (_) => const _Probe()));
      await tester.pumpAndSettle();
      final page = tester.state<_ProbeState>(find.byType(_Probe));

      await setVideoFullscreen(true);
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsNothing);
      expect(find.byType(PlayerBar), findsNothing);
      expect(
        identical(tester.state<_ProbeState>(find.byType(_Probe)), page),
        isTrue,
      );

      await setVideoFullscreen(false);
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsOneWidget);
      expect(find.byType(PlayerBar), findsOneWidget);
      expect(
        identical(tester.state<_ProbeState>(find.byType(_Probe)), page),
        isTrue,
      );
      expect(native, [true, false]);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
