import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/recognize/recognize_controller.dart';
import 'package:nekoplayer_desktop/recognize/song_fingerprint.dart';
import 'package:nekoplayer_desktop/recognize/song_recognizer.dart';
import 'package:nekoplayer_desktop/recognize/sound_recorder.dart';
import 'package:nekoplayer_desktop/ui/recognize_page.dart';

/// 只用整数算出来的一段声音，安卓的 SongFingerprintTest.kt 用同样的算法，两边的声纹要一模一样。
Int16List testSound(int samples) {
  final sound = Int16List(samples);
  var noise = 12345;
  for (var index = 0; index < samples; index++) {
    noise = (noise * 1103515245 + 12345) & 0x7FFFFFFF;
    var value = (noise >> 16) % 801 - 400;
    final note = index ~/ 4000;
    for (final (step, loud) in [(note * 37 % 23 * 90 + 300, 5000), (note * 53 % 31 * 110 + 700, 3000), (note * 71 % 17 * 200 + 1900, 1800)]) {
      // 三角波
      final phase = index * step % 16000;
      value += (phase < 8000 ? phase * 2 - 8000 : 24000 - phase * 2) * loud ~/ 8000;
    }
    sound[index] = value;
  }
  return sound;
}

/// 每问一次给十分之一秒的声音，和真的录音一样快慢。
class FakeRecorder implements SoundRecorder {
  FakeRecorder(this.sound);

  /// 第几次来读，给出什么；null 是设备断开了。
  final Int16List? Function(int turn) sound;
  int turn = 0;
  bool closed = false;

  @override
  Int16List? read() => sound(turn++);

  @override
  Future<void> close() async => closed = true;
}

final _music = testSound(16000 * 20);
Int16List playing(int turn) => Int16List.sublistView(_music, turn * 1600 % _music.length, turn * 1600 % _music.length + 1600);
Int16List silence(int turn) => Int16List(1600);

String answer({String title = '海边的夏天', String artist = '椰子汽水乐队', double timeskew = 0, double pitch = 0}) => jsonEncode({
  'matches': [
    {'id': '1', 'offset': 64.5, 'timeskew': timeskew, 'frequencyskew': pitch},
  ],
  'track': {
    'title': title,
    'subtitle': artist,
    'images': {'coverart': 'https://cover.example.test/1.jpg'},
  },
});
const nothing = '{"matches":[],"tagid":"x"}';

OnlineSong song(String title, String artist) =>
    OnlineSong(provider: MusicProvider.netease, id: '$title-$artist', title: title, artist: artist);

