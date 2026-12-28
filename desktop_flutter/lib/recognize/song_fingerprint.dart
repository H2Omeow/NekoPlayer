import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 把声音变成 Shazam 认得的声纹：只留下每一小段里最突出的那些音，原来的声音还原不出来。
///
/// 安卓的 SongFingerprint.kt 是同一套算法，两边用同一份测试数据核对，改一边要一起改。
class SongFingerprint {
  SongFingerprint() {
    for (var index = 0; index < _size; index++) {
      final wave = sin(pi * (index + 1) / (_size + 1));
      _window[index] = wave * wave;
    }
    for (var index = 0; index < _size ~/ 2; index++) {
      _cos[index] = cos(2 * pi * index / _size);
      _sin[index] = -sin(2 * pi * index / _size);
    }
    for (var index = 0; index < _size; index++) {
      var reversed = 0;
      for (var bit = 0; bit < _bits; bit++) {
        if (index & (1 << bit) != 0) reversed |= 1 << (_bits - 1 - bit);
      }
      _order[index] = reversed;
    }
  }

  /// 只收单声道、每秒 16000 个采样的声音。
  static const sampleRate = 16000;

  static const _bits = 11;
  static const _size = 1 << _bits;
  static const _step = 128;
  static const _bins = _size ~/ 2 + 1;

  /// 找峰要往回看多少帧：先看 45 帧前的，和它前后几十帧比。
  static const _behind = 45;
  static const _compare = 48;

  final _window = Float64List(_size);
  final _cos = Float64List(_size ~/ 2);
  final _sin = Float64List(_size ~/ 2);
  final _order = Int32List(_size);
  final _real = Float64List(_size);
  final _imaginary = Float64List(_size);

  final _recent = Int16List(_size);
  final _power = List.generate(64, (_) => Float64List(_bins));
  final _spread = List.generate(128, (_) => Float64List(_bins));
  final _peaks = List.generate(4, (_) => <(int frame, int strength, int pitch)>[]);

  int _samples = 0;
  int _frames = 0;

  /// 已经收了多少毫秒。
  int get milliseconds => _samples * 1000 ~/ sampleRate;

  int get peakCount => _peaks.fold(0, (sum, band) => sum + band.length);

  void add(Int16List samples) {
    for (final sample in samples) {
      _recent[_samples & (_size - 1)] = sample;
      _samples++;
      if (_samples % _step == 0) _frame();
    }
  }

  void _frame() {
    final oldest = _samples;
    for (var index = 0; index < _size; index++) {
      final from = _order[index];
      _real[index] = _recent[(oldest + from) & (_size - 1)] * _window[from];
      _imaginary[index] = 0;
    }
    _transform();
    final power = _power[_frames & 63];
    for (var bin = 0; bin < _bins; bin++) {
      final value = (_real[bin] * _real[bin] + _imaginary[bin] * _imaginary[bin]) / (1 << 17);
      power[bin] = value < 1e-10 ? 1e-10 : value;
    }
    // 往低音方向抹两格，再往前抹几帧，后面只有比周围都响的才算峰
    final spread = _spread[_frames & 127];
    final before = [for (final back in const [1, 3, 6]) _spread[(_frames - back) & 127]];
    for (var bin = 0; bin < _bins; bin++) {
      var top = power[bin];
      if (bin + 2 < _bins) top = max(top, max(power[bin + 1], power[bin + 2]));
      spread[bin] = top;
      for (final row in before) {
        if (row[bin] > top) {
          top = row[bin];
        } else {
          row[bin] = top;
        }
      }
    }
    _frames++;
    if (_frames > _behind) _findPeaks();
  }

  void _transform() {
    for (var half = 1; half < _size; half *= 2) {
      final stride = _size ~/ (half * 2);
      for (var start = 0; start < _size; start += half * 2) {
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
  }

  void _findPeaks() {
    final newest = _frames - 1;
    final frame = newest - _behind;
    final power = _power[frame & 63];
    final middle = newest - _compare;
    final around = _spread[middle & 127];
    for (var bin = 10; bin < 1015; bin++) {
      final value = power[bin];
      if (value < 1 / 64 || value < around[bin - 1]) continue;
      if (_anyHigher(value, bin, middle, around)) continue;
      final strength = _strength(value);
      final left = _strength(power[bin - 1]);
      final right = _strength(power[bin + 1]);
      final curve = strength * 2 - left - right;
      final pitch = bin * 64 + (curve > 0 ? ((right - left) * 32 / curve).truncate() : 0);
      final hertz = pitch * sampleRate / 2 / 1024 / 64;
      if (hertz < 250 || hertz > 5500) continue;
      final band = hertz < 520
          ? 0
          : hertz < 1450
          ? 1
          : hertz < 3500
          ? 2
          : 3;
      _peaks[band].add((frame, strength.truncate().clamp(0, 65535), pitch));
    }
  }

  bool _anyHigher(double value, int bin, int middle, Float64List around) {
    for (final away in const [2, 3, 6, 9]) {
      if (around[bin - 1 - away] >= value || around[bin - 1 + away] >= value) return true;
    }
    for (final away in const [4, 7, 14, 21, 28, 35, 42]) {
      if (_spread[(middle - away) & 127][bin - 1] >= value) return true;
      if (_spread[(middle + away) & 127][bin - 1] >= value) return true;
    }
    return false;
  }

  static double _strength(double power) => max(log(power), 1 / 64) * 1477.3 + 6144;

  /// 到目前为止的声纹。
  Uint8List encode() {
    final body = BytesBuilder();
    for (var band = 0; band < _peaks.length; band++) {
      if (_peaks[band].isEmpty) continue;
      final data = BytesBuilder();
      var last = 0;
      for (final (frame, strength, pitch) in _peaks[band]) {
        if (frame - last >= 255) {
          data.addByte(0xFF);
          data.add(_words([frame]));
          last = frame;
        }
        data.add([frame - last, strength & 0xFF, strength >> 8, pitch & 0xFF, pitch >> 8]);
        last = frame;
      }
      final bytes = data.takeBytes();
      body.add(_words([0x60030040 + band, bytes.length]));
      body.add(bytes);
      body.add(Uint8List(-bytes.length & 3));
    }
    final content = body.takeBytes();
    final length = content.length + 8;
    final result = BytesBuilder()
      ..add(_words([0xCAFE2580, 0, length, 0x94119C00, 0, 0, 0, 3 << 27, 0, 0]))
      ..add(_words([_samples + sampleRate * 24 ~/ 100, 0x007C0000, 0x40000000, length]))
      ..add(content);
    final bytes = result.takeBytes();
    ByteData.sublistView(bytes).setUint32(4, _crc32(bytes, 8), Endian.little);
    return bytes;
  }

  String get uri => 'data:audio/vnd.shazam.sig;base64,${base64Encode(encode())}';

  static Uint8List _words(List<int> values) {
    final data = ByteData(values.length * 4);
    for (var index = 0; index < values.length; index++) {
      data.setUint32(index * 4, values[index], Endian.little);
    }
    return data.buffer.asUint8List();
  }

  static int _crc32(Uint8List bytes, int from) {
    var crc = 0xFFFFFFFF;
    for (var index = from; index < bytes.length; index++) {
      crc ^= bytes[index];
      for (var bit = 0; bit < 8; bit++) {
        crc = crc & 1 != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    return crc ^ 0xFFFFFFFF;
  }
}
