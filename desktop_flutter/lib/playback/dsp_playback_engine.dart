import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as paths;

import '../diagnostics/crash_log.dart';
import '../diagnostics/process_tail.dart';
import '../domain/audio_effects.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'pcm_sink.dart';
import 'queued_engine.dart';

/// 专业音效：FFmpeg 解码，自己混音再出声。
class DspPlaybackEngine extends QueuedEngine {
  DspPlaybackEngine({
    OnlineAudioSource? onlineSource,
    PcmSink Function()? sinkFactory,
  }) : _sinkFactory = sinkFactory ?? PcmSink.new,
       super(source: onlineSource);
  final PcmSink Function() _sinkFactory;
  AudioEffects effects = const AudioEffects();
  PcmSink? _sink;
  Process? _process;
  Future<void>? _pump;
  Timer? _ticker;
  Uri? _uri;
  Map<String, String> _headers = const {};
  int _generation = 0;
  int _reportedFaults = 0;
  bool _playing = false;
  bool _buffering = false;
  Duration _offset = Duration.zero;
  Duration _duration = Duration.zero;
  double _volume = 75;
  double _rate = 1;

  @override
  bool get loaded => _sink != null;
  @override
  bool get corePlaying => _playing;
  @override
  bool get coreBuffering => _buffering;
  @override
  Duration get corePosition =>
      _offset +
      Duration(
        microseconds: ((_sink?.playedFrames ?? 0) * 1000000 / 48000).round(),
      );
  @override
  Duration get coreDuration => _duration;

  /// 只有已经解码、等着出声的那一小段；FFmpeg 自己取流，不知道下载速度。
  @override
  Duration get coreBuffered =>
      corePosition + Duration(microseconds: ((_sink?.bufferedSamples ?? 0) / 2 * 1000000 / 48000).round());
  @override
  String get troubleMessage => tr('专业 DSP 播放失败，请检查 FFmpeg、系统音频设备和音源权限。');

  static String executable(String name) {
    final override = switch (name) {
      'ffmpeg' => Platform.environment['NEKOPLAYER_FFMPEG'],
      'ffprobe' => Platform.environment['NEKOPLAYER_FFPROBE'],
      _ => null,
    };
    if (override != null && override.isNotEmpty) {
      return override;
    }
    final filename = '$name${Platform.isWindows ? '.exe' : ''}';
    final bundled = paths.join(
      paths.dirname(Platform.resolvedExecutable),
      'native',
      filename,
    );
    return File(bundled).existsSync() ? bundled : filename;
  }

  bool _watched = false;

  /// 要不要留着最近的声音给频谱看。
  void watchSound(bool on) {
    _watched = on;
    _sink?.watch(on);
  }

  /// 刚刚放出去的 [count] 个采样（单声道 48 kHz）写进 [output]；没有就是 false。
  bool recentSound(Pointer<Int16> output, int count) => _playing && (_sink?.recent(output, count) ?? false);

  List<String> inputOptions(Uri uri) => inputArguments(uri, _headers);

  static List<String> inputArguments(Uri uri, Map<String, String> headers) => [
    '-protocol_whitelist',
    uri.scheme == 'file' ? 'file,pipe' : 'http,https,tcp,tls',
    if (uri.scheme == 'https') ...['-tls_verify', '1'],
    if (uri.scheme != 'file') ...['-rw_timeout', '15000000'],
    if (uri.scheme != 'file' && headers.isNotEmpty) ...[
      '-headers',
      headers.entries
          .map((entry) => '${entry.key}: ${entry.value}\r\n')
          .join(),
    ],
  ];

  Future<Duration> probe(Uri uri) async {
    Process? process;
    ProcessTail? tail;
    try {
      process = await Process.start(executable('ffprobe'), [
        '-v',
        'error',
        '-threads',
        '1',
        ...inputOptions(uri),
        '-show_entries',
        'format=duration',
        '-of',
        'json',
        uri.scheme == 'file' ? uri.toFilePath() : uri.toString(),
      ], runInShell: false);
      tail = ProcessTail(process.stderr);
      final bytes = <int>[];
      await for (final chunk in process.stdout.timeout(
        const Duration(seconds: 15),
      )) {
        if (bytes.length + chunk.length > 16384) return Duration.zero;
        bytes.addAll(chunk);
      }
      final code = await process.exitCode;
      if (code != 0) {
        CrashLog.warn(
          'ffprobe',
          'ffprobe exited with $code: ${await tail.settled()}',
        );
        return Duration.zero;
      }
      final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final seconds = double.tryParse(
        (body['format'] as Map?)?['duration']?.toString() ?? '',
      );
      return seconds != null && seconds.isFinite && seconds > 0
          ? Duration(microseconds: (seconds * 1000000).round())
          : Duration.zero;
    } catch (failure) {
      CrashLog.warn('ffprobe', 'probe failed: $failure ${tail?.text ?? ''}');
      return Duration.zero;
    } finally {
      process?.kill();
    }
  }

