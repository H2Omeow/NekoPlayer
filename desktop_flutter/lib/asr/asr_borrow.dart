import 'dart:math';

import 'asr_lines.dart';

/// 大模型只给一段话，不说每个字什么时候念。标准版听过同一段声音，两份文字按相同的字对上，
/// 就借它的时间；没对上的在前后两个字之间均分。安卓端是同样的做法，改动时两边一起改。
AsrPiece borrowTimes(double start, double end, String text, List<HeardChar> heard) {
  final tokens = _split(text);
  // 只拿字母和字去对，记下每个是哪个词里的
  final mine = <(String, int)>[];
  for (final (index, token) in tokens.indexed) {
    for (final rune in token.toLowerCase().runes) {
      final char = String.fromCharCode(rune);
      if (_letter.hasMatch(char)) mine.add((char, index));
    }
  }
  if (mine.isEmpty) return AsrPiece(start, end, const [], const []);
  final near = [
    for (final char in heard)
      if (char.time >= start - _slack && char.time <= end + _slack) char,
  ];
  final times = _fill(_match([for (final (char, _) in mine) char], near), start, end);
  final result = <double>[];
  var at = 0;
  for (var index = 0; index < tokens.length; index++) {
    // 标点跟着前一个字
    if (at < mine.length && mine[at].$2 == index) {
      result.add(times[at] - start);
      while (at < mine.length && mine[at].$2 == index) {
        at++;
      }
    } else {
      result.add(result.lastOrNull ?? 0);
    }
  }
  return AsrPiece(start, end, tokens, result);
}

/// 标准版听到的一个字和它的时间（整段声音里的秒数）。
typedef HeardChar = ({String char, double time});

List<HeardChar> heardChars(List<AsrPiece> pieces) => [
  for (final piece in pieces)
    for (var index = 0; index < min(piece.tokens.length, piece.times.length); index++)
      for (final rune in piece.tokens[index].toLowerCase().runes)
        if (_letter.hasMatch(String.fromCharCode(rune))) (char: String.fromCharCode(rune), time: piece.start + piece.times[index]),
];

/// 两边切的段不一样，段外这么多秒以内的也拿来对。
const _slack = 1.5;

/// 前后都没有对上的字时，一个字最多算这么久。
const _pace = .4;

final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _wide = RegExp('[぀-ヿ㐀-鿿가-힣豈-﫿ｦ-ﾟ]');

/// 汉字一个一个分开，英文和数字按词；词前面有空格的带着，断行时认得出是新的词。标点单独算一个。
List<String> _split(String text) {
  final tokens = <String>[];
  var word = '', spaced = false;
  void close() {
    if (word.isNotEmpty) tokens.add(word);
    word = '';
  }

  final chars = [for (final rune in text.runes) String.fromCharCode(rune)];
  for (final (index, char) in chars.indexed) {
    if (char.trim().isEmpty) {
      close();
      spaced = true;
    } else if (_wide.hasMatch(char)) {
      close();
      tokens.add(char);
      spaced = false;
    } else if (_letter.hasMatch(char) ||
        // don't、well-known 是一个词
        ("'’-".contains(char) && word.isNotEmpty && index + 1 < chars.length && _letter.hasMatch(chars[index + 1]))) {
      if (word.isEmpty && (spaced || tokens.isEmpty)) word = ' ';
      word += char;
      spaced = false;
    } else {
      close();
      tokens.add(char);
      spaced = false;
    }
  }
  close();
  return tokens;
}

/// 找出两边最长的相同部分，连着对上的优先。返回 [mine] 里每个字借到的时间，没有就是 null。
List<double?> _match(List<String> mine, List<HeardChar> heard) {
  final width = heard.length + 1;
  // best 是到这里为止最多几分，run 是正好以这一对收尾时的分数
  final best = List.filled((mine.length + 1) * width, 0), run = List.filled((mine.length + 1) * width, 0);
  for (var i = 1; i <= mine.length; i++) {
    for (var j = 1; j < width; j++) {
      final at = i * width + j, before = at - width - 1;
      if (mine[i - 1] == heard[j - 1].char) run[at] = max(best[before] + 2, run[before] == 0 ? 0 : run[before] + 3);
      best[at] = max(run[at], max(best[at - 1], best[at - width]));
    }
  }
  final times = List<double?>.filled(mine.length, null);
  var i = mine.length, j = heard.length;
  var linked = false;
  while (i > 0 && j > 0) {
    final at = i * width + j;
    if (run[at] > 0 && (linked || run[at] == best[at])) {
      times[i - 1] = heard[j - 1].time;
      final before = at - width - 1;
      linked = run[before] > 0 && run[before] + 3 == run[at];
      i--;
      j--;
    } else if (best[at - width] == best[at]) {
      i--;
    } else {
      j--;
    }
  }
  return times;
}

List<double> _fill(List<double?> times, double start, double end) {
  final known = [
    for (final (index, time) in times.indexed)
      if (time != null) (index, time.clamp(start, end)),
  ];
  final count = times.length;
  if (known.isEmpty) return [for (var index = 0; index < count; index++) start + (end - start) * index / count];
  final (first, opening) = known.first;
  final (last, closing) = known.last;
  final result = List.filled(count, 0.0);
  final lead = first == 0 ? 0.0 : min(_pace, (opening - start) / first);
  for (var index = 0; index < first; index++) {
    result[index] = opening - lead * (first - index);
  }
  for (var pair = 0; pair < known.length; pair++) {
    final (from, time) = known[pair];
    result[from] = time.toDouble();
    if (pair + 1 == known.length) break;
    final (to, next) = known[pair + 1];
    for (var index = from + 1; index < to; index++) {
      result[index] = time + (next - time) * (index - from) / (to - from);
    }
  }
  final tail = min(_pace, (end - closing) / (count - last));
  for (var index = last + 1; index < count; index++) {
    result[index] = closing + tail * (index - last);
  }
  return result;
}
