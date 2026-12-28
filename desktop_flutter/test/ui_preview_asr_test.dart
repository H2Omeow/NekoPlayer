// 截图：扩展功能页、生成歌词和字幕。只在设了 NEKO_UI_PREVIEW_DIR 时跑：
//   NEKO_UI_PREVIEW_DIR=目录 tools/check.sh desk test/ui_preview_asr_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/asr/asr_models.dart';
import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart' show SubtitleCue;
import 'package:nekoplayer_desktop/extensions/app_extension.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/extensions_page.dart';
import 'package:nekoplayer_desktop/ui/lyric_request.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/now_playing/now_playing_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/video/bili_music.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'asr_fakes.dart';
import 'fakes.dart';
import 'video_fakes.dart';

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

  for (final (suffix, dark, size) in [
    ('dark-1280', true, const Size(1280, 800)),
    ('light-1280', false, const Size(1280, 800)),
    ('dark-420', true, const Size(420, 860)),
    ('light-420', false, const Size(420, 860)),
  ]) {
    Future<void> shoot(WidgetTester tester, String name) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      await _capture(tester, '$name-$suffix');
    }

    AsrModels models(Map<AsrModel, ExtensionStage> stages) => AsrModels({
      for (final model in AsrModel.values)
        model: FakeExtension(stages[model] ?? ExtensionStage.absent, model: model, done: .42, why: ExtensionFailure.network),
    });

    testWidgets('asr extensions $suffix', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await show(tester, ExtensionsPage(models: models(const {})), dark: dark, size: size, settle: false);
      await shoot(tester, 'asr-extension');
      final tall = Size(size.width, 1500);
      for (final (name, stages) in [
        ('ready', {AsrModel.sense: ExtensionStage.installed, AsrModel.nano: ExtensionStage.installed}),
        ('busy', {AsrModel.sense: ExtensionStage.downloading, AsrModel.nano: ExtensionStage.paused, AsrModel.qwen: ExtensionStage.failed}),
      ]) {
        await show(tester, ExtensionsPage(models: models(stages)), dark: dark, size: tall, settle: false);
        await shoot(tester, 'asr-extension-$name');
      }
      final old = AsrModels({AsrModel.sense: FakeExtension(ExtensionStage.unsupported, supported: false)});
      await show(tester, ExtensionsPage(models: old), dark: dark, size: size, settle: false);
      await shoot(tester, 'asr-extension-unsupported');
    });

    testWidgets('asr lyrics $suffix', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = MemoryGeneratedLyrics();
      final maker = FakeMaker(FakeExtension(ExtensionStage.installed), store: store);
      addTearDown(maker.dispose);
      final player = PlayerController(engine: FakeEngine(), store: MemoryStore(), generatedLyrics: store);
      final folder = Directory.systemTemp.createTempSync('neko-asr-preview');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/海边的夏天.flac')..writeAsBytesSync([0]);
      final track = Track(path: file.path, title: '海边的夏天', artist: '椰子汽水乐队');
      await tester.runAsync(() async {
        await player.play([track], 0);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await show(tester, FullPlayer(controller: player), dark: dark, size: size, settle: false);
      if (find.text('歌词').evaluate().isNotEmpty) await tester.tap(find.text('歌词').first);
      await shoot(tester, 'asr-lyrics-empty');
      maker.request(LyricJob(track));
      await tester.pump();
      await tester.pump();
      maker.progress(track.path, .36);
      await shoot(tester, 'asr-lyrics-running');
      maker.answer.complete(const [SubtitleCue(0, 4, '海风吹过旧码头'), SubtitleCue(4, 8, '你说夏天还没走'), SubtitleCue(9, 14, '汽水瓶里装满星星')]);
      await tester.pump();
      await tester.runAsync(() => player.refreshLyrics(track.path));
      await shoot(tester, 'asr-lyrics-done');
      if (find.text('调歌词').evaluate().isNotEmpty) await tester.tap(find.text('调歌词').last);
      await shoot(tester, 'asr-lyrics-tuning');
      // 弹窗
      final context = tester.element(find.byType(FullPlayer));
      unawaited(askToDownload(context, FakeExtension(ExtensionStage.absent), video: false));
      await shoot(tester, 'asr-ask');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      player.dispose();
    });

    testWidgets('asr video $suffix', (tester) async {
      SharedPreferences.setMockInitialValues({});
      useAccount(guest);
      final maker = FakeMaker(FakeExtension(ExtensionStage.installed));
      addTearDown(maker.dispose);
      final client = FakeBiliClient();
      client.routes['/x/v2/dm/view'] = (_) => {'code': 0, 'data': <String, Object>{}};
      final video = FakeVideoPlayer();
      final hub = await fakeHub(player: video, client: client);
      unawaited(hub.session!.open(sampleVideo));
      final wide = size.width < 600 ? const Size(620, 800) : size;
      await show(tester, HubHost(hub: hub, child: VideoPlayerPage(hub: hub)), dark: dark, size: wide, settle: false);
      await tester.pump();
      video.emit(duration: const Duration(seconds: 200), position: const Duration(seconds: 20));
      await tester.pump(const Duration(milliseconds: 300));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byIcon(Icons.closed_caption_off_outlined)));
      await shoot(tester, 'asr-video-menu');
      final key = biliTrack(sampleVideo).online!.key;
      maker.request(LyricJob(hub.session!.asTrack!, video: true));
      await tester.pump();
      await tester.pump();
      maker.progress(key, .36);
      await shoot(tester, 'asr-video-running');
      maker.answer.complete(const [SubtitleCue(0, 4, '大家好'), SubtitleCue(18, 24, '今天我们把旧电脑改成家里的影音中心')]);
      await shoot(tester, 'asr-video-done');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
    });
  }
}
