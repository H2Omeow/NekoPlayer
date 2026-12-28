import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart' show SubtitleCue;
import 'package:nekoplayer_desktop/ui/video/video_download_dialog.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_download.dart';
import 'package:nekoplayer_desktop/video/bili_subtitles.dart';
import 'package:nekoplayer_desktop/video/danmaku_ass.dart';
import 'package:nekoplayer_desktop/video/subtitle_srt.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'video_fakes.dart';

BiliDanmaku _line(int ms, String text, {int mode = 1, int color = 0xffffff}) =>
    BiliDanmaku(progressMs: ms, mode: mode, fontSize: 25, color: color, content: text);

class _Client extends FakeBiliClient {
  _Client(this.base);
  final String base;

  @override
  Future<BiliPlaySource> playUrl(String bvid, int cid, {int qn = 80}) async => BiliPlaySource(
    url: '$base/missing',
    backupUrls: ['$base/video'],
    audioUrl: '$base/audio',
    quality: 64,
    label: '720P',
    acceptQuality: const [64],
    acceptLabels: const ['720P'],
    dash: true,
  );

  @override
  Future<List<BiliDanmaku>> allDanmaku(int cid, int aid, int durationSec) async => [_line(1000, '你好')];

  /// 有哪几种字幕；null 是取不到。
  List<(String, int)>? tracks = [];

  @override
  Future<Map<String, dynamic>> getJson(String url, {bool signed = false, bool withLogin = true}) async {
    if (url.contains('/subtitle/')) {
      return {
        'body': [
          {'from': 1.5, 'to': 3, 'content': url.split('/').last},
        ],
      };
    }
    if (tracks == null) throw const BiliException('网络不好');
    return {
      'data': {
        'subtitle': {
          'subtitles': [
            for (final (language, kind) in tracks!)
              {'lan': language, 'lan_doc': language, 'subtitle_url': '//i0.hdslb.com/subtitle/$language', 'ai_type': kind},
          ],
        },
      },
    };
  }
}

