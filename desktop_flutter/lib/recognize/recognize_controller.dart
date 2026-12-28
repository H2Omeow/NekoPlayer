import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../i18n/tr.dart';
import 'song_fingerprint.dart';
import 'song_recognizer.dart';
import 'sound_recorder.dart';

enum RecognizeStage { idle, opening, waiting, listening, found, missed, failed }

/// 听歌识曲：一边录一边算声纹，录到第 4、8、12 秒各问一次，认出来就停。
class RecognizeController extends ChangeNotifier {
  RecognizeController({
    SongRecognizer? recognizer,
    this.open = NativeRecorder.open,
    this.hush,
    Future<String?> Function()? read,
    Future<void> Function(String)? write,
    this.tick = const Duration(milliseconds: 100),
  }) : recognizer = recognizer ?? SongRecognizer(),
       _read = read ?? (() => SharedPreferencesAsync().getString(key)),
       _write = write ?? ((value) => SharedPreferencesAsync().setString(key, value));

  static const key = 'nekoplayer.flutter.recognized.v1';
  static const maxHistory = 50;
  static const _askAt = [4000, 8000, 12000];

  /// 比这还轻的当成没有声音。
  static const _quiet = 60;

  final SongRecognizer recognizer;
  final Future<SoundRecorder?> Function(SoundSource source) open;

  /// 用麦克风听时先把自己正在放的歌停下，返回的函数用来接着放；没在放返回 null。
  final VoidCallback? Function()? hush;
  final Duration tick;
  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;

  SoundSource source = SoundSource.computer;
  RecognizeStage stage = RecognizeStage.idle;

  /// 没认出来或出错时的说明。
  String message = '';
  RecognizedSong? song;
  List<RecognizedSong> history = const [];

  /// 现在有多响，0 到 1，只给动画用。
  final level = ValueNotifier<double>(0);

  /// 录了多少，0 到 1。
  final progress = ValueNotifier<double>(0);

  int _run = 0;
  bool _disposed = false;

  bool get busy => switch (stage) {
    RecognizeStage.opening || RecognizeStage.waiting || RecognizeStage.listening => true,
    _ => false,
  };

  Future<void> load() async {
    try {
      final saved = jsonDecode(await _read() ?? '{}');
      if (_disposed || saved is! Map) return;
      if (saved['source'] == SoundSource.microphone.name) source = SoundSource.microphone;
      final songs = saved['songs'];
      if (songs is List) history = [for (final item in songs) ?RecognizedSong.fromJson(item)].take(maxHistory).toList();
      notifyListeners();
    } catch (_) {
      // 读不出来就当没有
    }
  }

  void _save() => unawaited(
    _write(jsonEncode({'source': source.name, 'songs': history})).catchError((Object _) {}),
  );

  void choose(SoundSource value) {
    if (value == source) return;
    stop();
    source = value;
    _save();
    notifyListeners();
  }

  Future<void> start() async {
    final run = ++_run;
    song = null;
    message = '';
    level.value = 0;
    progress.value = 0;
    _go(RecognizeStage.opening);
    final from = source;
    final resume = from == SoundSource.microphone ? hush?.call() : null;
    SoundRecorder? recorder;
    try {
      recorder = await open(from);
      if (run != _run) return;
      if (recorder == null) {
        throw RecognizeException(from == SoundSource.microphone ? tr('打不开麦克风，检查一下有没有接好、有没有允许使用') : tr('录不到这台电脑放的声音，可以改用麦克风'));
      }
      _go(RecognizeStage.waiting);
      final found = await _listen(run, recorder);
      if (run != _run) return;
      if (found == null) {
        _go(RecognizeStage.missed);
      } else {
        song = found;
        history = [found, ...history.where((old) => !old.sameSong(found))].take(maxHistory).toList();
        _save();
        _go(RecognizeStage.found);
      }
    } on RecognizeException catch (failure) {
      if (run != _run) return;
      message = failure.message;
      _go(RecognizeStage.failed);
    } catch (_) {
      if (run != _run) return;
      message = tr('录音中断了，再试一次');
      _go(RecognizeStage.failed);
    } finally {
      if (recorder != null) unawaited(recorder.close().catchError((Object _) {}));
      resume?.call();
      if (run == _run && !_disposed) level.value = 0;
    }
  }

  Future<RecognizedSong?> _listen(int run, SoundRecorder recorder) async {
    final fingerprint = SongFingerprint();
    RecognizedSong? found;
    RecognizeException? problem;
    var asked = 0;
    var waiting = 0;
    var started = false;
    // 有声音以前最多等 10 秒，有声音以后最多录 16 秒
    var left = const Duration(seconds: 10);
    while (true) {
      await Future<void>.delayed(tick);
      if (run != _run) return null;
      if (found != null) return found;
      if (problem != null && (problem!.busy || asked == _askAt.length && waiting == 0)) throw problem!;
      if (asked == _askAt.length) {
        if (waiting == 0) return null;
        continue;
      }
      final samples = recorder.read();
      if (samples == null) throw RecognizeException(tr('录音中断了，再试一次'));
      left -= tick;
      final loudest = samples.fold(0, (most, sample) => max(most, sample.abs()));
      if (!started) {
        if (loudest < _quiet) {
          if (left > Duration.zero) continue;
          throw RecognizeException(source == SoundSource.microphone ? tr('没听到声音，检查一下麦克风') : tr('这台电脑现在没有在放声音'));
        }
        started = true;
        left = const Duration(seconds: 16);
        _go(RecognizeStage.listening);
      }
      fingerprint.add(samples);
      level.value = _loudness(samples);
      progress.value = min(1, fingerprint.milliseconds / _askAt.last);
      // 放到一半停了，录不满也用手上的问最后一次
      final due = fingerprint.milliseconds >= _askAt[asked] || left <= Duration.zero;
      if (!due) continue;
      asked = left <= Duration.zero ? _askAt.length : asked + 1;
      if (fingerprint.peakCount < 10) continue;
      waiting++;
      unawaited(
        recognizer
            .ask(fingerprint)
            .then(
              (song) {
                found ??= song;
                problem = null;
              },
              onError: (Object error) {
                problem = error is RecognizeException ? error : RecognizeException(tr('连不上识别服务，检查一下网络'));
              },
            )
            .whenComplete(() => waiting--),
      );
    }
  }

  static double _loudness(Int16List samples) {
    if (samples.isEmpty) return 0;
    var sum = 0.0;
    for (final sample in samples) {
      sum += sample * sample;
    }
    final decibels = 10 * log(sum / samples.length / (32768 * 32768) + 1e-9) / ln10;
    return ((decibels + 50) / 45).clamp(0.0, 1.0);
  }

  void stop() {
    if (!busy) return;
    _run++;
    level.value = 0;
    progress.value = 0;
    _go(RecognizeStage.idle);
  }

  void remove(RecognizedSong item) => restore([...history.where((old) => !identical(old, item))]);

  void clearHistory() => restore(const []);

  /// 换成这些，清空以后反悔时用。
  void restore(List<RecognizedSong> songs) {
    history = songs;
    _save();
    notifyListeners();
  }

  void _go(RecognizeStage next) {
    if (_disposed) return;
    stage = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    level.dispose();
    progress.dispose();
    super.dispose();
  }
}
