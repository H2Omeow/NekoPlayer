import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/generated_lyrics.dart';
import '../diagnostics/crash_log.dart';
import '../domain/library.dart';
import '../domain/lyric_aligner.dart' show SubtitleCue;
import '../domain/lyric_source.dart';
import '../domain/online_music.dart';
import '../extensions/app_extension.dart';
import '../extensions/extension_catalog.dart';
import '../playback/dsp_playback_engine.dart';
import 'asr_lines.dart';
import 'asr_models.dart';
import 'asr_worker.dart';

/// 一首歌或一个视频的生成任务。
class LyricJob {
  LyricJob(this.track, {this.video = false, this.choose = false});

  final Track track;

  /// 从视频里点的，说「字幕」；否则说「歌词」。
  final bool video;

  /// 做好以后就换成这一份，哪怕还有别的来源。
  final bool choose;

  /// 轮到它了。
  bool running = false;

  /// 听了几成；刚开始、不知道总时长时是 null。
  double? progress;

  String get key => lyricKey(track);
}

/// 歌词在本机按什么记。
String lyricKey(Track track) => track.online?.key ?? track.path;

enum LyricOutcome {
  done,

  /// 没听到人声。
  silent,

  /// 声音没取到。
  noSound,

  /// 识别没跑起来，或者结果存不下。
  broken,

  /// 等着的扩展没有下成。
  noExtension,
}

typedef LyricsMade = ({LyricJob job, LyricOutcome outcome});

typedef AsrStarter =
    AsrRun Function({
      required AsrFiles files,
      required List<String> ffmpeg,
      required void Function(double seconds, double total) onProgress,
    });

/// 在本机听声音生成字幕和歌词。一次做一个，后面的排队；离开页面接着做。
class LyricMaker extends ChangeNotifier {
  LyricMaker({
    required this.extension,
    required this.store,
    required this.sound,
    this.models,
    Future<List<SongLyric>> Function(OnlineSong song, {required bool online})? saved,
    this.listen,
  }) : _saved = saved {
    extension.addListener(_onExtension);
    for (final each in _extensions) {
      each.onRemove = stop;
    }
  }

  /// 正式启动的应用才有；为 null 时各处都不出现「生成」。
  static LyricMaker? instance;

  /// 标准版的扩展，没有它什么都做不了。
  final AppExtension extension;

  /// 另外能选的模型；为 null 时只有标准版。
  final AsrModels? models;
  final GeneratedLyrics store;

  /// 这首歌的声音从哪里取。
  final Future<ResolvedAudio> Function(Track track) sound;
  final Future<List<SongLyric>> Function(OnlineSong song, {required bool online})? _saved;

  /// 测试里换成假的，不真的识别。
  final Future<List<SubtitleCue>?> Function(LyricJob job, ResolvedAudio audio)? listen;

  final _jobs = <LyricJob>[];
  final _made = StreamController<LyricsMade>.broadcast();
  AsrRun? _run;
  Future<void>? _working;
  bool _disposed = false;

  Iterable<AppExtension> get _extensions => models?.extensions.values ?? [extension];

  bool get supported => extension.supported;

  /// 做这个任务要用哪个模型。
  AsrModel modelFor(LyricJob job) => models?.use(video: job.video) ?? AsrModel.sense;

  /// 做完一个（不管成没成）就来一条；取消的不算。
  Stream<LyricsMade> get made => _made.stream;

  LyricJob? jobFor(String key) => _jobs.where((job) => job.key == key).firstOrNull;

  /// 视频能拿来当字幕的歌词，好的在前；[online] 为假时不问本站。
  Future<List<SongLyric>> saved(OnlineSong song, {required bool online}) async =>
      await _saved?.call(song, online: online) ?? [?await store.read(song.key)];

  /// 排上队。扩展还没下好时先等着。
  void request(LyricJob job) {
    if (_disposed || jobFor(job.key) != null) return;
    _jobs.add(job);
    _notify();
    _next();
  }

  void cancel(String key) {
    final job = jobFor(key);
    if (job == null) return;
    _jobs.remove(job);
    if (job.running) _run?.cancel();
    _notify();
  }

  /// 全部停下，等识别的线程真的结束。
  Future<void> stop() async {
    _jobs.clear();
    _run?.cancel();
    _notify();
    await _working;
  }

