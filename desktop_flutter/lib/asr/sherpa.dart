import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'asr_lines.dart';
import 'asr_models.dart';
import 'speech_joiner.dart';

// sherpa-onnx v2.0.4 的 c-api.h。字段的顺序和类型要一模一样，用不到的也得占着位置；
// 全是 0 就是默认值。这几个模型的名字照头文件写。

typedef _Text = Pointer<Utf8>;

final class _One extends Struct {
  external _Text model;
}

final class _Two extends Struct {
  external _Text encoder, decoder;
}

final class _Three extends Struct {
  external _Text a, b, c;
}

final class _Whisper extends Struct {
  external _Text encoder, decoder, language, task;
  @Int32()
  external int tailPaddings, tokenTimestamps, segmentTimestamps;
}

final class _SenseVoice extends Struct {
  external _Text model, language;
  @Int32()
  external int useItn;
}

final class _Moonshine extends Struct {
  external _Text a, b, c, d, e;
}

final class _Canary extends Struct {
  external _Text encoder, decoder, source, target;
  @Int32()
  external int usePnc;
}

final class _Nano extends Struct {
  external _Text encoder, llm, embedding, tokenizer, systemPrompt, userPrompt;
  @Int32()
  external int maxNewTokens;
  @Float()
  external double temperature, topP;
  @Int32()
  external int seed;
  external _Text language;
  @Int32()
  external int itn;
  external _Text hotwords;
}

final class _Qwen extends Struct {
  external _Text frontend, encoder, decoder, tokenizer;
  @Int32()
  external int maxTotalLength, maxNewTokens;
  @Float()
  external double temperature, topP;
  @Int32()
  external int seed;
  external _Text hotwords;
}

final class _Cohere extends Struct {
  external _Text a, b, c;
  @Int32()
  external int usePunctuation, useItn;
}

final class _Model extends Struct {
  external _Three transducer;
  external _One paraformer, nemo;
  external _Whisper whisper;
  external _One tdnn;
  external _Text tokens;
  @Int32()
  external int threads, debug;
  external _Text provider, type, unit, bpe, telespeech;
  external _SenseVoice senseVoice;
  external _Moonshine moonshine;
  external _Two fireRed;
  external _One dolphin, zipformer;
  external _Canary canary;
  external _One wenet, omnilingual, medasr;
  external _Nano nano;
  external _One fireRedCtc;
  external _Qwen qwen;
  external _Cohere cohere;
  external _One wav2vec, kaldi;
}

final class _Recognizer extends Struct {
  @Int32()
  external int sampleRate, featureDim;
  external _Model model;
  external _Text languageModel;
  @Float()
  external double languageScale;
  external _Text method;
  @Int32()
  external int activePaths;
  external _Text hotwords;
  @Float()
  external double hotwordsScore;
  external _Text ruleFsts, ruleFars;
  @Float()
  external double blankPenalty;
  external _Three homophone;
  external _Text graph;
  @Int32()
  external int maxActive;
}

final class _VadModel extends Struct {
  external _Text model;
  @Float()
  external double threshold, minSilence, minSpeech;
  @Int32()
  external int window;
  @Float()
  external double maxSpeech;
}

final class _Vad extends Struct {
  external _VadModel silero;
  @Int32()
  external int sampleRate, threads;
  external _Text provider;
  @Int32()
  external int debug;
  external _VadModel ten;
}

final class _Segment extends Struct {
  @Int64()
  external int start;
  external Pointer<Float> samples;
  @Int32()
  external int count;
}

/// 两个大结构的字节数，测试拿来和 C 那边对。
(int, int) get sherpaSizes => (sizeOf<_Recognizer>(), sizeOf<_Vad>());

