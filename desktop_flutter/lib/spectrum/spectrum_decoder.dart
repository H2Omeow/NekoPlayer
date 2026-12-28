import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'spectrum_analyzer.dart';

/// 普通播放时声音由 mpv 直接送去声卡，拿不到。这里用 FFmpeg 把同一首歌另外解一遍，只算频谱、不出声。
///
/// 解码和计算都在单独的线程里，不占界面；算好的频谱按歌曲里的时间存着，一分钟约 190 KB，
/// 画的时候按正在放的位置去取，拖动、变速都对得上。
class SpectrumDecoder {
  SpectrumDecoder._(this.start);

  static const sampleRate = 24000;
  static const framesPerSecond = 50;
  static const _hop = sampleRate ~/ framesPerSecond;

  /// 从歌里的什么位置开始算的。
  final Duration start;
  final _frames = BytesBuilder(copy: false);
  Uint8List _ready = Uint8List(0);
  int _count = 0;
  bool finished = false;

  /// 一点都没解出来：没有 FFmpeg、地址失效之类。
  bool get failed => finished && _count == 0;
  final _port = ReceivePort();
  SendPort? _control;
  bool _disposed = false;

  /// 算到了歌里的什么位置。
  Duration get end => start + Duration(milliseconds: _count * 1000 ~/ framesPerSecond);

  /// [arguments] 是 FFmpeg 的输入部分；[paced] 时不一口气取完，免得和正在放的抢网速。
  static SpectrumDecoder open(
    String executable,
    List<String> Function(Duration start) arguments, {
    required Duration start,
    bool paced = false,
  }) {
    final decoder = SpectrumDecoder._(start);
    decoder._port.listen(decoder._receive);
    unawaited(
      Isolate.spawn(_run, (
        decoder._port.sendPort,
        [executable, ...arguments(start), '-vn', '-sn', '-dn', '-f', 's16le', '-acodec', 'pcm_s16le', '-ar', '$sampleRate', '-ac', '1', 'pipe:1'],
        paced,
      ), errorsAreFatal: true, onError: decoder._port.sendPort, onExit: decoder._port.sendPort).then((_) {}, onError: (Object _) {
        decoder._receive(null);
      }),
    );
    return decoder;
  }

  void _receive(Object? message) {
    switch (message) {
      case final SendPort port:
        _control = port;
        if (_disposed) port.send(null);
      case final TransferableTypedData data:
        if (_disposed) return;
        final bytes = data.materialize().asUint8List();
        _frames.add(bytes);
        _count += bytes.length ~/ spectrumBands;
      case final List<Object?> _: // 线程里出错了，后面还会来一个 null
      case null:
        finished = true;
        _port.close();
    }
  }

  /// 歌放到 [position] 时的频谱；还没算到就是 false。
  bool read(Duration position, Float64List out) {
    final place = (position - start).inMicroseconds * framesPerSecond / 1000000;
    if (place < 0 || _count < 2) return false;
    final frame = place.floor();
    if (frame + 1 >= _count) return false;
    if (_ready.length < _count * spectrumBands) {
      // 只有新来了数据才重新拼一次
      if ((frame + 2) * spectrumBands > _ready.length) _ready = _frames.toBytes();
    }
    final part = place - frame;
    final at = frame * spectrumBands;
    for (var band = 0; band < spectrumBands; band++) {
      final now = _ready[at + band];
      out[band] = (now + (_ready[at + band + spectrumBands] - now) * part) / 255;
    }
    return true;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _control?.send(null);
    if (finished) _port.close();
  }

  static Future<void> _run((SendPort, List<String>, bool) task) async {
    final (out, command, paced) = task;
    final control = ReceivePort();
    out.send(control.sendPort);
    Process? process;
    var stopped = false;
    control.listen((_) {
      stopped = true;
      process?.kill(ProcessSignal.sigkill);
    });
    try {
      process = await Process.start(command.first, command.sublist(1), runInShell: false);
      if (stopped) process.kill(ProcessSignal.sigkill);
      unawaited(process.stderr.drain<void>().catchError((Object _) {}));
      final analyzer = SpectrumAnalyzer(sampleRate);
      final window = Int16List(analyzer.size);
      // 每一格的中间对着它的时刻：先垫半个窗口的静音
      final pending = Int16List(analyzer.size + _hop);
      var filled = analyzer.size ~/ 2;
      final bands = Float64List(spectrumBands);
      final batch = BytesBuilder();
      final clock = Stopwatch()..start();
      var frames = 0;
      int? odd;
      void frame() {
        window.setRange(0, analyzer.size, pending);
        analyzer.analyze(window, bands);
        batch.add([for (final band in bands) (band * 255).round()]);
        pending.setRange(0, filled - _hop, pending, _hop);
        filled -= _hop;
        frames++;
      }

      void flush() {
        if (batch.isNotEmpty) out.send(TransferableTypedData.fromList([batch.takeBytes()]));
      }

      await for (final chunk in process.stdout) {
        var index = 0;
        if (odd != null && chunk.isNotEmpty) {
          pending[filled++] = (odd | chunk[0] << 8).toSigned(16);
          index = 1;
          odd = null;
          if (filled >= analyzer.size) frame();
        }
        for (; index + 1 < chunk.length; index += 2) {
          pending[filled++] = (chunk[index] | chunk[index + 1] << 8).toSigned(16);
          if (filled >= analyzer.size) frame();
        }
        if (index < chunk.length) odd = chunk[index];
        if (batch.length >= spectrumBands * 10) flush();
        // 先备好 15 秒，之后最多按 4 倍速往前算
        while (paced && !stopped && frames > framesPerSecond * (15 + 4 * clock.elapsed.inSeconds)) {
          flush();
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        if (stopped) break;
      }
      // 结尾不够一个窗口，补静音
      if (!stopped && frames > 0) {
        pending.fillRange(filled, analyzer.size, 0);
        filled = analyzer.size;
        frame();
      }
      flush();
    } on ProcessException {
      // 没有 FFmpeg
    } finally {
      process?.kill(ProcessSignal.sigkill);
      control.close();
    }
  }
}
