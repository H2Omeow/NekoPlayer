import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart' show SubtitleCue;
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_controls.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_player_api.dart';
import 'package:nekoplayer_desktop/video/bili_subtitles.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/extensions/app_extension.dart';

import 'asr_fakes.dart';
import 'video_fakes.dart';

Map<String, dynamic> _track(String language, String name, {int translated = 0}) => {
  'lan': language,
  'lan_doc': name,
  'ai_type': translated,
  'subtitle_url': '//aisubtitle.hdslb.com/bfs/$language',
};

Map<String, dynamic> _list(List<Map<String, dynamic>> tracks) => {
  'code': 0,
  'data': {
    'subtitle': {'subtitles': tracks},
  },
};

Map<String, dynamic> _file(String text) => {
  'body': [
    {'from': 10.0, 'to': 14.0, 'content': '$text一'},
    {'from': 18.0, 'to': 24.5, 'content': '$text二'},
  ],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('取字幕', () {
    late FakeBiliClient client;
    setUp(() {
      useAccount(guest);
      client = FakeBiliClient();
    });
    Future<List<BiliSubtitle>> ask() => biliSubtitles(client, bvid: 'BV1', aid: 1, cid: 2);

    test('人工的在前，其次自动生成，机器翻译最后，同类里中文在前', () async {
      client.routes['/x/v2/dm/view'] = (_) => _list([
        _track('ai-en', '英语（自动翻译）', translated: 1),
        _track('ai-zh', '中文（自动生成）'),
        _track('en-US', '英语'),
        _track('zh-Hans', '中文（简体）'),
        {'lan': 'zh-CN', 'lan_doc': '外站的', 'subtitle_url': 'https://example.com/x'},
      ]);
      expect([for (final track in await ask()) track.name], ['中文（简体）', '英语', '中文（自动生成）', '英语（自动翻译）']);
    });

    test('失败一次会再试；登录后还能换播放器接口', () async {
      var calls = 0;
      client.routes['/x/v2/dm/view'] = (_) =>
          ++calls == 1 ? throw const BiliException('网络不好') : _list([_track('ai-zh', '中文')]);
      expect(await ask(), hasLength(1));

      client.routes['/x/v2/dm/view'] = (_) => throw const BiliException('网络不好');
      await expectLater(ask(), throwsA(isA<BiliException>()));
      useAccount(member);
      client.routes['/x/player/wbi/v2'] = (_) => _list([_track('zh-Hans', '中文')]);
      expect(await ask(), hasLength(1));
      // 都说没有，就是没有；备用的那个失败不算取不到
      client.routes['/x/v2/dm/view'] = (_) => _list([]);
      client.routes['/x/player/wbi/v2'] = (_) => throw const BiliException('网络不好');
      expect(await ask(), isEmpty);
    });

    test('按语言挑，不分人工还是自动；没有那种语言就用最好的', () {
      const tracks = [
        BiliSubtitle(language: 'zh-Hans', name: '简', url: ''),
        BiliSubtitle(language: 'zh-Hant', name: '繁', url: ''),
        BiliSubtitle(language: 'ai-en', name: '英', url: ''),
      ];
      expect(pickSubtitle(tracks, 'en')?.name, '英');
      expect(pickSubtitle(tracks, 'zh-hant')?.name, '繁');
      expect(pickSubtitle(tracks, 'zh')?.name, '简');
      expect(pickSubtitle(tracks, 'ja')?.name, '简');
      expect(pickSubtitle(const [], 'zh'), isNull);
    });

    test('此刻该显示哪一句', () {
      const cues = [SubtitleCue(1, 3, '甲'), SubtitleCue(3, 4, '乙'), SubtitleCue(6, 8, '丙')];
      expect([for (final at in [0.5, 1.0, 2.9, 3.0, 5.0, 7.9, 8.0]) subtitleAt(cues, at)], ['', '甲', '甲', '乙', '', '丙', '']);
      expect(subtitleAt(const [], 1), '');
    });

    test('分段只认 UP 主自己分的，只有一段不算', () {
      Map<String, Object> point(int from, int to, String title, [int type = 2]) => {'type': type, 'from': from, 'to': to, 'content': title};
      final found = BiliPlayerApi.parseChapters([point(20, 77, '二'), point(0, 20, '一'), point(5, 6, '高能', 1), point(77, 90, '')]);
      expect([for (final chapter in found) (chapter.title, chapter.start.inSeconds)], [('一', 0), ('二', 20)]);
      expect(BiliPlayerApi.parseChapters([point(0, 20, '一')]), isEmpty);
      expect(BiliPlayerApi.parseChapters(null), isEmpty);
    });
  });

  group('播放器里', () {
    late FakeVideoPlayer player;
    late VideoSettingsStore store;
    late FakeBiliClient client;

    Future<VideoHub> open(WidgetTester tester, {Size size = const Size(1344, 804)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      player = FakeVideoPlayer();
      store = await VideoSettingsStore.open();
      final hub = await fakeHub(player: player, client: client, store: store);
      unawaited(hub.session!.open(sampleVideo));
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
      player.emit(duration: const Duration(seconds: 200), position: const Duration(seconds: 20));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return hub;
    }

    Future<void> hover(WidgetTester tester, Finder target) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(target));
      await tester.pump();
      await tester.pump();
    }

    setUp(() {
      useAccount(guest);
      client = FakeBiliClient();
      client.routes.addAll({
        '/x/v2/dm/view': (_) => _list([_track('ai-zh', '中文（自动生成）'), _track('ai-en', '英语（自动翻译）', translated: 1)]),
        '/bfs/ai-zh': (_) => _file('中文'),
        '/bfs/ai-en': (_) => _file('英文'),
        '/x/player/wbi/v2': (_) => {
          'data': {
            'view_points': [
              {'type': 2, 'from': 0, 'to': 15, 'content': '开场'},
              {'type': 2, 'from': 15, 'to': 100, 'content': '正片一个名字特别特别长的段落用来看看会不会把右边的按钮挤出去'},
              {'type': 2, 'from': 100, 'to': 200, 'content': '结尾'},
            ],
          },
        },
      });
    });

    testWidgets('默认不显示；选了语言就跟着进度走，下次打开还是这种语言', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('video-subtitle')), findsNothing);
      await hover(tester, find.byIcon(Icons.closed_caption_off_outlined));
      await tester.tap(find.text('英语（自动翻译）'));
      await tester.pump();
      await tester.pump();
      expect(find.text('英文二'), findsOneWidget);
      expect((store.settings.subtitles, store.settings.subtitleLanguage), (true, 'en'));
      player.emit(position: const Duration(seconds: 25));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('video-subtitle')), findsNothing);
      player.emit(position: const Duration(seconds: 11));
      await tester.pump();
      await tester.pump();
      expect(find.text('英文一'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      final again = await open(tester);
      expect(again.session!.subtitle?.name, '英语（自动翻译）');
      expect(find.text('英文二'), findsOneWidget);
    });

    testWidgets('保存字幕：没在显示就存最合适的那份', (tester) async {
      final folder = Directory.systemTemp.createTempSync('neko-srt-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final before = FileSelectorPlatform.instance;
      addTearDown(() => FileSelectorPlatform.instance = before);
      final picker = _Picker(folder.path);
      FileSelectorPlatform.instance = picker;
      await open(tester);
      await hover(tester, find.byIcon(Icons.closed_caption_off_outlined));
      await tester.tap(find.text('保存字幕'));
      final file = File('${folder.path}/out.srt');
      for (var step = 0; step < 400 && find.textContaining('字幕已保存').evaluate().isEmpty; step++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(picker.suggested, endsWith('.zh-CN.srt'));
      expect(file.readAsStringSync(), allOf(startsWith('1\n00:00:'), contains('中文一')));
      expect(find.text('字幕已保存：out.srt'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('没取到和没有字幕分得清，点一下重试', (tester) async {
      client.routes['/x/v2/dm/view'] = (_) => throw const BiliException('网络不好');
      final hub = await open(tester);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(hub.session!.subtitlesFailed, isTrue);
      client.routes['/x/v2/dm/view'] = (_) => _list([]);
      await hover(tester, find.byIcon(Icons.closed_caption_off_outlined));
      await tester.tap(find.text('没取到字幕，点击重试'));
      await tester.pump();
      await tester.pump();
      expect(hub.session!.subtitlesFailed, isFalse);
      expect(find.byIcon(Icons.closed_caption_off_outlined), findsNothing);
    });

    testWidgets('没有字幕时可以生成，做好就显示；下次打开直接能用', (tester) async {
      client.routes['/x/v2/dm/view'] = (_) => _list([]);
      final extension = FakeExtension(ExtensionStage.absent);
      final maker = FakeMaker(extension);
      addTearDown(maker.dispose);
      final hub = await open(tester);
      final key = lyricKey(hub.session!.asTrack!);
      await hover(tester, find.byIcon(Icons.closed_caption_off_outlined));
      await tester.tap(find.text('生成字幕'));
      await tester.pumpAndSettle();
      expect(find.text('生成字幕要先下载扩展'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '下载'));
      // 查剩余空间要真的读磁盘，界面走假时钟，两边交替推进
      for (var step = 0; step < 200 && extension.downloads == 0; step++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect((extension.downloads, maker.jobFor(key)?.running), (1, false));
      extension.go(ExtensionStage.installed);
      await tester.pump();
      await tester.pump();
      expect(maker.jobFor(key)!.running, isTrue);
      maker.answer.complete(const [SubtitleCue(1, 5, '前面的话'), SubtitleCue(18, 24, '听出来的话')]);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('听出来的话'), findsOneWidget);
      expect((store.settings.subtitles, hub.session!.subtitle?.name), (true, '自动生成，可能有错'));
      await tester.pumpWidget(const SizedBox());

      final again = await open(tester);
      expect(again.session!.subtitle?.name, '自动生成，可能有错');
      expect(find.text('听出来的话'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      // B 站有字幕时先用 B 站的
      client.routes['/x/v2/dm/view'] = (_) => _list([_track('ai-zh', '中文（自动生成）')]);
      final official = await open(tester);
      expect(official.session!.subtitle?.name, '中文（自动生成）');
    });

    testWidgets('显示正放到哪一段，点别的段跳过去', (tester) async {
      await open(tester);
      final button = find.textContaining('正片一个名字');
      expect(button, findsOneWidget);
      expect(tester.widget<VideoProgressBar>(find.byType(VideoProgressBar)).chapters, hasLength(3));
      await hover(tester, button);
      expect(find.text('01:40'), findsOneWidget);
      await tester.tap(find.text('结尾'));
      await tester.pump();
      expect(player.seeks.last, const Duration(seconds: 100));
    });

    testWidgets('有字幕和分段时各种窗口大小都不溢出', (tester) async {
      await open(tester);
      for (final size in const [Size(1920, 1080), Size(960, 700), Size(820, 500), Size(560, 700), Size(500, 600), Size(360, 320)]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });
  });
}

class _Picker extends FileSelectorPlatform {
  _Picker(this.folder);
  final String folder;
  String? suggested;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    suggested = options.suggestedName;
    return FileSaveLocation('$folder/out.srt');
  }
}