  Future<void> _stop() async {
    _generation++;
    _ticker?.cancel();
    _ticker = null;
    final process = _process;
    _process = null;
    process?.kill();
    if (process != null) {
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        process.kill(ProcessSignal.sigkill);
      }
    }
    try {
      await _pump;
    } catch (failure, stack) {
      CrashLog.error('dsp', 'Pump failed', error: failure, stack: stack);
    }
    _pump = null;
    _sink?.dispose();
    _sink = null;
  }

  /// 换回普通播放时用：停下来，记着放到哪。
  Future<void> stop() {
    giveUp();
    return serialize(() async {
      halt();
      await _stop();
      _playing = false;
      _buffering = false;
      notifyListeners();
    });
  }

  @override
  Future<void> unload() async {
    await _stop();
    _uri = null;
    _offset = Duration.zero;
    _duration = Duration.zero;
    _playing = false;
    _buffering = false;
  }

  @override
  Future<void> load(ResolvedAudio audio, Opening opening) async {
    if (audio.headers.entries.any(
      (entry) =>
          !RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$").hasMatch(entry.key) ||
          entry.value.contains(RegExp(r'[\r\n]')),
    )) {
      throw AudioUnavailableException(tr('音频请求头无效。'));
    }
    final previous = _headers;
    _headers = audio.headers;
    try {
      await _start(audio.uri, opening);
    } catch (_) {
      _headers = previous;
      rethrow;
    }
  }

  /// 解码出声音来了才换掉原来的，打不开时原来的接着放。
  Future<void> _start(Uri uri, Opening opening) async {
    final offset = opening.start;
    PcmSink? pendingSink;
    Process? pendingProcess;
    ProcessTail? tail;
    StreamIterator<List<int>>? stream;
    _buffering = true;
    notifyListeners();
    try {
      pendingProcess = await Process.start(executable('ffmpeg'), [
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-threads',
        '1',
        ...inputOptions(uri),
        '-ss',
        '${offset.inMicroseconds / 1000000}',
        '-i',
        uri.scheme == 'file' ? uri.toFilePath() : uri.toString(),
        '-vn',
        '-sn',
        '-dn',
        '-threads',
        '1',
        '-filter_threads',
        '1',
        '-f',
        's16le',
        '-acodec',
        'pcm_s16le',
        '-ar',
        '48000',
        '-ac',
        '2',
        'pipe:1',
      ], runInShell: false);
      tail = ProcessTail(pendingProcess.stderr);
      stream = StreamIterator(pendingProcess.stdout);
      if (!await opening.until(stream.moveNext().timeout(const Duration(seconds: 20)))) {
        throw       MusicSearchException(tr('FFmpeg 未解码出音频；请确认音源可播放。'));
      }
      final duration = _uri == uri && _duration > Duration.zero
          ? _duration
          : await opening.until(probe(uri));
      if (disposed) return;
      // Release the previous audio device before opening the next one so two
      // devices are never alive at once.
      await _stop();
      if (disposed) return;
      pendingSink = _sinkFactory();
      pendingSink.configure(effects);
      pendingSink.volume(_volume / 100);
      pendingSink.speed(_rate);
      final sink = pendingSink;
      final process = pendingProcess;
      final input = stream;
      pendingSink = null;
      pendingProcess = null;
      stream = null;
      _sink = sink;
      _process = process;
      _uri = uri;
      _offset = offset;
      _duration = duration;
      _playing = opening.play;
      _buffering = false;
      sink.pause(!opening.play);
      if (_watched) sink.watch(true);
      final generation = _generation;
      _pump = _consume(input, process, sink, generation, tail);
      _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (disposed) return;
        _buffering = _playing && sink.bufferedSamples == 0;
        final faults = sink.faults;
        if (faults > _reportedFaults) {
          _reportedFaults = faults;
          CrashLog.error(
            'dsp',
            'Audio callback raised an exception ($faults total); '
                'native DSP produced silence for the affected buffers',
          );
        }
        notifyListeners();
      });
    } on OpeningCancelled {
      _buffering = false;
      rethrow;
    } catch (failure) {
      _buffering = false;
      if (pendingProcess != null) {
        CrashLog.error(
          'ffmpeg',
          'DSP start failed: $failure\nffmpeg stderr tail: ${await tail?.settled() ?? ''}',
        );
      }
      if (_sink == null) {
        // The previous session was already torn down above.
        _playing = false;
        _ticker?.cancel();
        _ticker = null;
      }
      rethrow;
    } finally {
      pendingProcess?.kill();
      await stream?.cancel();
      pendingSink?.dispose();
    }
  }

  Future<void> _consume(
    StreamIterator<List<int>> input,
    Process process,
    PcmSink sink,
    int generation,
    ProcessTail tail,
  ) async {
    final buffer = calloc<Int16>(32768);
    var carry = <int>[];
    try {
      do {
        if (disposed || generation != _generation) return;
        final bytes = carry.isEmpty
            ? input.current
            : [...carry, ...input.current];
        final usable = bytes.length - bytes.length % 4;
        carry = bytes.sublist(usable);
        var offset = 0;
        while (offset < usable && !disposed && generation == _generation) {
          final count = (usable - offset).clamp(0, 65536);
          buffer
              .cast<Uint8>()
              .asTypedList(count)
              .setRange(0, count, bytes, offset);
          var written = 0;
          while (written < count ~/ 2 &&
              !disposed &&
              generation == _generation) {
            final accepted = sink.write(buffer + written, count ~/ 2 - written);
            if (accepted < 0) throw StateError('Invalid PCM frame');
            written += accepted;
            if (accepted == 0) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
          }
          offset += count;
        }
      } while (await input.moveNext());
      if (disposed || generation != _generation) return;
      final code = await process.exitCode;
      if (code != 0 || carry.isNotEmpty) {
        CrashLog.error(
          'ffmpeg',
          'ffmpeg exited with $code (partial frame bytes: ${carry.length})\n'
              'ffmpeg stderr tail: ${await tail.settled()}',
        );
        throw       MusicSearchException(tr('FFmpeg 解码中断，请重新播放。'));
      }
      // 断网时 FFmpeg 也算正常退出，只在报错里说
      final broken = _uri?.scheme != 'file' && (await tail.settled()).contains('Error during demuxing');
      while (sink.bufferedSamples > 0 &&
          !disposed &&
          generation == _generation) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (disposed || generation != _generation) return;
      _playing = false;
      _buffering = false;
      _ticker?.cancel();
      notifyListeners();
      ended(broken ? MusicSearchException(tr('FFmpeg 解码中断，请重新播放。')) : null);
    } catch (failure, stack) {
      if (!disposed && generation == _generation) {
        if (failure is! MusicSearchException) {
          CrashLog.error(
            'dsp',
            'Decode pump failed\nffmpeg stderr tail: ${tail.text}',
            error: failure,
            stack: stack,
          );
        }
        _playing = false;
        _buffering = false;
        sink.pause(true);
        _ticker?.cancel();
        notifyListeners();
        ended(failure is MusicSearchException ? failure : MusicSearchException(tr('音频解码中断，请重试。')));
      }
    } finally {
      await input.cancel();
      calloc.free(buffer);
    }
  }

  void configure(AudioEffects value) {
    effects = value;
    try {
      _sink?.configure(value);
    } catch (failure, stack) {
      CrashLog.error(
        'dsp',
        'Applying DSP settings failed',
        error: failure,
        stack: stack,
      );
      rethrow;
    }
  }

  @override
  Future<void> setPlaying(bool play) async {
    _playing = play;
    _sink?.pause(!play);
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration position) async {
    if (_uri case final uri?) await _start(uri, Opening(position, _playing));
  }

  @override
  Future<void> setVolume(double value) async {
    _volume = value.clamp(0, 100);
    _sink?.volume(_volume / 100);
  }

  @override
  Future<void> setRate(double value) async {
    _rate = value.clamp(.5, 2);
    _sink?.speed(_rate);
  }

  @override
  void dispose() {
    disposed = true;
    giveUp();
    _generation++;
    _ticker?.cancel();
    _ticker = null;
    // Tear down synchronously: the queued _stop below may never get to run.
    _process?.kill(ProcessSignal.sigkill);
    _sink?.dispose();
    _sink = null;
    unawaited(
      settled
          .then((_) => _stop())
          .catchError(
            (Object failure, StackTrace stack) => CrashLog.error(
              'dsp',
              'Dispose cleanup failed',
              error: failure,
              stack: stack,
            ),
          ),
    );
    super.dispose();
  }
}
