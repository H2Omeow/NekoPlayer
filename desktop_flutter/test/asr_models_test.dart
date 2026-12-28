import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/asr/asr_borrow.dart';
import 'package:nekoplayer_desktop/asr/asr_lines.dart';
import 'package:nekoplayer_desktop/asr/asr_models.dart';
import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/extensions/app_extension.dart';
import 'package:nekoplayer_desktop/ui/extensions_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'asr_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('借时间', () {
    // 「海风吹过旧码头」从第 10 秒起一秒一个字
    final heard = heardChars([
      AsrPiece(10, 17, '海风吹过旧码头'.split(''), [for (var i = 0; i < 7; i++) i.toDouble()]),
    ]);

    test('相同的字用它的时间，中间不同的均分，标点跟着前一个字', () {
      final piece = borrowTimes(9.5, 17.5, '海风催着旧码头。', heard);
      expect(piece.tokens, ['海', '风', '催', '着', '旧', '码', '头', '。']);
      expect(piece.times, [.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 6.5]);
    });

    test('开头和结尾多出来的字按平常的快慢往外排，不跑到段外', () {
      final piece = borrowTimes(9.5, 17, '啊啊海风吹过旧码头呀呀呀呀', heard);
      expect(piece.times[0], 0);
      expect(piece.times[1], closeTo(.25, .001));
      expect(piece.times[2], .5);
      expect(piece.times.last, lessThanOrEqualTo(7.5));
      expect(piece.times, [...piece.times]..sort());
    });

    test('一个字都对不上就在整段里均分；没有字就是空的', () {
      expect(borrowTimes(100, 104, '完全不同', heard).times, [0, 1, 2, 3]);
      expect(borrowTimes(100, 104, '……', heard).tokens, isEmpty);
    });

    test('重复的句子各对各的', () {
      final twice = heardChars([
        AsrPiece(0, 4, '你好吗'.split(''), const [0, 1, 2]),
        AsrPiece(5, 9, '你好吗'.split(''), const [0, 1, 2]),
      ]);
      expect(borrowTimes(0, 9, '你好吗你好吗', twice).times, [0, 1, 2, 5, 6, 7]);
    });

    test('英文按词，断行时不拆开', () {
      final words = heardChars([
        const AsrPiece(0, 5, [' I', ' don', "'", 't', ' know'], [0, .5, .6, .7, 1]),
      ]);
      final piece = borrowTimes(0, 5, "I don't know, 3.5", words);
      expect(piece.tokens, [' I', " don't", ' know', ',', ' 3', '.', '5']);
      expect(piece.times.take(3), [0, .5, 1]);
      expect(asrLines(piece).map((line) => line.text), ["I don't know", '3.5']);
    });
  });

  group('选模型', () {
    late Map<AsrModel, FakeExtension> extensions;
    late AsrModels models;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      extensions = {for (final model in AsrModel.values) model: FakeExtension(ExtensionStage.absent, model: model)};
      models = AsrModels(extensions);
    });

    test('没选过时：视频用标准版，歌词用已下载里最准的', () {
      expect(models.ready, isEmpty);
      expect(models.use(video: false), AsrModel.sense);
      extensions[AsrModel.qwen]!.go(ExtensionStage.installed);
      expect(models.ready, isEmpty, reason: '没有标准版就用不了');
      extensions[AsrModel.sense]!.go(ExtensionStage.installed);
      expect((models.use(video: true), models.use(video: false)), (AsrModel.sense, AsrModel.qwen));
      extensions[AsrModel.nano]!.go(ExtensionStage.installed);
      expect((models.use(video: true), models.use(video: false)), (AsrModel.sense, AsrModel.nano));
    });

    test('选过的记住；删掉了先用别的，下回来还是它', () async {
      for (final extension in extensions.values) {
        extension.go(ExtensionStage.installed);
      }
      await models.choose(AsrModel.qwen, video: true);
      await models.choose(AsrModel.sense, video: false);
      final again = AsrModels(extensions);
      await again.load();
      expect((again.use(video: true), again.use(video: false)), (AsrModel.qwen, AsrModel.sense));
      extensions[AsrModel.qwen]!.go(ExtensionStage.absent);
      expect(again.use(video: true), AsrModel.sense);
      extensions[AsrModel.qwen]!.go(ExtensionStage.installed);
      expect(again.use(video: true), AsrModel.qwen);
    });

    test('下载大模型时带上标准版', () {
      models.download(AsrModel.nano);
      expect([for (final extension in extensions.values) extension.downloads], [1, 1, 0]);
    });

    test('生成时按用途挑模型，删哪个都会先停下', () {
      for (final extension in extensions.values) {
        extension.go(ExtensionStage.installed);
      }
      final maker = LyricMaker(
        extension: models.base,
        models: models,
        store: MemoryGeneratedLyrics(),
        sound: (track) async => ResolvedAudio(Uri.file(track.path), ''),
      );
      const track = Track(path: '/a', title: '', artist: '');
      expect(maker.modelFor(LyricJob(track)), AsrModel.nano);
      expect(maker.modelFor(LyricJob(track, video: true)), AsrModel.sense);
      expect([for (final extension in extensions.values) extension.onRemove], everyElement(isNotNull));
      maker.dispose();
      expect([for (final extension in extensions.values) extension.onRemove], everyElement(isNull));
    });

    testWidgets('页面：三个模型各有介绍，下载好的才能选', (tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: ExtensionsPage(models: models)));
      for (final text in ['标准版', '高精度版', '千问版', 'SenseVoice', 'Fun-ASR-Nano', 'Qwen3-ASR 0.6B']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.text('需要同时下载标准版，用来确定每句的时间。'), findsNWidgets(2));
      expect(find.text('用哪个模型'), findsNothing);
      extensions[AsrModel.sense]!.go(ExtensionStage.installed);
      extensions[AsrModel.nano]!.go(ExtensionStage.installed);
      await tester.pumpAndSettle();
      expect(find.text('需要同时下载标准版，用来确定每句的时间。'), findsNothing);
      await tester.tap(find.text('视频字幕用'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(SimpleDialog), matching: find.text('千问版')), findsNothing);
      await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('高精度版')));
      await tester.pumpAndSettle();
      expect(models.use(video: true), AsrModel.nano);
    });
  });
}
