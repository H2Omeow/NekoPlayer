import 'dart:math';

import '../domain/lyric_aligner.dart' show SubtitleCue;

/// 切段和断行用的数，集中放在这里。安卓端用同样的数，改动时两边一起改。
abstract final class AsrTuning {
  /// 多像人声才算；最短停多久才切开；多短的不要。一段最长多久看模型。
  static const threshold = .2;
  static const minSilence = .3;
  static const minSpeech = .25;

  /// 每段前后多留多少；和上一段隔得比这近、并起来不太长就并成一段。
  static const margin = .3;
  static const join = 3.0;

  /// 识别出的时间普遍偏晚，每行提前这么多。
  static const lead = .25;

  /// 两个字隔这么久就断开。
  static const wordGap = .9;

  /// 一行最多多少个汉字、多少个字母。
  static const maxWide = 20;
  static const maxNarrow = 42;

  /// 同一句连着出现这么多次，多半是听错了。
  static const maxRepeat = 4;

  /// 少于这么多字就当没有人声。
  static const minWords = 10;

  /// 说完以后过这么久才有下一句，就让字幕消失。
  static const clearAfter = 1.0;

  /// 最后一个字大约念多久：识别只给每个字从什么时候开始。
  static const lastWord = .6;
}

/// 识别出来的一段：开始和结束的秒数，和每个字从段里的第几秒开始。
class AsrPiece {
  const AsrPiece(this.start, this.end, this.tokens, this.times);

  final double start;
  final double end;
  final List<String> tokens;
  final List<double> times;
}

final _wide = RegExp('[぀-ヿ㐀-鿿가-힣豈-﫿ｦ-ﾟ]');
final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// 断开的地方；[_kept] 里的留在上一行末尾，其余的去掉。
final _breaks = RegExp('^[，。、；：,.;:!?！？…]+\$');
final _kept = RegExp('[!?！？]');
final _loose = RegExp(r'[，。、；：…]|[,.;:](?!\d)');

/// 把一段拆成行：碰到标点或停顿断开，太长的再从停得最久的地方分开。
List<SubtitleCue> asrLines(AsrPiece piece) {
  final lines = <SubtitleCue>[];
  final count = min(piece.tokens.length, piece.times.length);
  var words = <(String, double)>[];
  void flush(double next) {
    var at = 0;
    for (final part in _fit(words)) {
      at += part.length;
      final text = _tidy(part.map((word) => word.$1).join());
      if (!text.contains(_letter)) continue;
      final after = at == words.length ? next : words[at].$2;
      lines.add(SubtitleCue(piece.start + part.first.$2, piece.start + min(after, part.last.$2 + AsrTuning.lastWord), text));
    }
    words = [];
  }

  for (var index = 0; index < count; index++) {
    final token = piece.tokens[index].replaceAll('▁', ' ');
    final time = piece.times[index];
    if (words.isNotEmpty && time - words.last.$2 > AsrTuning.wordGap) flush(time);
    // 「3.14」「1,000」中间的不是停顿
    final number =
        (token == '.' || token == ',') &&
        index > 0 &&
        index + 1 < count &&
        RegExp(r'\d$').hasMatch(piece.tokens[index - 1]) &&
        RegExp(r'^\d').hasMatch(piece.tokens[index + 1]);
    if (!_breaks.hasMatch(token.trim()) || number) {
      words.add((token, time));
      continue;
    }
    // 标点的时间常常拖到下一句前面，不能当成这一句的长度
    if (token.contains(_kept) && words.isNotEmpty) words.last = ('${words.last.$1}${token.trim()}', words.last.$2);
    if (words.isNotEmpty) flush(time);
  }
  if (words.isNotEmpty) flush(piece.end - piece.start);
  return lines;
}

String _tidy(String text) => text.replaceAll(_loose, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// 占一行的几分之几。
double _width(Iterable<(String, double)> words) {
  var width = 0.0;
  for (final (text, _) in words) {
    for (final rune in text.trim().runes) {
      width += String.fromCharCode(rune).contains(_wide) ? 1 / AsrTuning.maxWide : 1 / AsrTuning.maxNarrow;
    }
  }
  return width;
}

/// 能不能在这个字前面断开：英文单词中间不行。
bool _boundary((String, double) before, (String, double) word) =>
    word.$1.startsWith(' ') || before.$1.endsWith(' ') || word.$1.startsWith(_wide) || before.$1.contains(RegExp('${_wide.pattern}\$'));

List<List<(String, double)>> _fit(List<(String, double)> words) {
  if (_width(words) <= 1.0001) return [words];
  int? best;
  var longest = -1.0;
  for (var at = 1; at < words.length; at++) {
    if (!_boundary(words[at - 1], words[at])) continue;
    // 两边都不能太短，否则会剩下一两个字单独一行
    final left = _width(words.take(at)), right = _width(words.skip(at));
    if (min(left, right) < .25) continue;
    final gap = words[at].$2 - words[at - 1].$2;
    if (gap > longest) {
      longest = gap;
      best = at;
    }
  }
  if (best == null) return [words];
  return [..._fit(words.sublist(0, best)), ..._fit(words.sublist(best))];
}

/// 同一句连着重复很多次的只留第一次；加起来没几个字时返回空的，就是没听到人声。
List<SubtitleCue> cleanAsrLines(List<SubtitleCue> lines) {
  final kept = <SubtitleCue>[];
  for (var from = 0; from < lines.length;) {
    var to = from + 1;
    while (to < lines.length && lines[to].text.toLowerCase() == lines[from].text.toLowerCase()) {
      to++;
    }
    kept.addAll(to - from >= AsrTuning.maxRepeat ? [lines[from]] : lines.sublist(from, to));
    from = to;
  }
  var words = 0;
  for (final line in kept) {
    words += _wide.allMatches(line.text).length;
    words += line.text.replaceAll(_wide, ' ').split(' ').where((word) => word.contains(_letter)).length;
  }
  return words < AsrTuning.minWords ? const [] : _earlier(kept);
}

/// 每行提前一点，但不早于上一行。
List<SubtitleCue> _earlier(List<SubtitleCue> lines) {
  final starts = <double>[];
  for (final line in lines) {
    starts.add(max(starts.lastOrNull ?? 0, line.start - AsrTuning.lead));
  }
  return [
    for (final (index, line) in lines.indexed)
      SubtitleCue(starts[index], index + 1 < lines.length ? max(starts[index], min(line.end, starts[index + 1])) : line.end, line.text),
  ];
}

/// 存成 LRC。后面隔很久才有下一句时补一行空的，字幕才会消失。
String asrLrc(List<SubtitleCue> lines) {
  final out = <String>[];
  for (final (index, line) in lines.indexed) {
    out.add('${_stamp(line.start)}${line.text}');
    if (index + 1 == lines.length || lines[index + 1].start - line.end > AsrTuning.clearAfter) out.add(_stamp(line.end));
  }
  return out.join('\n');
}

String _stamp(double seconds) {
  final ms = max(0, (seconds * 1000).round());
  String pad(int value, int width) => '$value'.padLeft(width, '0');
  return '[${pad(ms ~/ 60000, 2)}:${pad(ms ~/ 1000 % 60, 2)}.${pad(ms % 1000, 3)}]';
}

/// 歌名写明了没有人声，不用听。
bool isInstrumentalTitle(String title) =>
    title.contains(RegExp(r'伴奏|カラオケ|instrumental|off[\s-]?vocal', caseSensitive: false));
