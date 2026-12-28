import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/asr/asr_worker.dart';
import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/data/generated_lyrics.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart' show SubtitleCue;
import 'package:nekoplayer_desktop/domain/lyric_source.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/extensions/app_extension.dart';
import 'package:nekoplayer_desktop/player_controller.dart';

import 'asr_fakes.dart';
import 'fakes.dart';

void main() {
  late Directory root;
  late GeneratedLyrics store;
  late FakeExtension extension;
  late LyricMaker maker;
  late List<(String, LyricOutcome)> told;
  final answers = <String, Completer<List<SubtitleCue>?>>{};
  final heard = <String>[];

  setUp(() async {
    root = await Directory.systemTemp.createTemp('neko-maker');
    store = GeneratedLyrics(() async => root);
    extension = FakeExtension(ExtensionStage.installed);
    answers.clear();
    heard.clear();
    told = [];
    maker = LyricMaker(
      extension: extension,
      store: store,
      sound: (track) async => ResolvedAudio(Uri.file(track.path), ''),
      listen: (job, _) {
        heard.add(job.key);
        return (answers[job.key] = Completer()).future;
      },
    );
    maker.made.listen((made) => told.add((made.job.key, made.outcome)));
  });
  tearDown(() async {
    maker.dispose();
    await root.delete(recursive: true);
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

  /// 要写文件的，电脑忙时会慢一些。
  Future<void> outcomes(int count) async {
    while (told.length < count) {
      await settle();
    }
  }

  LyricJob job(String path) => LyricJob(Track(path: path, title: path, artist: ''));

  test('一次一个，后面的排队；取消正在做的不算数，接着做下一个', () async {
    for (final path in ['/a', '/b', '/b', '/c']) {
      maker.request(job(path));
    }
    await settle();
    expect(heard, ['/a']);
    expect([maker.jobFor('/a')!.running, maker.jobFor('/b')!.running], [true, false]);
    maker.cancel('/a');
    answers['/a']!.complete(const [SubtitleCue(0, 1, '不要了')]);
    await settle();
    expect(heard, ['/a', '/b']);
    expect(await store.read('/a'), isNull);
    answers['/b']!.complete(const [SubtitleCue(0, 1, '听到的')]);
    await outcomes(1);
    await settle();
    expect((await store.read('/b'))!.lines.single.text, '听到的');
    answers['/c']!.complete(const []);
    await outcomes(2);
    await settle();
    expect(told, [('/b', LyricOutcome.done), ('/c', LyricOutcome.silent)]);
    expect(maker.jobFor('/c'), isNull);
  });

  test('出错分得清是声音还是识别', () async {
    maker
      ..request(job('/a'))
      ..request(job('/b'));
    await settle();
    answers['/a']!.completeError(const AsrException(AsrProblem.sound));
    await settle();
    answers['/b']!.completeError(const AsrException(AsrProblem.engine));
    await settle();
    expect(told, [('/a', LyricOutcome.noSound), ('/b', LyricOutcome.broken)]);
  });

  test('扩展没下好时等着，下好自动开始；下不成就说一声', () async {
    extension.go(ExtensionStage.downloading);
    maker.request(job('/a'));
    await settle();
    expect(heard, isEmpty);
    extension.go(ExtensionStage.installed);
    await settle();
    expect(heard, ['/a']);
    answers['/a']!.complete(null);
    await settle();
    extension.go(ExtensionStage.downloading);
    maker.request(job('/b'));
    extension.go(ExtensionStage.failed);
    await settle();
    expect(told, [('/b', LyricOutcome.noExtension)]);
    expect(maker.jobFor('/b'), isNull);
  });

  test('本地歌曲：没有 .lrc 才用生成的；改过以后用自己的，撤回又回到生成的', () async {
    final song = File('${root.path}/歌.flac')..writeAsBytesSync([0]);
    await store.write(song.path, '[00:01.000]生成的\n[00:03.000]');
    final player = PlayerController(engine: FakeEngine(), store: MemoryStore(), generatedLyrics: store);
    addTearDown(player.dispose);
    final track = Track(path: song.path, title: '歌', artist: '');
    await player.play([track], 0);
    await settle();
    expect((player.lyricSource.origin, player.lyrics.single.text), (LyricOrigin.generated, '生成的'));
    expect((player.canEditLyrics, player.canShareLyrics), (true, false));

    await player.saveLyrics(track, [const LyricLine(Duration(seconds: 1), '改好的')], LyricSaveTo.device);
    await player.refreshLyrics(song.path);
    expect((player.lyricSource.origin, player.lyrics.single.text), (LyricOrigin.mine, '改好的'));
    await player.withdrawLyrics(track);
    expect(player.lyricSource.origin, LyricOrigin.generated);

    File('${root.path}/歌.lrc').writeAsStringSync('[00:01.00]自带的');
    await player.refreshLyrics(song.path);
    expect((player.lyricSource.origin, player.lyrics.single.text), (LyricOrigin.normal, '自带的'));
    File('${root.path}/歌.lrc').deleteSync();
    await player.removeGeneratedLyrics(track);
    expect(player.lyrics, isEmpty);
  });
}
