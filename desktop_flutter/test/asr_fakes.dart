import 'dart:async';
import 'dart:io';

import 'package:nekoplayer_desktop/asr/asr_models.dart';
import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/data/generated_lyrics.dart';
import 'package:nekoplayer_desktop/domain/cpu_architecture.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart' show SubtitleCue;
import 'package:nekoplayer_desktop/domain/lyric_source.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/extensions/app_extension.dart';
import 'package:nekoplayer_desktop/extensions/extension_catalog.dart';

/// 想是什么状态就是什么状态，不联网也不动文件。
class FakeExtension extends AppExtension {
  FakeExtension(this._now, {this.done = 0, bool supported = true, this.why, AsrModel model = AsrModel.sense})
    : super(
        spec: !supported
            ? null
            : model == AsrModel.sense
            ? asrExtension(windows: false, architecture: CpuArchitecture.x64)
            : asrMoreModels(windows: false, architecture: CpuArchitecture.x64)[model],
        root: () async => Directory.systemTemp,
      );

  ExtensionStage _now;
  double done;
  ExtensionFailure? why;
  int downloads = 0;

  void go(ExtensionStage next) {
    _now = next;
    notifyListeners();
  }

  @override
  ExtensionStage get stage => _now;
  @override
  ExtensionFailure? get failure => why;
  @override
  bool get installed => _now == ExtensionStage.installed;
  @override
  bool get busy => _now == ExtensionStage.downloading || _now == ExtensionStage.verifying;
  @override
  int get received => installed ? total : (total * done).round();
  @override
  Directory get directory => Directory('${Directory.systemTemp.path}/neko-no-extension');
  @override
  Future<void> load() async {}
  @override
  Future<void> download() async {
    downloads++;
    go(ExtensionStage.downloading);
  }

  @override
  Future<void> pause() async {
    if (busy) go(ExtensionStage.paused);
  }

  @override
  Future<void> remove() async => go(ExtensionStage.absent);
}

/// 存在内存里，界面测试用。
class MemoryGeneratedLyrics extends GeneratedLyrics {
  MemoryGeneratedLyrics() : super(() async => throw UnsupportedError('memory'));
  final saved = <String, String>{};

  @override
  Future<SongLyric?> read(String key) async =>
      saved[key] == null ? null : SongLyric(lyric: saved[key]!, origin: LyricOrigin.generated);
  @override
  Future<void> write(String key, String lrc) async => saved[key] = lrc;
  @override
  Future<void> remove(String key) async => saved.remove(key);
}

/// 不真的识别：[answer] 完成时就是听到的结果。
class FakeMaker extends LyricMaker {
  factory FakeMaker(FakeExtension extension, {MemoryGeneratedLyrics? store}) {
    final answer = Completer<List<SubtitleCue>?>();
    return FakeMaker._(extension, store ?? MemoryGeneratedLyrics(), answer);
  }
  FakeMaker._(FakeExtension extension, MemoryGeneratedLyrics store, this.answer)
    : super(
        extension: extension,
        store: store,
        sound: (track) async => ResolvedAudio(Uri.file('/x'), ''),
        listen: (_, _) => answer.future,
      ) {
    LyricMaker.instance = this;
  }
  final Completer<List<SubtitleCue>?> answer;

  void progress(String key, double value) {
    jobFor(key)!.progress = value;
    notifyListeners();
  }
}
