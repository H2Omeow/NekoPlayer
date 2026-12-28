import 'dart:math';
import 'dart:typed_data';

/// 频谱分成多少段。段数固定，画多少条由外面在这些段之间取。
const spectrumBands = 64;

/// 一小段声音里高低音各有多响。安卓的 SpectrumAnalyzer.kt 是同一套算法，两边用同一份测试数据核对，改一边要一起改。
class SpectrumAnalyzer {
  SpectrumAnalyzer(this.sampleRate) : size = sampleRate > 32000 ? 2048 : 1024 {
    for (var index = 0; index < size; index++) {
      _window[index] = .5 - .5 * cos(2 * pi * index / size);
    }
    for (var index = 0; index < size ~/ 2; index++) {
      _cos[index] = cos(2 * pi * index / size);
      _sin[index] = -sin(2 * pi * index / size);
    }
    var bits = 0;
    while (1 << bits < size) {
      bits++;
    }
    for (var index = 0; index < size; index++) {
      var reversed = 0;
      for (var bit = 0; bit < bits; bit++) {
        if (index & (1 << bit) != 0) reversed |= 1 << (bits - 1 - bit);
      }
      _order[index] = reversed;
    }
  }

  static const lowest = 40.0;
  static const highest = 12000.0;

  final int sampleRate;

  /// 一次要多少个采样，约 43 毫秒。
  final int size;
  late final _window = Float64List(size);
  late final _cos = Float64List(size ~/ 2);
  late final _sin = Float64List(size ~/ 2);
  late final _order = Int32List(size);
  late final _real = Float64List(size);
  late final _imaginary = Float64List(size);
  late final _loudness = Float64List(size ~/ 2);

  /// 第 [band] 段从多少赫兹开始；低音分得细，高音分得粗，和耳朵听到的差不多。
  static double edge(int band) => lowest * pow(highest / lowest, band / spectrumBands);

  /// [samples] 是单声道，正好 [size] 个；结果写进 [out]，每段 0 到 1。
  void analyze(Int16List samples, Float64List out) {
    for (var index = 0; index < size; index++) {
      final from = _order[index];
      _real[index] = samples[from] / 32768 * _window[from];
      _imaginary[index] = 0;
    }
    for (var half = 1; half < size; half *= 2) {
      final stride = size ~/ (half * 2);
      for (var start = 0; start < size; start += half * 2) {
        for (var offset = 0; offset < half; offset++) {
          final a = start + offset;
          final b = a + half;
          final c = _cos[offset * stride];
          final s = _sin[offset * stride];
          final real = _real[b] * c - _imaginary[b] * s;
          final imaginary = _real[b] * s + _imaginary[b] * c;
          _real[b] = _real[a] - real;
          _imaginary[b] = _imaginary[a] - imaginary;
          _real[a] += real;
          _imaginary[a] += imaginary;
        }
      }
    }
    final bins = size ~/ 2;
    for (var bin = 0; bin < bins; bin++) {
      // 满音量的正弦波正好是 1
      _loudness[bin] = sqrt(_real[bin] * _real[bin] + _imaginary[bin] * _imaginary[bin]) * 4 / size;
    }
    final width = sampleRate / size;
    for (var band = 0; band < spectrumBands; band++) {
      final low = edge(band);
      final high = edge(band + 1);
      final middle = sqrt(low * high);
      if (middle / width >= bins - 1) {
        out[band] = 0;
        continue;
      }
      // 低音那几段比一格还窄，在两格之间取
      final at = middle / width;
      final whole = at.floor();
      var peak = _loudness[whole] + (_loudness[whole + 1] - _loudness[whole]) * (at - whole);
      for (var bin = (low / width).ceil(); bin * width < high && bin < bins; bin++) {
        if (_loudness[bin] > peak) peak = _loudness[bin];
      }
      // 音乐里音越高越弱，每高八度补 3 分贝，高音才看得见
      final decibels = 20 * log(peak + 1e-9) / ln10 + 3 * log(middle / 1000) / ln2;
      out[band] = ((decibels + 66) / 60).clamp(0.0, 1.0);
    }
  }
}
