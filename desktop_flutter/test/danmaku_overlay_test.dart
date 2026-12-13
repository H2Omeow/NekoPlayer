import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/video/danmaku_overlay.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';

Widget _overlay(List<BiliDanmaku> items, DanmakuSettings settings, Duration position) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 800,
          height: 450,
          child: DanmakuOverlay(
            items: items,
            settings: settings,
            position: position,
            duration: const Duration(minutes: 10),
          ),
        ),
      ),
    );

void main() {
  // 一条弹幕一秒，覆盖整部 10 分钟的视频，远多于以前按整片计的上限（density * 4 = 480）。
  final items = [
    for (var i = 0; i < 600; i++)
      BiliDanmaku(
        progressMs: i * 1000,
        mode: i % 10 == 0 ? 5 : 1,
        fontSize: 25,
        color: i.isEven ? 0xFFFFFF : 0xFF6699,
        content: '弹幕 $i',
      ),
  ];

  testWidgets('paints late in a long video, seeks back and forth, and can be turned off', (tester) async {
    const settings = DanmakuSettings();
    for (final seconds in [1, 5, 300, 590, 2, 590]) {
      await tester.pumpWidget(_overlay(items, settings, Duration(seconds: seconds)));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(_overlay(items, settings.copyWith(enabled: false), const Duration(seconds: 590)));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(_overlay(items, settings.copyWith(opacity: 0.5, strokeWidth: 0, shadow: false), const Duration(seconds: 591)));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tiny on-screen density still paints without errors', (tester) async {
    await tester.pumpWidget(_overlay(items, const DanmakuSettings().copyWith(density: 1), const Duration(seconds: 100)));
    expect(tester.takeException(), isNull);
  });
}
