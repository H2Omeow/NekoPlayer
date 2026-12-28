import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/overlay/overlay_painter.dart';
import 'package:nekoplayer_desktop/overlay/overlay_style.dart';
import 'package:nekoplayer_desktop/overlay/overlay_window.dart';

const words = [
  LyricWord('晚风', Duration(seconds: 1), Duration(seconds: 1)),
  LyricWord('吹到', Duration(seconds: 2), Duration(seconds: 1)),
  LyricWord('窗前', Duration(milliseconds: 3500), Duration(seconds: 1)),
];

OverlayPainter painter({
  OverlayStyle style = const OverlayStyle(),
  double size = 30,
  double width = 760,
  String line = '晚风吹到窗前',
  List<LyricWord> timing = words,
  bool twoLines = true,
  bool title = true,
  bool progress = true,
  bool controls = true,
}) => OverlayPainter(
  content: OverlayContent(
    title: '歌名 · 歌手',
    line: line,
    words: timing,
    second: '第二行',
    duration: const Duration(minutes: 3),
    twoLines: twoLines,
    showTitle: title,
    showProgress: progress,
    showControls: controls,
  ),
  style: style,
  fontSize: size,
  width: width,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('各种字号和开关下，几行字、进度条和按钮互不压住', () {
    for (final size in [18.0, 30.0, 47.0, 96.0]) {
      for (var flags = 0; flags < 16; flags++) {
        final layout = painter(
          size: size,
          twoLines: flags & 1 != 0,
          title: flags & 2 != 0,
          progress: flags & 4 != 0,
          controls: flags & 8 != 0,
        );
        final rows = [
          if (flags & 2 != 0) layout.titleRow,
          layout.lineRow,
          if (flags & 1 != 0) layout.secondRow,
          if (flags & 4 != 0) layout.progressRow,
          if (flags & 8 != 0) layout.buttons.first,
        ];
        var bottom = 0.0;
        for (final row in rows) {
          expect(row.top, greaterThanOrEqualTo(bottom));
          bottom = row.bottom;
        }
        expect(bottom, lessThan(layout.height));
        expect(layout.lineRow.height, greaterThanOrEqualTo(size * 1.33), reason: '微软雅黑一行约是字号的 1.32 倍');
        expect(layout.buttons, hasLength(flags & 8 != 0 ? 3 : 0));
      }
    }
  });

  test('变色的边界跟着每个字的时间走，停顿时不动', () {
    final layout = painter();
    double at(int ms) => layout.fillAt(Duration(milliseconds: ms));
    final start = at(0);
    expect(at(999), start);
    expect(at(1500), greaterThan(start));
    final gap = at(3000);
    expect(at(3400), gap, reason: '两个词之间的停顿');
    expect(at(4000), greaterThan(gap));
    expect(at(9000), layout.width, reason: '唱完了整行都亮');
    var last = 0.0;
    for (var ms = 0; ms < 5000; ms += 20) {
      expect(at(ms), greaterThanOrEqualTo(last));
      last = at(ms);
    }
    expect(painter(timing: const []).timed, isFalse);
  });

  test('对齐方式决定从哪里开始变色', () {
    double start(OverlayAlign align) => painter(style: OverlayStyle(align: align)).fillAt(Duration.zero);
    expect(start(OverlayAlign.left), lessThan(start(OverlayAlign.center)));
    expect(start(OverlayAlign.center), lessThan(start(OverlayAlign.right)));
  });

  test('外观能存能读，坏掉的项用默认值', () {
    for (final preset in OverlayPreset.all) {
      expect(OverlayStyle.fromJson(preset.style.toJson()), preset.style);
    }
    const custom = OverlayStyle(
      preset: '', sungEnd: Color(0xFF00FF00), weight: 400, font: OverlayFont.kai, align: OverlayAlign.right, width: 900, //
    );
    expect(OverlayStyle.fromJson(custom.toJson()), custom);
    final repaired = OverlayStyle.fromJson({
      'sung': '红色', 'strokeWidth': 999, 'radius': double.nan, 'weight': 5000, 'font': 'x', 'align': 3, 'width': 1, //
    });
    expect(repaired.sung, const OverlayStyle().sung);
    expect(repaired.strokeWidth, OverlayStyle.maxStroke);
    expect(repaired.radius, const OverlayStyle().radius);
    expect(repaired.weight, 900);
    expect(repaired.font, OverlayFont.app);
    expect(repaired.width, OverlayStyle.minWidth);
    expect(OverlayStyle.fromJson('坏的'), const OverlayStyle());
  });

  test('换配色不动字体、粗细、对齐和宽度', () {
    const mine = OverlayStyle(weight: 400, font: OverlayFont.serif, align: OverlayAlign.left, width: 1000);
    final changed = mine.withPreset(OverlayPreset.all[3]);
    expect(changed.sung, OverlayPreset.all[3].style.sung);
    expect(changed.preset, 'neon');
    expect((changed.weight, changed.font, changed.align, changed.width), (400, OverlayFont.serif, OverlayAlign.left, 1000));
  });

  group('窗口', () {
    const channel = MethodChannel('test/overlay');
    late List<MethodCall> calls;
    late double scale;
    late OverlayStyle style;
    late Duration position;
    late bool playing;
    late List<LyricWord> timing;
    late OverlayWindow window;
    late double offered;
    setUp(() {
      calls = [];
      scale = 1;
      style = const OverlayStyle();
      position = Duration.zero;
      playing = false;
      timing = words;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'overlayMetrics' || call.method == 'overlayFrame' ? {'scale': scale, 'width': 1200} : null;
      });
      window = OverlayWindow(
        channel: channel,
        position: () => position,
        painter: (width) {
          offered = width;
          return OverlayPainter(
            content: OverlayContent(
              line: '晚风吹到窗前',
              words: timing,
              playing: playing,
              position: position,
              duration: const Duration(minutes: 1),
            ),
            style: style,
            fontSize: 30,
            width: 400,
          );
        },
      );
    });
    tearDown(() => window.dispose());

    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));
    List<String> methods() => [for (final call in calls) call.method];

    test('只在有变化时画，收起后不画', () async {
      window.refresh();
      await settle();
      expect(calls, isEmpty);
      window.show(true);
      await settle();
      expect(methods(), ['overlayMetrics', 'overlayFrame']);
      final frame = calls.last.arguments as Map;
      expect((frame['pixels'] as Uint8List).length, (frame['width'] as int) * (frame['height'] as int) * 4);
      expect((frame['sung'] as Uint8List).length, (frame['width'] as int) * (frame['sungHeight'] as int) * 4);
      expect(frame['buttons'], hasLength(12));
      expect(offered, 1200);

      calls.clear();
      window.refresh();
      await settle();
      expect(calls, isEmpty, reason: '没有变化');
      position = const Duration(seconds: 1);
      window.refresh();
      await settle();
      expect(methods(), ['overlayPatch'], reason: '进度走了只补进度条');
      expect((calls.single.arguments['pixels'] as Uint8List).length, 400 * (calls.single.arguments['height'] as int) * 4);

      calls.clear();
      style = OverlayPreset.all[2].style;
      window.refresh();
      await settle();
      expect(methods(), ['overlayFrame']);

      calls.clear();
      window.show(false);
      style = const OverlayStyle();
      window.refresh();
      await settle();
      expect(calls, isEmpty);
    });

    test('放着的时候一点点变色，暂停就停下', () async {
      playing = true;
      position = const Duration(milliseconds: 1100);
      window.show(true);
      await settle();
      calls.clear();
      position = const Duration(milliseconds: 1600);
      await settle();
      expect(methods(), ['overlayFill'], reason: '位置没再变就不重复说');
      playing = false;
      window.refresh();
      await settle();
      calls.clear();
      position = const Duration(milliseconds: 2500);
      await settle();
      expect(calls, isEmpty);
    });

    test('没有逐字时间就没有变色的图', () async {
      timing = const [];
      playing = true;
      window.show(true);
      await settle();
      expect(calls.last.arguments['sung'], isNull);
      expect(methods(), ['overlayMetrics', 'overlayFrame']);
    });

    test('换到缩放更大的显示器后重新画清楚', () async {
      window.show(true);
      await settle();
      calls.clear();
      scale = 2;
      window.rescaled({'scale': 2, 'width': 2400});
      await settle();
      expect(methods(), ['overlayFrame']);
      expect(calls.single.arguments['width'], 800);
      expect(offered, 1200);
      if (Platform.environment['NEKO_OVERLAY_DUMP'] case final path?) {
        final frame = calls.single.arguments as Map;
        await File('$path/base.rgba').writeAsBytes(frame['pixels'] as Uint8List);
        await File('$path/sung.rgba').writeAsBytes(frame['sung'] as Uint8List);
        await File('$path/args').writeAsString('${frame['width']} ${frame['height']} ${frame['sungTop']} ${frame['sungHeight']}');
      }
    });
  });
}