void main() {
  test('声纹和安卓端算出来的一样', () {
    final whole = SongFingerprint()..add(testSound(96000));
    final parts = SongFingerprint();
    final sound = testSound(96000);
    for (var at = 0; at < sound.length; at += 777) {
      parts.add(Int16List.sublistView(sound, at, at + 777 > sound.length ? sound.length : at + 777));
    }
    final bytes = whole.encode();
    expect(parts.encode(), bytes, reason: '分几次送进来结果一样');
    expect(whole.milliseconds, 6000);
    final header = ByteData.sublistView(bytes);
    expect(header.getUint32(0, Endian.little), 0xCAFE2580);
    expect(header.getUint32(8, Endian.little), bytes.length - 48);
    expect(header.getUint32(40, Endian.little), 96000 + 3840);
    expect((whole.peakCount, bytes.length, header.getUint32(4, Endian.little).toRadixString(16)), (262, 1404, '66f3b5b0'));
  });

  group('问', () {
    late List<(Uri, String, Map)> asked;
    SongRecognizer recognizer(int status, String body) {
      asked = [];
      return SongRecognizer(
        now: () => DateTime.fromMillisecondsSinceEpoch(1000),
        send: (address, language, sent) async {
          asked.add((address, language, jsonDecode(sent) as Map));
          return (status, body);
        },
      );
    }

    final print = SongFingerprint()..add(testSound(64000));

    test('只发声纹，编号每次都换', () async {
      final service = recognizer(200, answer());
      final found = await service.ask(print);
      await service.ask(print);
      expect((found!.title, found.artist, found.artwork), ('海边的夏天', '椰子汽水乐队', 'https://cover.example.test/1.jpg'));
      final (address, language, body) = asked.first;
      expect(address.host, 'amp.shazam.com');
      expect(address.path, matches(RegExp(r'^/discovery/v5/zh-CN/CN/web/-/tag/[0-9A-F-]{36}/[0-9A-F-]{36}$')));
      expect(asked[1].$1.path, isNot(address.path));
      expect(language, 'zh-CN');
      expect(body.keys, unorderedEquals(['timezone', 'signature', 'timestamp', 'context', 'geolocation']));
      expect(body['signature'], {'uri': print.uri, 'samplems': 4000});
      expect(body['context'], isEmpty);
      expect(body['geolocation'], isEmpty);
    });

    test('没有这首歌和出错要分清楚', () async {
      expect(await recognizer(200, nothing).ask(print), isNull);
      Future<RecognizeException> failure(int status, String body) async {
        try {
          await recognizer(status, body).ask(print);
        } on RecognizeException catch (error) {
          return error;
        }
        throw StateError('应该失败');
      }

      expect((await failure(429, '')).busy, isTrue);
      expect((await failure(503, 'x')).message, contains('503'));
      expect((await failure(200, '<html>')).busy, isFalse);
      expect((await failure(200, '[]')).message, contains('200'));
      final offline = SongRecognizer(send: (_, _, _) => throw const SocketException('x'));
      await expectLater(offline.ask(print), throwsA(isA<RecognizeException>()));
    });
  });

  test('从搜到的歌里挑对的那一首', () {
    final wanted = RecognizedSong(title: '幼稚完(剧集《雷霆扫毒》片尾曲)', artist: '林峯', at: DateTime(2026));
    expect(wanted.query, '幼稚完 林峯');
    expect(closestSong([song('幼稚完', '翻唱的人'), song('幼稚完', '林峯'), song('幼稚园', '林峯')], wanted)!.artist, '林峯');
    expect(closestSong([song('爱不疚', '林峯'), song('别的', '别人')], wanted), isNull);
    expect(closestSong([song('幼稚完', '翻唱的人')], wanted), isNull, reason: '歌名一样、歌手不一样的不替人做主');
    expect(closestSong([song('幼稚完', 'Raymond Lam')], wanted), isNotNull, reason: '歌手写的外文名，没法比');
    RecognizedSong named(String title, String artist) => RecognizedSong(title: title, artist: artist, at: DateTime(2026));
    expect(closestSong([song('相逢何必曾相识', '蒋志光/韦绮姗')], named('相逢何必曾相识', '蒋志光 & 韦绮姗')), isNotNull);
    expect(closestSong([song('Lemon Tree', 'Fools Garden'), song('Lemon', '米津玄師')], named('Lemon', '米津玄師'))!.artist, '米津玄師');
    expect(likeness('밤편지', '밤편지'), 1, reason: '韩文');
    expect(likeness('Café del Mar', 'café DEL mar'), 1, reason: '带音标的字母');
    expect(likeness('', '有字'), 0);
  });

  group('识曲流程', () {
    late FakeRecorder recorder;
    late List<SoundSource> opened;
    late List<String> stored;
    late int hushed;
    late int resumed;
    late List<int> lengths;

    RecognizeController make({
      Int16List? Function(int turn) sound = playing,
      required List<Object> answers,
      String? saved,
      bool available = true,
    }) {
      recorder = FakeRecorder(sound);
      opened = [];
      stored = [];
      lengths = [];
      hushed = resumed = 0;
      final waiting = [...answers];
      return RecognizeController(
        recognizer: SongRecognizer(
          send: (_, _, body) async {
            lengths.add(((jsonDecode(body) as Map)['signature'] as Map)['samplems'] as int);
            final next = waiting.length > 1 ? waiting.removeAt(0) : waiting.first;
            return next is (int, String) ? next : throw next;
          },
        ),
        open: (source) async {
          opened.add(source);
          return available ? recorder : null;
        },
        hush: () {
          hushed++;
          return () => resumed++;
        },
        read: () async => saved,
        write: (value) async => stored.add(value),
      );
    }

    testWidgets('第一次没认出来就接着听，认出来马上停', (tester) async {
      final controller = make(answers: [(200, nothing), (200, answer())]);
      final stages = <RecognizeStage>[];
      controller.addListener(() => stages.add(controller.stage));
      unawaited(controller.start());
      expect(controller.busy, isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(controller.stage, RecognizeStage.listening);
      expect(controller.level.value, inInclusiveRange(.2, 1));
      expect(controller.progress.value, closeTo(.25, .02));
      for (var tick = 0; tick < 70; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.stage, RecognizeStage.found);
      expect(controller.song!.title, '海边的夏天');
      expect(lengths, [4000, 8000]);
      expect(recorder.closed, isTrue);
      expect(controller.level.value, 0);
      expect((hushed, resumed), (0, 0), reason: '听电脑的声音不用让自己安静');
      expect(controller.history, hasLength(1));
      expect(stored.last, contains('海边的夏天'));
      expect(stages, [RecognizeStage.opening, RecognizeStage.waiting, RecognizeStage.listening, RecognizeStage.found]);
      controller.dispose();
    });

    testWidgets('三次都没有就说没认出来', (tester) async {
      final controller = make(answers: [(200, nothing)]);
      unawaited(controller.start());
      await tester.pump(const Duration(seconds: 1));
      for (var tick = 0; tick < 130; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.stage, RecognizeStage.missed);
      expect(lengths, [4000, 8000, 12000]);
      expect(controller.history, isEmpty);
      controller.dispose();
    });

    testWidgets('碰巧像的不算，听得越久越严', (tester) async {
      Future<RecognizeController> listen(List<Object> answers) async {
        final controller = make(answers: answers);
        unawaited(controller.start());
        for (var tick = 0; tick < 140; tick++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        return controller;
      }

      // 数字是真的认错时的
      final wrong = await listen([(200, nothing), (200, nothing), (200, answer(title: 'Home', timeskew: -.0026, pitch: .0005))]);
      expect(wrong.stage, RecognizeStage.missed);
      wrong.dispose();
      // 才听 4 秒时量不准，差一点也算
      final early = await listen([(200, answer(timeskew: .0038, pitch: -.0006))]);
      expect(early.stage, RecognizeStage.found);
      expect(lengths, [4000]);
      early.dispose();
      final later = await listen([(200, answer(title: '请你相信我', timeskew: -.0198, pitch: -.0002)), (200, answer())]);
      expect(later.song!.title, '海边的夏天');
      expect(lengths, [4000, 8000]);
      later.dispose();
      // 同一首放快了一点，节奏和音高一起变
      final faster = await listen([(200, answer(timeskew: .0139, pitch: .0131))]);
      expect(faster.stage, RecognizeStage.found);
      expect(lengths, [4000]);
      faster.dispose();
    });

    testWidgets('一直没有声音会停下来说明', (tester) async {
      final controller = make(sound: silence, answers: [(200, answer())]);
      unawaited(controller.start());
      await tester.pump(const Duration(seconds: 2));
      expect(controller.stage, RecognizeStage.waiting);
      for (var tick = 0; tick < 90; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.stage, RecognizeStage.failed);
      expect(controller.message, contains('没有在放声音'));
      expect(lengths, isEmpty);
      expect(recorder.closed, isTrue);
      controller.dispose();
    });

    testWidgets('放到一半停了，用听到的那些问最后一次', (tester) async {
      // 声音只有 6 秒，后面设备不再送数据
      final controller = make(sound: (turn) => turn < 60 ? playing(turn) : Int16List(0), answers: [(200, nothing)]);
      unawaited(controller.start());
      for (var tick = 0; tick < 170; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.stage, RecognizeStage.missed);
      expect(lengths, [4000, 6000]);
      controller.dispose();
    });

    testWidgets('断网一次还会接着试，问得太勤就不再问', (tester) async {
      final controller = make(answers: [const SocketException('x'), (200, answer())]);
      unawaited(controller.start());
      for (var tick = 0; tick < 100; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.stage, RecognizeStage.found);
      controller.dispose();

      final limited = make(answers: [(429, '')]);
      unawaited(limited.start());
      for (var tick = 0; tick < 100; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(limited.stage, RecognizeStage.failed);
      expect(limited.message, contains('太频繁'));
      expect(lengths, [4000]);
      limited.dispose();

      final offline = make(answers: [const SocketException('x')]);
      unawaited(offline.start());
      for (var tick = 0; tick < 130; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(offline.stage, RecognizeStage.failed);
      expect(offline.message, contains('网络'));
      expect(lengths, hasLength(3));
      offline.dispose();
    });

    testWidgets('麦克风：先让自己安静，听完接着放；中途停下也一样', (tester) async {
      final controller = make(answers: [(200, answer())]);
      controller.choose(SoundSource.microphone);
      expect(stored.last, contains('microphone'));
      unawaited(controller.start());
      await tester.pump(const Duration(seconds: 1));
      expect((hushed, resumed), (1, 0));
      expect(opened, [SoundSource.microphone]);
      controller.stop();
      expect(controller.stage, RecognizeStage.idle);
      await tester.pump(const Duration(milliseconds: 200));
      expect(resumed, 1);
      expect(recorder.closed, isTrue);
      expect(lengths, isEmpty);
      controller.dispose();
    });

    testWidgets('打不开、断开了都有说法', (tester) async {
      final controller = make(answers: [(200, answer())], available: false);
      await controller.start();
      expect(controller.stage, RecognizeStage.failed);
      expect(controller.message, contains('麦克风'));
      controller.dispose();

      final broken = make(sound: (turn) => turn < 10 ? playing(turn) : null, answers: [(200, answer())]);
      unawaited(broken.start());
      for (var tick = 0; tick < 15; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(broken.stage, RecognizeStage.failed);
      expect(broken.message, contains('中断'));
      broken.dispose();
    });

    test('认出过的歌存得住，坏数据不影响打开', () async {
      final saved = jsonEncode({
        'source': 'microphone',
        'songs': [
          {'title': '第一首', 'artist': '甲', 'artwork': '', 'at': 5},
          {'title': '', 'artist': '坏的', 'at': 5},
          'x',
          {'title': '第二首', 'artist': '乙', 'at': 4},
        ],
      });
      final controller = make(answers: [(200, answer())], saved: saved);
      await controller.load();
      expect(controller.source, SoundSource.microphone);
      expect(controller.history.map((song) => song.title), ['第一首', '第二首']);
      controller.remove(controller.history.first);
      expect(stored.last, isNot(contains('第一首')));
      controller.clearHistory();
      expect(jsonDecode(stored.last), {'source': 'microphone', 'songs': <Object>[]});
      controller.dispose();
      final broken = make(answers: [(200, answer())], saved: '不是 JSON');
      await broken.load();
      expect(broken.history, isEmpty);
      broken.dispose();
    });

    testWidgets('页面：听出来以后能播放、搜索，列表里点一下就放', (tester) async {
      final controller = make(answers: [(200, answer())]);
      final played = <String>[];
      final searched = <String>[];
      var canPlay = true;
      await tester.pumpWidget(
        MaterialApp(
          home: RecognizePage(
            controller: controller,
            onPlay: (song) async {
              played.add(song.title);
              return canPlay;
            },
            onSearch: (song) => searched.add(song.query),
          ),
        ),
      );
      expect(find.text('点一下，听听这是什么歌'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.graphic_eq_rounded));
      for (var tick = 0; tick < 50; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('认出来了'), findsOneWidget);
      expect(find.text('海边的夏天'), findsNWidgets(2), reason: '卡片和下面的列表');
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(played, ['海边的夏天']);
      canPlay = false;
      await tester.ensureVisible(find.text('海边的夏天').last);
      await tester.tap(find.text('海边的夏天').last);
      await tester.pumpAndSettle();
      expect(find.text('没有找到能直接放的，可以自己搜搜看'), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(SnackBar), matching: find.text('搜索')));
      expect(searched, ['海边的夏天 椰子汽水乐队']);
      await tester.pumpAndSettle();

      // 清空了还能反悔
      await tester.ensureVisible(find.text('清空'));
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(controller.history, isEmpty);
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(controller.history, hasLength(1));

      // 离开这一页就不听了
      unawaited(controller.start());
      await tester.pump(const Duration(seconds: 1));
      expect(controller.busy, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
      expect(controller.busy, isFalse);
      expect(recorder.closed, isTrue);
      controller.dispose();
    });
  });
}