  void _onExtension() {
    final waiting = _jobs.where((job) => !job.running).toList();
    if (extension.stage == ExtensionStage.failed && waiting.isNotEmpty) {
      _jobs.removeWhere(waiting.contains);
      _tell(waiting.first, LyricOutcome.noExtension);
    }
    _notify();
    _next();
  }

  void _next() {
    if (_disposed || _working != null || !extension.installed || _jobs.isEmpty) return;
    final job = _jobs.first..running = true;
    _working = _make(job).then((outcome) {
      _working = null;
      final wanted = _jobs.remove(job);
      if (wanted && outcome != null) _tell(job, outcome);
      _notify();
      _next();
    });
  }

  /// 取消了是 null。
  Future<LyricOutcome?> _make(LyricJob job) async {
    _notify();
    try {
      final ResolvedAudio audio;
      try {
        audio = await sound(job.track);
      } catch (failure) {
        CrashLog.info('asr', 'no sound: ${failure.runtimeType}');
        return LyricOutcome.noSound;
      }
      if (_gone(job)) return null;
      final lines = await (listen?.call(job, audio) ?? _listen(job, audio));
      if (lines == null || _gone(job)) return null;
      if (lines.isEmpty) return LyricOutcome.silent;
      await store.write(job.key, asrLrc(lines));
      return LyricOutcome.done;
    } on AsrException catch (failure) {
      CrashLog.warn('asr', '$failure');
      return failure.problem == AsrProblem.sound ? LyricOutcome.noSound : LyricOutcome.broken;
    } catch (failure) {
      CrashLog.warn('asr', '$failure');
      return LyricOutcome.broken;
    }
  }

  bool _gone(LyricJob job) => _disposed || !_jobs.contains(job);

  Future<List<SubtitleCue>?> _listen(LyricJob job, ResolvedAudio audio) async {
    final local = audio.uri.scheme == 'file';
    final model = modelFor(job);
    final run = _run = AsrRun.start(
      files: asrFiles(extension, big: model == AsrModel.sense ? null : (model, models!.extensions[model]!.directory.absolute.path)),
      ffmpeg: [
        DspPlaybackEngine.executable('ffmpeg'),
        '-hide_banner', '-nostats', '-loglevel', 'info', '-nostdin', '-threads', '1', //
        ...DspPlaybackEngine.inputArguments(audio.uri, audio.headers),
        '-i', local ? audio.uri.toFilePath() : '${audio.uri}',
      ],
      onProgress: (seconds, total) {
        job.progress = total <= 0 ? null : (seconds / total).clamp(0, 1);
        _notify();
      },
    );
    try {
      return await run.result;
    } finally {
      _run = null;
    }
  }

  void _tell(LyricJob job, LyricOutcome outcome) {
    if (!_disposed) _made.add((job: job, outcome: outcome));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (identical(instance, this)) instance = null;
    extension.removeListener(_onExtension);
    for (final each in _extensions) {
      each.onRemove = null;
    }
    _jobs.clear();
    _run?.cancel();
    _disposed = true;
    unawaited(_made.close());
    super.dispose();
  }
}

/// 下好的扩展里，识别要用的文件。
AsrFiles asrFiles(AppExtension extension, {(AsrModel, String)? big}) => (
  libraries: [for (final library in asrLibraries()) extension.file(library.name).absolute.path],
  folder: extension.directory.absolute.path,
  big: big,
);

/// 把存着的歌词变成字幕。空行是「到这里就不显示了」；整份都没有空行时按字数估一句放多久。
List<SubtitleCue> lyricCues(SongLyric lyric) {
  final blanks = [
    for (final match in RegExp(r'^\[(\d+):(\d\d)[.:](\d{1,3})\]\s*$', multiLine: true).allMatches(lyric.lyric))
      int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!) + int.parse(match.group(3)!.padRight(3, '0')) / 1000,
  ]..sort();
  final lines = lyric.lines;
  return [
    for (final (index, line) in lines.indexed)
      () {
        final start = line.time.inMilliseconds / 1000;
        final text = [line.text, line.translation].where((part) => part.isNotEmpty).join('\n');
        final ends = [
          if (index + 1 < lines.length) lines[index + 1].time.inMilliseconds / 1000,
          ?blanks.where((at) => at > start).firstOrNull,
          if (blanks.isEmpty) start + (2 + line.text.length * .35).clamp(3, 12),
          start + 20,
        ];
        return SubtitleCue(start, ends.reduce((a, b) => a < b ? a : b), text);
      }(),
  ];
}
