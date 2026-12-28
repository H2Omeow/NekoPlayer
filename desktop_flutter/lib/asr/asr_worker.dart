import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../domain/lyric_aligner.dart' show SubtitleCue;
import 'asr_borrow.dart';
import 'asr_lines.dart';
import 'asr_models.dart';
import 'sherpa.dart';

enum AsrProblem {
  /// 识别库装不进来。
  engine,

  /// 声音没取到，或者没取完整。
  sound,
}

class AsrException implements Exception {
  const AsrException(this.problem, [this.detail = '']);
  final AsrProblem problem;
  final String detail;
  @override
  String toString() => '${problem.name}: $detail';
}

/// 识别要用的文件，都是绝对路径。[folder] 是标准版的，[big] 是选了大模型时那个模型和它的文件夹。
typedef AsrFiles = ({List<String> libraries, String folder, (AsrModel, String)? big});

/// 在单独的线程里边解码边识别，做完就释放。
class AsrRun {
  AsrRun._(this.onProgress);

  /// 听到第几秒了；[total] 是整段多长，不知道时为 0。
  final void Function(double seconds, double total) onProgress;
  final _result = Completer<List<SubtitleCue>?>();
  final _port = ReceivePort();
  SendPort? _control;
  bool _cancelled = false;
  Object? _outcome;

  /// 取消后是 null；没听到人声是空的；出错时抛出 [AsrException]。这时线程已经结束，内存也放掉了。
  Future<List<SubtitleCue>?> get result => _result.future;

  /// [ffmpeg] 是程序和它的输入部分。
  static AsrRun start({
    required AsrFiles files,
    required List<String> ffmpeg,
    required void Function(double seconds, double total) onProgress,
    int? threads,
  }) {
    final run = AsrRun._(onProgress);
    run._port.listen(run._receive);
    unawaited(
      Isolate.spawn(
        _work,
        (run._port.sendPort, files, ffmpeg, threads ?? (Platform.numberOfProcessors ~/ 2).clamp(1, 4)),
        onError: run._port.sendPort,
        onExit: run._port.sendPort,
        debugName: 'asr',
      ).then<void>((_) {}, onError: (Object error) {
        run._outcome = AsrException(AsrProblem.engine, '$error');
        run._receive(null);
      }),
    );
    return run;
  }

  void _receive(Object? message) {
    switch (message) {
      case final SendPort port:
        _control = port;
        if (_cancelled) port.send(null);
      case (final double seconds, final double total):
        if (!_cancelled) onProgress(seconds, total);
      case final List<SubtitleCue> lines:
        _outcome = lines;
      case final AsrException failure:
        _outcome = failure;
      case final List<Object?> crash: // 线程里没接住的错误
        _outcome = AsrException(AsrProblem.engine, '${crash.first}');
      case null:
        _port.close();
        if (_result.isCompleted) return;
        final outcome = _outcome;
        if (_cancelled) {
          _result.complete(null);
        } else if (outcome is List<SubtitleCue>) {
          _result.complete(outcome);
        } else {
          _result.completeError(outcome ?? const AsrException(AsrProblem.engine, 'stopped early'));
        }
    }
  }

  void cancel() {
    _cancelled = true;
    _control?.send(null);
  }
}

Future<void> _work((SendPort, AsrFiles, List<String>, int) task) async {
  final (out, files, ffmpeg, threads) = task;
  final control = ReceivePort();
  out.send(control.sendPort);
  final work = _Work(out, files, threads);
  control.listen((_) => work.stop());
  try {
    // 先让取消的消息有机会进来
    await Future<void>.delayed(Duration.zero);
    final lines = await work.run(ffmpeg);
    if (lines != null) out.send(lines);
  } on AsrException catch (failure) {
    out.send(failure);
  } on SherpaException catch (failure) {
    out.send(AsrException(AsrProblem.engine, failure.message));
  } on ProcessException catch (failure) {
    out.send(AsrException(AsrProblem.sound, failure.message));
  } finally {
    await work.close();
    control.close();
  }
}

class _Work {
  _Work(this.out, this.files, this.threads);

  final SendPort out;
  final AsrFiles files;
  final int threads;

  /// 用大模型时，标准版先听的那一遍占进度的几成。
  static const _first = .15;

  Process? _process;
  Sherpa? _sherpa;
  Directory? _temporary;
  bool _stopped = false;
  double _told = 0;

  void stop() {
    _stopped = true;
    _process?.kill(ProcessSignal.sigkill);
  }

  Future<void> close() async {
    _process?.kill(ProcessSignal.sigkill);
    _sherpa?.dispose();
    try {
      await _temporary?.delete(recursive: true);
    } on FileSystemException {
      // 留给系统清理
    }
  }

  void _tell(double seconds, double total) {
    if (seconds - _told >= 1) out.send((_told = seconds, total));
  }

