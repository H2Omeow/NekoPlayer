// 截图：桌面歌词外观、频谱、统计。和 ui_preview_test.dart 一样只在设了 NEKO_UI_PREVIEW_DIR 时跑。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/desktop_integration.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/overlay/overlay_style.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/recognize/recognize_controller.dart';
import 'package:nekoplayer_desktop/recognize/song_recognizer.dart';
import 'package:nekoplayer_desktop/recognize/sound_recorder.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_analyzer.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_motion.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_settings.dart';
import 'package:nekoplayer_desktop/stats/stats_data.dart';
import 'package:nekoplayer_desktop/stats/stats_report.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/now_playing/now_playing_page.dart';
import 'package:nekoplayer_desktop/ui/now_playing/spectrum_ring.dart';
import 'package:nekoplayer_desktop/ui/overlay_style_page.dart';
import 'package:nekoplayer_desktop/ui/recognize_page.dart';
import 'package:nekoplayer_desktop/ui/spectrum_settings_page.dart';
import 'package:nekoplayer_desktop/ui/stats/stats_image.dart';
import 'package:nekoplayer_desktop/ui/stats/stats_page.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';

final String? _output = Platform.environment['NEKO_UI_PREVIEW_DIR'];

Future<void> _font(String family, String path) async {
  final bytes = await File(path).readAsBytes();
  await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('preview-root')));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('${_output!}/$name.png').writeAsBytes(data!.buffer.asUint8List());
  });
}

/// 几个月的假记录。
StatsData _records() {
  final data = StatsData();
  final random = Random(3);
  final items = [
    for (final (index, name) in ['晴天', '海与你', 'Blue in Green', '星月夜', '群青', '夜航星', '起风了', 'Take Five', '富士山下', '春日影', 'Lemon', '山丘'].indexed)
      StatItem(
        key: 'm:$index',
        name: name,
        artist: ['周杰伦', '马頔', 'Miles Davis', 'YOASOBI', '陈奕迅'][index % 5],
        album: index % 3 == 0 ? '' : '专辑 ${index % 4 + 1}',
        source: ['netease', 'kugou', 'local'][index % 3],
      ),
    for (var i = 0; i < 12; i++) StatItem(key: 'v:BV$i', name: '第 $i 期：把旧电脑改成家里的影音中心', artist: 'UP 主 ${i % 4}', source: 'bilibili'),
  ];
  for (final item in items) {
    data.items[item.key] = item;
  }
  for (var day = 20260920; day <= 20261218; day = StatDates.plus(day, 1)) {
    if (random.nextInt(8) > 0) {
      for (var n = 4 + random.nextInt(14); n > 0; n--) {
        final done = random.nextInt(10) < 7;
        data.day(day).add(items[random.nextInt(12) * random.nextInt(100) ~/ 100].key, (18 + random.nextInt(9)) % 24, done ? 200 + random.nextInt(90) : 40, 1, done ? 1 : 0);
      }
    }
    if (random.nextInt(3) == 0) data.day(day).add(items[12 + random.nextInt(12)].key, 12 + random.nextInt(12), 300 + random.nextInt(2400), 1, 1);
  }
  return data;
}

/// 像一首歌的样子：鼓、贝斯、和弦和高音的沙沙声。
int _music(double t) {
  var value = .45 * sin(2 * pi * 58 * t) * exp(-(t % .5) * 9) + .22 * sin(2 * pi * 110 * t);
  for (final (index, hertz) in const [220.0, 277.0, 330.0, 554.0, 880.0, 1320.0, 2210.0, 3100.0, 4700.0, 7300.0].indexed) {
    value += .11 / (1 + index * .35) * sin(2 * pi * hertz * t) * (.6 + .4 * sin(t * (3 + index)));
  }
  return (value * 24000).round().clamp(-32768, 32767);
}

/// 一直有声音的录音。
class _Loud implements SoundRecorder {
  int _at = 0;
  @override
  Int16List? read() => Int16List.fromList([for (var i = 0; i < 1600; i++) _music(_at++ / 16000)]);
  @override
  Future<void> close() async {}
}

