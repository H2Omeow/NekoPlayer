import 'dart:math';
import 'dart:typed_data';

import 'asr_lines.dart';

/// 把切出来的人声并成送去识别的段：前后各多留一点，离得近、并起来又不太长的并成一段，
/// 所以只在停顿处切开。前后文多一些，错字会少。边解码边用，只留最近的声音。
class SpeechJoiner {
  SpeechJoiner(this.rate, this.maxSpeech, this.ready);

  final int rate;

  /// 一段最长几秒。
  final double maxSpeech;

  /// 并好一段，[start] 是第几个采样。
  final void Function(int start, Float32List sound) ready;

  late final _margin = (AsrTuning.margin * rate).round();
  late final _longest = (maxSpeech * rate).round();
  late final _near = (AsrTuning.join * rate).round();
  late final _shortest = (AsrTuning.minSpeech * rate).round();

  // 人声说完了才知道有这一段，要留得比最长的一段加上能并的间隔还多。第 n 个采样放在 n % 长度
  late final _recent = Float32List(60 * rate);
  var _total = 0;

  int? _start;
  var _end = 0;

  /// 上一段到哪里为止，下一段不和它重叠。
  var _used = 0;

  void add(List<double> sound) {
    for (final value in sound) {
      _recent[_total++ % _recent.length] = value;
    }
    // 再来的人声已经不可能和它并在一起了
    if (_start != null && _total - _end > _near + _longest + 2 * rate) flush();
  }

  /// 从第 [from] 到第 [to] 个采样有人声。
  void speech(int from, int to) {
    if (to - from < _shortest) return;
    final start = _start;
    final padded = max(from - _margin, start == null ? _used : _end);
    final until = min(to + _margin, _total);
    if (start != null && padded - _end < _near && until - start <= _longest) {
      _end = until;
      return;
    }
    flush();
    _start = padded;
    _end = until;
  }

  void flush() {
    final start = _start;
    if (start == null) return;
    _start = null;
    _used = _end;
    final from = max(start, _total - _recent.length);
    if (_end <= from) return;
    final sound = Float32List(_end - from);
    for (var at = 0; at < sound.length; at++) {
      sound[at] = _recent[(from + at) % _recent.length];
    }
    ready(from, sound);
  }
}