/// 识别库用不了，如系统太旧、文件坏了。
class SherpaException implements Exception {
  const SherpaException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 边送声音边切段、识别。会占住当前线程，要在单独的 isolate 里用。
class Sherpa {
  /// [libraries] 按加载的先后排；[folder] 是模型的文件夹，[vad] 是切段用的模型。都是绝对路径。
  Sherpa({required this.model, required List<String> libraries, required String folder, required String vad, required int threads}) {
    DynamicLibrary? library;
    try {
      // 系统目录里可能有旧的 onnxruntime.dll：先按绝对路径把自己的装进来，后面的库就会用这一份
      for (final path in libraries) {
        library = DynamicLibrary.open(path);
      }
      if (Platform.isWindows) _checkRuntime(libraries.first);
    } on ArgumentError catch (failure) {
      throw SherpaException('cannot load: ${failure.message}');
    }
    _bind(library!);
    using((arena) {
      _Text text(String value) => value.toNativeUtf8(allocator: arena);
      final config = arena<_Recognizer>();
      final ref = config.ref
        ..sampleRate = rate
        ..featureDim = 80
        ..method = text('greedy_search');
      ref.model
        ..threads = threads
        ..provider = text('cpu');
      _Text file(String name) => text(p.join(folder, name));
      switch (model) {
        case AsrModel.sense:
          ref.model.tokens = file('tokens.txt');
          ref.model.senseVoice
            ..model = file('model.int8.onnx')
            ..language = text('auto')
            ..useItn = 1;
        case AsrModel.nano:
          ref.model.nano
            ..encoder = file('encoder_adaptor.int8.onnx')
            ..llm = file('llm.int8.onnx')
            ..embedding = file('embedding.int8.onnx')
            ..tokenizer = file('tokenizer')
            ..maxNewTokens = _maxTokens
            ..itn = 1;
        case AsrModel.qwen:
          ref.model.qwen
            ..frontend = file('conv_frontend.onnx')
            ..encoder = file('encoder.int8.onnx')
            ..decoder = file('decoder.int8.onnx')
            ..tokenizer = file('tokenizer')
            ..maxNewTokens = _maxTokens;
      }
      _recognizer = _createRecognizer(config);
      if (_recognizer == nullptr) throw const SherpaException('cannot create the recognizer');
      final detector = arena<_Vad>();
      detector.ref
        ..sampleRate = rate
        ..threads = 1
        ..provider = text('cpu');
      detector.ref.silero
        ..model = text(vad)
        ..threshold = AsrTuning.threshold
        ..minSilence = AsrTuning.minSilence
        ..minSpeech = AsrTuning.minSpeech
        ..window = window
        ..maxSpeech = model.maxSpeech;
      _vad = _createVad(detector, 60);
      if (_vad == nullptr) {
        _destroyRecognizer(_recognizer);
        throw const SherpaException('cannot create the voice detector');
      }
    });
  }

  static const rate = 16000;

  /// 大模型一段最多写多少个字：默认的 128 遇到唱得密的会断在半路。
  static const _maxTokens = 256;

  final AsrModel model;

  /// 一次送多少个采样。
  static const window = 512;

  late final Pointer<Void> _recognizer;
  late final Pointer<Void> _vad;

  /// 送声音用的地方，写满一次 [push] 一次。
  final Pointer<Float> input = calloc<Float>(window);

  late final Pointer<Void> Function(Pointer<_Recognizer>) _createRecognizer;
  late final void Function(Pointer<Void>) _destroyRecognizer;
  late final Pointer<Void> Function(Pointer<Void>) _createStream;
  late final void Function(Pointer<Void>) _destroyStream;
  late final void Function(Pointer<Void>, int, Pointer<Float>, int) _accept;
  late final void Function(Pointer<Void>, Pointer<Void>) _decode;
  late final Pointer<Utf8> Function(Pointer<Void>) _result;
  late final void Function(Pointer<Utf8>) _freeResult;
  late final Pointer<Void> Function(Pointer<_Vad>, double) _createVad;
  late final void Function(Pointer<Void>) _destroyVad;
  late final void Function(Pointer<Void>, Pointer<Float>, int) _feedVad;
  late final int Function(Pointer<Void>) _vadEmpty;
  late final Pointer<_Segment> Function(Pointer<Void>) _vadFront;
  late final void Function(Pointer<Void>) _vadPop;
  late final void Function(Pointer<Void>) _vadFlush;
  late final void Function(Pointer<_Segment>) _freeSegment;