void main() {
  group('弹幕转字幕', () {
    test('位置、颜色和时间', () {
      final ass = danmakuToAss([
        _line(61500, '红{字}', color: 0xff0000),
        _line(1000, '顶部', mode: 5),
        _line(1000, '代码', mode: 8),
      ]);
      expect(ass, contains(r'Dialogue: 0,0:00:01.00,0:00:05.50,Danmaku,,0,0,0,,{\an8\pos(960,0)\fs45}顶部'));
      expect(ass, contains(r'0:01:01.50,0:01:10.50'));
      expect(ass, contains(r'\c&H0000FF&'), reason: 'ASS 的颜色是蓝绿红的顺序');
      expect(ass, contains('红｛字｝'), reason: '花括号在 ASS 里是控制符');
      expect(ass, isNot(contains('代码')));
    });

    test('同一时刻的弹幕分到不同的行，排不下的不叠在一起', () {
      final ass = danmakuToAss([for (var i = 0; i < 100; i++) _line(1000, '弹幕$i')]);
      final rows = RegExp(r'\\move\(1920,(\d+),').allMatches(ass).map((match) => match[1]).toList();
      expect(rows.toSet(), hasLength(rows.length));
      expect(rows.length, inInclusiveRange(10, 20));
    });
  });

  test('文件名去掉不能用的字符，也不会太长', () {
    expect(videoFileName('a/b:c?', 'BV1'), 'a_b_c_ [BV1]');
    expect(videoFileName('', 'BV1'), 'BV1');
    expect(videoFileName('字' * 300, 'BV1').length, lessThan(80));
  });

  group('下载', () {
    late HttpServer server;
    late Directory folder;
    late BiliDownloads downloads;
    late _Client client;
    final referers = <String?>[];

    setUp(() async {
      // 界面测试会拦下所有网络请求，这里连的是本机的假服务器
      HttpOverrides.global = null;
      folder = Directory.systemTemp.createTempSync('neko-video-');
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) {
        referers.add(request.headers.value('referer'));
        if (request.uri.path == '/missing') {
          request.response.statusCode = 403;
        } else {
          request.response.headers.contentType = ContentType('video', 'mp4');
          request.response.write('data ${request.uri.path}');
        }
        request.response.close();
      });
      downloads = BiliDownloads(client = _Client('http://127.0.0.1:${server.port}'));
    });
    tearDown(() async {
      downloads.dispose();
      await server.close(force: true);
      folder.deleteSync(recursive: true);
    });

    Future<BiliDownloadTask> run(BiliDownloadChoice choice, {String id = 't1'}) async {
      final task = BiliDownloadTask(
        id: id,
        video: sampleVideo,
        cid: 9,
        title: '示例',
        durationSec: 10,
        quality: 80,
        choice: choice,
        directory: folder.path,
      );
      downloads.add(task);
      for (var i = 0; i < 200 && task.phase != BiliDownloadPhase.completed && task.phase != BiliDownloadPhase.failed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return task;
    }

    List<String> names() => [for (final file in folder.listSync()) file.uri.pathSegments.last]..sort();

    test('分开存：画面、声音、弹幕各一个文件，主地址不通会换备用', () async {
      final task = await run(const BiliDownloadChoice(danmaku: true, merge: false));
      expect(task.error, isNull);
      final name = videoFileName('示例', sampleVideo.bvid);
      expect(names(), unorderedEquals(['$name（无声）.mp4', '$name.m4a', '$name.ass']));
      expect(File(task.files.first).readAsStringSync(), 'data /video');
      expect(referers.toSet(), {'https://www.bilibili.com/'});
    });

    test('只要声音就只下声音；重名不覆盖', () async {
      await run(const BiliDownloadChoice(video: false));
      final again = await run(const BiliDownloadChoice(video: false), id: 't2');
      expect(names(), hasLength(2));
      expect(again.files.single, endsWith('(2).m4a'));
    });

    test('字幕每种语言存一份，和弹幕分得开；机器翻译的不要', () async {
      client.tracks = [('ai-zh', 0), ('zh-Hans', 0), ('zh-Hant', 0), ('en-US', 0), ('ai-ja', 1)];
      final task = await run(const BiliDownloadChoice(video: false, danmaku: true));
      final name = videoFileName('示例', sampleVideo.bvid);
      expect(task.error, isNull);
      expect(names(), unorderedEquals(['$name.m4a', '$name.ass', '$name.zh-CN.srt', '$name.zh-TW.srt', '$name.en.srt']));
      expect(File('${folder.path}/$name.zh-CN.srt').readAsStringSync(), '1\n00:00:01,500 --> 00:00:03,000\nzh-Hans\n\n');
      final again = await run(const BiliDownloadChoice(video: false, audio: false), id: 't2');
      expect(again.files.first, endsWith('$name (2).zh-CN.srt'));
    });

    test('没有字幕照常下载；没取到也不连累视频，但要说一声；关掉就不问', () async {
      expect((await run(const BiliDownloadChoice(video: false))).error, isNull);
      client.tracks = null;
      final failed = await run(const BiliDownloadChoice(video: false), id: 't2');
      expect((failed.phase, failed.files.length), (BiliDownloadPhase.completed, 1));
      expect(failed.error, contains('字幕'));
      expect((await run(const BiliDownloadChoice(video: false, subtitles: false), id: 't3')).error, isNull);
    });

    test('只要字幕而视频没有，就说没有', () async {
      final task = await run(const BiliDownloadChoice(video: false, audio: false));
      expect((task.phase, task.error), (BiliDownloadPhase.failed, '这个视频没有字幕'));
    });

    test('以前没下完留下的临时文件隔天清掉，别的不碰', () async {
      final old = DateTime.now().subtract(const Duration(days: 2));
      void file(String name, {bool stale = true}) {
        final file = File('${folder.path}/$name')..writeAsStringSync('x');
        if (stale) file.setLastModifiedSync(old);
      }

      file('.nekoplayer-1700000000000000-0a1b2c3d-video-80.raw.part');
      file('.nekoplayer-1700000000000000-0a1b2c3d-audio.part');
      file('.nekoplayer-1700000000000001-0a1b2c3d-audio.part', stale: false);
      // 音乐下载的可以接着下，留着
      file('.nekoplayer-1700000000000000-0a1b2c3d.part');
      file('我的视频.mp4');
      final task = await run(const BiliDownloadChoice(video: false));
      expect(
        names(),
        unorderedEquals([
          '.nekoplayer-1700000000000001-0a1b2c3d-audio.part',
          '.nekoplayer-1700000000000000-0a1b2c3d.part',
          '我的视频.mp4',
          File(task.files.single).uri.pathSegments.last,
        ]),
      );
    });

    test('合不了就说明原因，移除记录时清掉临时文件', () async {
      final task = await run(const BiliDownloadChoice());
      expect(task.phase, BiliDownloadPhase.failed);
      expect(task.error, contains('合并'));
      await downloads.remove(task);
      expect(names(), isEmpty);
    });
  });

  test('SRT 的时间和空行', () {
    expect(
      subtitleSrt(const [SubtitleCue(3661.0004, 3662.5, ' 第一行\n\n第二行 '), SubtitleCue(3663, 3664, ' '), SubtitleCue(3665, 3664, '后面')]),
      '1\n01:01:01,000 --> 01:01:02,500\n第一行\n第二行\n\n2\n01:01:05,000 --> 01:01:05,000\n后面\n\n',
    );
    const mine = BiliSubtitle(language: 'neko-generated', name: '', url: '', cues: []);
    const translated = BiliSubtitle(language: 'ai-en', name: '', url: 'x', translated: true);
    expect(subtitleSuffix(mine), 'srt');
    expect(subtitlesToSave(const [translated]), [translated], reason: '只有机器翻译的也要');
  });

  testWidgets('设置里的开关默认开，改的就是下载窗口的默认', (tester) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    await const BiliDownloadChoice(danmaku: true).saveAsDefault();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SubtitleDownloadTile())));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    await tester.tap(find.text('下载视频时一起下载字幕'));
    await tester.pumpAndSettle();
    final saved = await BiliDownloadChoice.loadDefault();
    expect((saved.subtitles, saved.danmaku), (false, true));
  });

  testWidgets('合并要两样都选；勾了「记为默认」下次还是这样', (tester) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoDownloadDialog(
              title: '示例',
              initial: await BiliDownloadChoice.loadDefault(),
              qualities: const [80, 64],
              labelOf: qualityLabel,
              quality: 80,
            ),
          ),
        ),
      );
    }

    CheckboxListTile tile(String label) =>
        tester.widget(find.ancestor(of: find.text(label), matching: find.byType(CheckboxListTile)));

    await open();
    expect(tile('合并成一个视频文件').value, isTrue);
    await tester.tap(find.text('音频'));
    await tester.pump();
    expect(tile('合并成一个视频文件').onChanged, isNull);
    await tester.tap(find.text('音频'));
    await tester.pump();
    await tester.tap(find.text('合并成一个视频文件'));
    await tester.ensureVisible(find.text('记为默认选择'));
    await tester.pump();
    await tester.tap(find.text('记为默认选择'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '下载'));
    await tester.pumpAndSettle();
    expect((await BiliDownloadChoice.loadDefault()).merge, isFalse);
  });
}