void main() {
  if (_output == null) return;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Directory(_output!).createSync(recursive: true);
    await _font('packages/shared_assets/Neko CJK', '../shared_assets/assets/fonts/NotoSansCJKsc-Regular.otf');
    final fonts = '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    await _font('MaterialIcons', '$fonts/MaterialIcons-Regular.otf');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      await _font('Roboto', '$fonts/Roboto-$weight.ttf');
    }
  });

  Future<void> show(WidgetTester tester, Widget page, {required bool dark, required Size size, bool settle = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: nekoTheme(brightness: dark ? Brightness.dark : Brightness.light),
          // 日期的写法是跟着这些一起装上的
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: page,
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  for (final (suffix, dark, size, kind, span) in [
    ('month-dark-1200', true, const Size(1200, 1500), StatKind.music, StatSpan.month),
    ('year-light-1200', false, const Size(1200, 1500), StatKind.music, StatSpan.year),
    ('week-light-420', false, const Size(420, 2100), StatKind.music, StatSpan.week),
    ('video-dark-420', true, const Size(420, 2100), StatKind.video, StatSpan.month),
    ('empty-dark-1000', true, const Size(1000, 700), StatKind.music, StatSpan.week),
  ]) {
    testWidgets('stats $suffix', (tester) async {
      final data = suffix.startsWith('empty') ? StatsData() : _records();
      final report = statsReport(data, kind, StatRange.of(span, 0, 20261218), 20261218);
      await show(
        tester,
        Scaffold(
          body: StatsView(
            report: report,
            today: 20261218,
            kind: kind,
            span: span,
            canGoBack: true,
            origin: (since: DateTime(2026, 9, 20), songsBefore: 187, videosBefore: 23, recording: true),
            onKind: (_) {},
            onSpan: (_) {},
            onShift: (_) {},
            onOpen: (_, _) {},
            onRecording: (_) {},
            onClear: () {},
            onShare: () {},
          ),
        ),
        dark: dark,
        size: size,
      );
      await _capture(tester, 'stats-$suffix');
    });
  }

  testWidgets('stats image', (tester) async {
    final report = statsReport(_records(), StatKind.music, StatRange.of(StatSpan.month, 0, 20261218), 20261218);
    await tester.runAsync(() async {
      final image = await statsImage(report, 20261218, font: 'Roboto', fallback: const ['packages/shared_assets/Neko CJK']);
      await File('${_output!}/stats-share.png').writeAsBytes(image);
    });
  });

  // 频谱：几种样式和颜色放在一起看
  for (final (suffix, dark, size) in [('dark-1000', true, const Size(1000, 860)), ('light-420', false, const Size(420, 900))]) {
    testWidgets('recognize $suffix', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final controller = RecognizeController(
        recognizer: SongRecognizer(send: (_, _, _) => Completer<(int, String)>().future),
        open: (_) async => _Loud(),
        read: () async => jsonEncode({
          'songs': [
            for (final (index, (title, artist)) in [('夜航星 (Live)', '不才'), ('海边的夏天', '椰子汽水乐队'), ('Lemon', '米津玄師')].indexed)
              {'title': title, 'artist': artist, 'artwork': '', 'at': now - 1000 * 3600 * 20 * index},
          ],
        }),
        write: (_) async {},
      );
      await controller.load();
      final page = RecognizePage(controller: controller, onPlay: (_) async => true, onSearch: (_) {});
      await show(tester, page, dark: dark, size: size);
      await _capture(tester, 'recognize-idle-$suffix');
      unawaited(controller.start());
      for (var tick = 0; tick < 70; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await _capture(tester, 'recognize-listening-$suffix');
      controller.stop();
      controller
        ..song = controller.history.first
        ..stage = RecognizeStage.found;
      await show(tester, page, dark: dark, size: size);
      await tester.pumpWidget(const SizedBox());
      await show(tester, page, dark: dark, size: size);
      await _capture(tester, 'recognize-found-$suffix');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 13));
      controller.dispose();
    });
  }

  testWidgets('spectrum styles', (tester) async {
    final bands = Float64List(spectrumBands);
    final analyzer = SpectrumAnalyzer(44100);
    SpectrumMotion at(double end) {
      final motion = SpectrumMotion();
      for (var frame = 0; frame < 40; frame++) {
        final last = ((end - (39 - frame) / 60) * 44100).round();
        analyzer.analyze(
          Int16List.fromList([for (var i = last - analyzer.size; i < last; i++) _music(i / 44100)]), //
          bands,
        );
        motion.step(bands, 1 / 60, .5);
      }
      return motion;
    }

    final looks = [
      for (final style in SpectrumStyle.values)
        for (final (theme, peaks) in [(SpectrumTheme.rose, false), (SpectrumTheme.aurora, true), (SpectrumTheme.gold, false)])
          SpectrumSettings(style: style, theme: theme, peaks: peaks, rotate: false),
    ];
    await show(
      tester,
      Scaffold(
        backgroundColor: const Color(0xFF16141C),
        body: GridView.count(
          crossAxisCount: 3,
          children: [
            for (final (index, look) in looks.indexed)
              Center(
                child: SizedBox.square(
                  dimension: 320,
                  child: CustomPaint(
                    painter: SpectrumPainter(motion: at(3.03 + index % 3 * .12), settings: look, colors: spectrumColors(look, null)),
                    child: const Center(child: CircleAvatar(radius: 115, backgroundColor: Color(0xFF3A3648))),
                  ),
                ),
              ),
          ],
        ),
      ),
      dark: true,
      size: const Size(1020, 1020),
    );
    await _capture(tester, 'spectrum-styles');
  });

  for (final (suffix, dark, size) in [
    ('dark-1440', true, const Size(1440, 900)),
    ('light-1000', false, const Size(1000, 760)),
    ('dark-420', true, const Size(420, 860)),
  ]) {
    testWidgets('spectrum player $suffix', (tester) async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      final player = PlayerController(engine: FakeEngine(), store: MemoryStore());
      // 读歌词要真的碰文件，放在测试的假时钟里永远等不到
      await tester.runAsync(() => player.play([const Track(path: '/a.mp3', title: '晚风吹到窗前', artist: '歌手')], 0));
      final appearance = AppearanceController();
      await show(
        tester,
        AppearanceScope(controller: appearance, child: FullPlayer(controller: player)),
        dark: dark, size: size, settle: false, //
      );
      for (var frame = 0; frame < 60; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await _capture(tester, 'spectrum-player-$suffix');
      await show(
        tester,
        AppearanceScope(controller: appearance, child: SpectrumSettingsPage(player: player)),
        dark: dark, size: size, settle: false, //
      );
      for (var frame = 0; frame < 60; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await _capture(tester, 'spectrum-settings-$suffix');
      await tester.pumpWidget(const SizedBox());
      appearance.dispose();
      player.dispose();
      await tester.pump(const Duration(seconds: 3));
    });
  }

  for (final (suffix, dark, size) in [
    ('dark-1440', true, const Size(1440, 900)),
    ('light-1000', false, const Size(1000, 760)),
    ('light-420', false, const Size(420, 860)),
  ]) {
    testWidgets('overlay $suffix', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('top.nekoh2o/desktop'),
        (call) async => call.method == 'initialize' ? {'lyrics': true, 'positioning': true} : null,
      );
      final player = PlayerController(engine: FakeEngine(), store: MemoryStore());
      final desktop = DesktopIntegration(player);
      await desktop.initialize();
      await show(tester, OverlayStylePage(integration: desktop), dark: dark, size: size);
      await _capture(tester, 'overlay-$suffix');
      desktop.configureOverlay(style: OverlayPreset.all[dark ? 3 : 2].style);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -420));
      await tester.pumpAndSettle();
      await _capture(tester, 'overlay-$suffix-more');
      await tester.tap(find.byType(InkWell).last, warnIfMissed: false);
      await tester.pumpAndSettle();
      desktop.dispose();
      player.dispose();
    });
  }
}
