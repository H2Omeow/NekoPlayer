import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/asr/asr_models.dart';
import 'package:nekoplayer_desktop/asr/asr_worker.dart';
import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/asr/sherpa.dart';
import 'package:nekoplayer_desktop/data/generated_lyrics.dart';
import 'package:nekoplayer_desktop/domain/cpu_architecture.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/extensions/app_extension.dart';
import 'package:nekoplayer_desktop/extensions/extension_catalog.dart';
import 'package:nekoplayer_desktop/update/update_checker.dart';

/// 真的识别一段。要有解开的识别库和模型（NEKO_ASR_DIR，默认在 /var/tmp/neko-asr），
/// 和一段普通话录音（NEKO_ASR_AUDIO，里面要有 NEKO_ASR_TEXT 这几个字）；没有就跳过。
void main() {
  final environment = Platform.environment;
  final root = environment['NEKO_ASR_DIR'] ?? '/var/tmp/neko-asr';
  final audio = environment['NEKO_ASR_AUDIO'] ?? '';
  final libraries = '$root/x/linux-${CpuArchitecture.current.name}/lib';
  AsrFiles using([(AsrModel, String)? big]) => (
    libraries: ['$libraries/libonnxruntime.so', '$libraries/libsherpa-onnx-c-api.so'],
    // 和下载好的扩展一样，标准版的文件都在一个文件夹里
    folder: '$root/asr-1',
    big: big,
  );
  final files = using();
  final ready = Platform.isLinux && File('${files.folder}/model.int8.onnx').existsSync() && File(files.libraries.last).existsSync();
  List<String> ffmpeg(List<String> input) => ['ffmpeg', '-hide_banner', '-nostats', '-nostdin', ...input];

  test('结构体大小和 C 那边一样', () => expect(sherpaSizes, (640, 88)), skip: !Platform.isLinux || CpuArchitecture.current != CpuArchitecture.x64);

  test('听出字和时间，进度往前走', () async {
    final progress = <double>[];
    final watch = Stopwatch()..start();
    var loaded = 0;
    // 重复几遍，凑够字数，也看看后面的时间准不准
    final run = AsrRun.start(
      files: files,
      ffmpeg: ffmpeg(['-stream_loop', environment['NEKO_ASR_LOOP'] ?? '3', '-i', audio]),
      onProgress: (seconds, _) {
        if (progress.isEmpty) loaded = watch.elapsedMilliseconds;
        progress.add(seconds);
      },
      threads: 2,
    );
    final lines = (await run.result)!;
    // ignore: avoid_print
    print('听了 ${progress.lastOrNull?.round()} 秒的声音，用了 ${watch.elapsedMilliseconds} 毫秒，其中载入模型约 $loaded 毫秒');
    for (final line in lines) {
      // ignore: avoid_print
      print('${line.start.toStringAsFixed(2)}–${line.end.toStringAsFixed(2)} ${line.text}');
    }
    expect(lines.map((line) => line.text).join(), contains(environment['NEKO_ASR_TEXT'] ?? ''));
    expect(progress, isNotEmpty);
    for (var i = 1; i < lines.length; i++) {
      expect(lines[i].start, greaterThanOrEqualTo(lines[i - 1].start));
    }
  }, skip: !ready || !File(audio).existsSync(), timeout: const Timeout(Duration(minutes: 5)));

  for (final model in [AsrModel.nano, AsrModel.qwen]) {
    final folder = '$root/asr-1-${model.name}';
    test('${model.name}：字更准，时间向标准版借，中途能取消', () async {
      final progress = <double>[];
      AsrRun start() => AsrRun.start(
        files: using((model, folder)),
        ffmpeg: ffmpeg(['-i', audio]),
        onProgress: (seconds, total) => progress.add(seconds / total),
      );
      final watch = Stopwatch()..start();
      final lines = (await start().result)!;
      // ignore: avoid_print
      print('${model.name} 用了 ${watch.elapsedMilliseconds} 毫秒，${lines.length} 行');
      for (final line in lines) {
        // ignore: avoid_print
        print('${line.start.toStringAsFixed(2)}–${line.end.toStringAsFixed(2)} ${line.text}');
      }
      expect(lines, isNotEmpty);
      expect(progress, [...progress]..sort());
      expect(progress.last, inInclusiveRange(.9, 1.01));
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].start, greaterThanOrEqualTo(lines[i - 1].start));
      }
      final again = start();
      await Future<void>.delayed(const Duration(seconds: 2));
      again.cancel();
      expect(await again.result.timeout(const Duration(seconds: 60)), isNull);
    }, skip: !ready || !Directory(folder).existsSync() || !File(audio).existsSync(), timeout: const Timeout(Duration(minutes: 5)));
  }

  test('没有人声是空的，中途能取消', () async {
    AsrRun start(int seconds) => AsrRun.start(
      files: files,
      ffmpeg: ffmpeg(['-f', 'lavfi', '-i', 'sine=frequency=300:duration=$seconds']),
      onProgress: (_, _) {},
      threads: 2,
    );
    expect(await start(8).result, isEmpty);
    final long = start(36000);
    await Future<void>.delayed(const Duration(seconds: 3));
    long.cancel();
    expect(await long.result.timeout(const Duration(seconds: 60)), isNull);
  }, skip: !ready, timeout: const Timeout(Duration(minutes: 5)));

  test('库坏了、声音打不开都说得清', () async {
    Future<Object?> failure(AsrRun run) async {
      try {
        return await run.result;
      } on AsrException catch (error) {
        return error.problem;
      }
    }

    final broken = (libraries: ['/no/such.so'], folder: '', big: null);
    expect(await failure(AsrRun.start(files: broken, ffmpeg: ffmpeg([]), onProgress: (_, _) {})), AsrProblem.engine);
    expect(
      await failure(AsrRun.start(files: files, ffmpeg: ffmpeg(['-i', '/no/such.mp3']), onProgress: (_, _) {}, threads: 2)),
      AsrProblem.sound,
    );
  }, skip: !ready, timeout: const Timeout(Duration(minutes: 5)));

  // 整条路走一遍：从本机服务器下 200 多 MB、核对、解开、识别、存成 LRC。慢而且占地方，要另外开
  test('从下载到生成', () async {
    final folder = await Directory.systemTemp.createTemp('neko-asr-full');
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() async {
      await server.close(force: true);
      await folder.delete(recursive: true);
    });
    server.listen((request) async {
      final file = File('$root/out/${request.uri.pathSegments.last}');
      request.response.contentLength = await file.length();
      await request.response.addStream(file.openRead());
      await request.response.close();
    });
    final spec = asrExtension()!;
    final extension = AppExtension(
      // 不去真的网站
      spec: ExtensionSpec(
        id: spec.id,
        files: [
          for (final file in spec.files)
            ExtensionFile(name: file.name, size: file.size, sha256: file.sha256, asset: file.asset, packedSize: file.packedSize),
        ],
      ),
      root: () async => Directory('${folder.path}/扩展 功能'),
      sources: () => [UpdateSource.custom('http://127.0.0.1:${server.port}/')],
    );
    final store = GeneratedLyrics(() async => Directory('${folder.path}/lyrics'));
    final maker = LyricMaker(extension: extension, store: store, sound: (track) async => ResolvedAudio(Uri.file(track.path), ''));
    maker.request(LyricJob(Track(path: audio, title: '录音', artist: '')));
    final watch = Stopwatch()..start();
    await extension.download();
    expect(extension.installed, isTrue);
    // ignore: avoid_print
    print('下载和核对 ${watch.elapsedMilliseconds} 毫秒');
    expect((await maker.made.first).outcome, LyricOutcome.done);
    // ignore: avoid_print
    print((await store.read(audio))!.lyric);
    await extension.remove();
    expect(extension.stage, ExtensionStage.absent);
    maker.dispose();
  }, skip: !ready || environment['NEKO_ASR_FULL'] != '1', timeout: const Timeout(Duration(minutes: 10)));
}