  void _bind(DynamicLibrary library) {
    void Function(Pointer<Void>) simple(String name) =>
        library.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('SherpaOnnx$name');
    _createRecognizer = library.lookupFunction<Pointer<Void> Function(Pointer<_Recognizer>), Pointer<Void> Function(Pointer<_Recognizer>)>('SherpaOnnxCreateOfflineRecognizer');
    _destroyRecognizer = simple('DestroyOfflineRecognizer');
    _createStream = library.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('SherpaOnnxCreateOfflineStream');
    _destroyStream = simple('DestroyOfflineStream');
    _accept = library
        .lookupFunction<Void Function(Pointer<Void>, Int32, Pointer<Float>, Int32), void Function(Pointer<Void>, int, Pointer<Float>, int)>(
          'SherpaOnnxAcceptWaveformOffline',
        );
    _decode = library
        .lookupFunction<Void Function(Pointer<Void>, Pointer<Void>), void Function(Pointer<Void>, Pointer<Void>)>(
          'SherpaOnnxDecodeOfflineStream',
        );
    _result = library.lookupFunction<Pointer<Utf8> Function(Pointer<Void>), Pointer<Utf8> Function(Pointer<Void>)>('SherpaOnnxGetOfflineStreamResultAsJson');
    _freeResult = library.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'SherpaOnnxDestroyOfflineStreamResultJson',
    );
    _createVad = library.lookupFunction<Pointer<Void> Function(Pointer<_Vad>, Float), Pointer<Void> Function(Pointer<_Vad>, double)>(
      'SherpaOnnxCreateVoiceActivityDetector',
    );
    _destroyVad = simple('DestroyVoiceActivityDetector');
    _feedVad = library
        .lookupFunction<Void Function(Pointer<Void>, Pointer<Float>, Int32), void Function(Pointer<Void>, Pointer<Float>, int)>(
          'SherpaOnnxVoiceActivityDetectorAcceptWaveform',
        );
    _vadEmpty = library.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
      'SherpaOnnxVoiceActivityDetectorEmpty',
    );
    _vadFront = library.lookupFunction<Pointer<_Segment> Function(Pointer<Void>), Pointer<_Segment> Function(Pointer<Void>)>('SherpaOnnxVoiceActivityDetectorFront');
    _vadPop = simple('VoiceActivityDetectorPop');
    _vadFlush = simple('VoiceActivityDetectorFlush');
    _freeSegment = library.lookupFunction<Void Function(Pointer<_Segment>), void Function(Pointer<_Segment>)>(
      'SherpaOnnxDestroySpeechSegment',
    );
  }

  /// 进程里要是已经有别处的 onnxruntime.dll，识别库会接到那一份上，版本不对会直接崩溃。
  static void _checkRuntime(String expected) {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final find = kernel.lookupFunction<Pointer<Void> Function(Pointer<Utf16>), Pointer<Void> Function(Pointer<Utf16>)>(
      'GetModuleHandleW',
    );
    final locate = kernel
        .lookupFunction<Uint32 Function(Pointer<Void>, Pointer<Utf16>, Uint32), int Function(Pointer<Void>, Pointer<Utf16>, int)>(
          'GetModuleFileNameW',
        );
    using((arena) {
      final path = arena<Uint16>(4096).cast<Utf16>();
      final length = locate(find('onnxruntime.dll'.toNativeUtf16(allocator: arena)), path, 4096);
      final actual = path.toDartString(length: length);
      String plain(String path) => path.replaceAll('/', r'\').replaceFirst(r'\\?\', '').toLowerCase();
      if (plain(actual) != plain(expected)) throw SherpaException('another onnxruntime is loaded: $actual');
    });
  }

  late final _joiner = SpeechJoiner(rate, model.maxSpeech, (start, sound) => _found.add(_recognize(start, sound)));
  var _found = <AsrPiece>[];

  /// 送出 [input] 里的声音，返回刚好识别完的段。
  List<AsrPiece> push() {
    _joiner.add(input.asTypedList(window));
    _feedVad(_vad, input, window);
    return _take();
  }

  /// 声音送完了，把最后没说完的也识别出来。
  List<AsrPiece> finish() {
    _vadFlush(_vad);
    _collect();
    _joiner.flush();
    return _take();
  }

  List<AsrPiece> _take() {
    _collect();
    final found = _found;
    _found = [];
    return found;
  }

  void _collect() {
    while (_vadEmpty(_vad) == 0) {
      final segment = _vadFront(_vad);
      if (segment == nullptr) break;
      final start = segment.ref.start, count = segment.ref.count;
      _freeSegment(segment);
      _vadPop(_vad);
      _joiner.speech(start, start + count);
    }
  }

  AsrPiece _recognize(int start, Float32List sound) {
    final stream = _createStream(_recognizer);
    final samples = calloc<Float>(sound.length);
    try {
      samples.asTypedList(sound.length).setAll(0, sound);
      _accept(stream, rate, samples, sound.length);
      _decode(_recognizer, stream);
      final text = _result(stream);
      final Object? body;
      try {
        body = text == nullptr ? null : jsonDecode(text.toDartString());
      } finally {
        if (text != nullptr) _freeResult(text);
      }
      final map = body is Map ? body : const {};
      final from = start / rate, to = (start + sound.length) / rate;
      // 大模型没有可靠的逐字时间，先把整段话放着
      if (model != AsrModel.sense) return AsrPiece(from, to, ['${map['text'] ?? ''}'], const [0]);
      return AsrPiece(
        from,
        to,
        [for (final token in map['tokens'] as List? ?? const []) '$token'],
        [for (final time in map['timestamps'] as List? ?? const []) (time as num).toDouble()],
      );
    } finally {
      calloc.free(samples);
      _destroyStream(stream);
    }
  }

  void dispose() {
    _destroyVad(_vad);
    _destroyRecognizer(_recognizer);
    calloc.free(input);
    // 库本身不卸载：它还有自己的线程和全局变量，卸了可能崩溃
  }
}