  /// 停下了是 null。
  Future<List<SubtitleCue>?> run(List<String> ffmpeg) async {
    if (_stopped) return null;
    final big = files.big;
    final folder = big == null ? null : _temporary = await Directory.systemTemp.createTemp('neko-asr');
    final sound = folder == null ? null : File(p.join(folder.path, 'sound.pcm'));
    // 声音可能是从网上取的，要听两遍的话先存下来
    final output = await sound?.open(mode: FileMode.write);
    final List<AsrPiece>? pieces;
    var total = 0.0, length = 0.0;
    try {
      final process = _process = await Process.start(ffmpeg.first, [
        ...ffmpeg.skip(1),
        '-vn', '-sn', '-dn', '-f', 'f32le', '-acodec', 'pcm_f32le', '-ar', '${Sherpa.rate}', '-ac', '1', 'pipe:1', //
      ]);
      if (_stopped) process.kill(ProcessSignal.sigkill);
      final notes = StringBuffer();
      final errors = process.stderr.listen((chunk) {
        if (notes.length > 16384) return;
        notes.write(String.fromCharCodes(chunk));
        if (total == 0) total = ffmpegDuration('$notes');
      }, onError: (Object _) {});
      Stream<List<int>> kept() async* {
        await for (final chunk in process.stdout) {
          await output?.writeFrom(chunk);
          yield chunk;
        }
      }

      pieces = await _listen(
        AsrModel.sense,
        files.folder,
        kept(),
        (seconds) => _tell(total > 0 && big != null ? seconds * _first : seconds, total),
        // 网断了 FFmpeg 有时也算正常结束，拿半首的歌词来用不如重来
        (seconds) async {
          length = seconds;
          final code = await process.exitCode;
          await errors.cancel();
          if (code != 0 || seconds == 0) throw AsrException(AsrProblem.sound, 'ffmpeg exit $code');
          if (seconds < total * .9 - 3) throw AsrException(AsrProblem.sound, 'only ${seconds.round()} of ${total.round()} s');
        },
      );
    } finally {
      await output?.close();
    }
    if (pieces == null) return null;
    final lines = cleanAsrLines([for (final piece in pieces) ...asrLines(piece)]);
    // 没有人声的，大模型反而会编出话来
    if (big == null || lines.isEmpty) return lines;
    final (model, place) = big;
    final better = await _listen(
      model,
      place,
      sound!.openRead(),
      (seconds) => _tell(length * _first + seconds * (1 - _first), length),
      (_) async {},
    );
    if (better == null) return null;
    final heard = heardChars(pieces);
    return cleanAsrLines([
      for (final piece in better) ...asrLines(borrowTimes(piece.start, piece.end, piece.tokens.join(), heard)),
    ]);
  }

  /// 用一个模型从头听到尾，听完就放掉它占的内存。[ended] 在声音送完时核对，参数是听了多少秒。
  Future<List<AsrPiece>?> _listen(
    AsrModel model,
    String folder,
    Stream<List<int>> sound,
    void Function(double seconds) heard,
    Future<void> Function(double seconds) ended,
  ) async {
    final sherpa = _sherpa = Sherpa(
      model: model,
      libraries: files.libraries,
      folder: folder,
      vad: p.join(files.folder, 'silero_vad.onnx'),
      threads: threads,
    );
    final input = sherpa.input.cast<Uint8>().asTypedList(Sherpa.window * 4);
    final pieces = <AsrPiece>[];
    var filled = 0, windows = 0;
    double seconds() => windows * Sherpa.window / Sherpa.rate;
    await for (final chunk in sound) {
      if (_stopped) return null;
      for (var at = 0; at < chunk.length;) {
        final count = min(input.length - filled, chunk.length - at);
        input.setRange(filled, filled + count, chunk, at);
        filled += count;
        at += count;
        if (filled < input.length) continue;
        filled = 0;
        windows++;
        pieces.addAll(sherpa.push());
      }
      heard(seconds());
      // 让取消的消息有机会进来：从文件读时中间没有别的停顿
      await Future<void>.delayed(Duration.zero);
    }
    if (_stopped) return null;
    if (filled > 0) {
      input.fillRange(filled, input.length, 0);
      windows++;
      pieces.addAll(sherpa.push());
    }
    await ended(seconds());
    pieces.addAll(sherpa.finish());
    sherpa.dispose();
    _sherpa = null;
    return pieces;
  }
}

/// 从 FFmpeg 开头打印的信息里读出总时长，单位秒；没有写就是 0。
double ffmpegDuration(String notes) {
  final match = RegExp(r'Duration: (\d+):(\d\d):(\d\d(?:\.\d+)?)').firstMatch(notes);
  if (match == null) return 0;
  return int.parse(match.group(1)!) * 3600 + int.parse(match.group(2)!) * 60 + double.parse(match.group(3)!);
}
