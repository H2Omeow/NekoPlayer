import 'dart:math';

import 'library.dart';

/// 一句带时间的字幕。
class SubtitleCue {
  const SubtitleCue(this.start, this.end, this.text);

  /// 秒。
  final double start;
  final double end;
  final String text;
}

/// 对齐的结果。[score] 越大越像同一首歌；[steady] 为真时整首只差一个固定的时间。
class LyricFit {
  const LyricFit(this.lines, {required this.score, required this.covered, required this.steady});

  final List<LyricLine> lines;
  final double score;
  final double covered;
  final bool steady;

  /// 已经足够好，不用再试别的候选歌曲。
  bool get excellent => steady && covered >= .6;
}

extension LyricLineTiming on LyricLine {
  /// 整句连同逐字时间一起挪；可以挪到开头之前。
  LyricLine movedBy(Duration by) => by == Duration.zero
      ? this
      : LyricLine(
          time + by,
          text,
          translation: translation,
          words: [for (final word in words) LyricWord(word.text, word.time + by, word.duration)],
        );
}

class _Token {
  const _Token(this.text, this.time, this.line);
  final String text;
  final double time;
  final int line;
}

const _minTokens = 20;
const _maxTokens = 2500;
const _minLines = 8;

final _tokenPattern = RegExp(r"[a-z0-9']+|[぀-ヿ㐀-鿿가-힯]");

/// 「作词 : 某某」「歌名 - 歌手」这类不唱出来的行。
final _creditPattern = RegExp(r'^.{0,20}[:：].*$|^.{1,40} - .{1,40}$');

/// 用视频字幕给歌词对时间。
///
/// 视频常有片头、现场说话、剪掉或多唱的段落，歌词原来的时间是按录音室版本写的。
/// 字幕是机器听出来的，错字多，所以只借它的时间：把歌词和字幕逐字对上，
/// 看每句差多少秒，再整体平移，或者一段一段地挪。
///
/// 安卓端 `lyric/LyricAligner.kt` 是同一套算法，改一边要一起改。
LyricFit? alignLyrics(List<LyricLine> lyrics, List<SubtitleCue> cues) {
  final sung = _lyricTokens(lyrics);
  final heard = _cueTokens(cues);
  bool usable(List<_Token> tokens) => tokens.length >= _minTokens && tokens.length <= _maxTokens;
  if (!usable(sung) || !usable(heard)) return null;
  final guess = _roughShift(sung, heard);
  if (guess == null) return null;
  final pairs = _match(sung, heard, guess);

  final perLine = <int, int>{};
  for (final token in sung) {
    perLine[token.line] = (perLine[token.line] ?? 0) + 1;
  }
  final found = <int, List<double>>{};
  for (final (a, b) in pairs) {
    (found[sung[a].line] ??= []).add(heard[b].time - sung[a].time);
  }
  final anchors = [
    for (final line in found.keys.toList()..sort())
      if (found[line]!.length >= max(2, perLine[line]! * .5)) (line, _median(found[line]!)),
  ];
  if (anchors.length < _minLines) return null;

  final covered = anchors.length / perLine.length;
  final shifts = [for (final (_, shift) in anchors) shift];
  final typical = _median(shifts);
  final together = shifts.where((shift) => (shift - typical).abs() <= 1).length / shifts.length;
  // 只对上一小部分时，除非这些句子的时间差都一样，否则很可能是碰巧
  if (covered < .3 && together < .8) return null;

  final smooth = [
    for (var i = 0; i < shifts.length; i++) _median(shifts.sublist(max(0, i - 2), min(shifts.length, i + 3))),
  ];
  final steady = together >= .9 || smooth.reduce(max) - smooth.reduce(min) <= 1.2;
  return LyricFit(
    steady
        ? shiftLyrics(lyrics, _duration(typical))
        : _warp(lyrics, [for (var i = 0; i < anchors.length; i++) (anchors[i].$1, smooth[i])]),
    score: 2 * pairs.length / (sung.length + heard.length) * (.6 + .4 * together),
    covered: covered,
    steady: steady,
  );
}

/// 整体平移，正数是往后。挪到开头之前的句子不要了。
List<LyricLine> shiftLyrics(List<LyricLine> lyrics, Duration by) =>
    by == Duration.zero ? lyrics : _trimStart([for (final line in lyrics) line.movedBy(by)]);

List<LyricLine> _trimStart(List<LyricLine> lines) => [
  for (var i = 0; i < lines.length; i++)
    if (!lines[i].time.isNegative)
      lines[i]
    else if (i + 1 >= lines.length || lines[i + 1].time > Duration.zero)
      LyricLine(Duration.zero, lines[i].text, translation: lines[i].translation, words: lines[i].words),
];

/// 分段挪：对上的句子用自己的时间差，中间没对上的按前后两句推算。
List<LyricLine> _warp(List<LyricLine> lyrics, List<(int, double)> anchors) {
  final points = <(double, double)>[];
  for (final (line, shift) in anchors) {
    final from = _seconds(lyrics[line].time);
    final to = from + shift;
    if (points.isEmpty || (from > points.last.$1 && to > points.last.$2)) points.add((from, to));
  }
  final anchored = {for (final (line, _) in anchors) line};
  final out = <LyricLine>[];
  for (var i = 0; i < lyrics.length; i++) {
    final time = _seconds(lyrics[i].time);
    final next = points.indexWhere((point) => point.$1 >= time);
    final double target;
    if (next == 0) {
      target = time + points.first.$2 - points.first.$1;
    } else if (next < 0) {
      target = time + points.last.$2 - points.last.$1;
    } else {
      final a = points[next - 1], b = points[next];
      final speed = (b.$2 - a.$2) / (b.$1 - a.$1);
      // 视频里剪掉了这一段，挤在一起闪过去不如不显示
      if (speed < .4 && !anchored.contains(i)) continue;
      target = a.$2 + (time - a.$1) * speed;
    }
    out.add(lyrics[i].movedBy(_duration(target - time)));
  }
  out.sort((left, right) => left.time.compareTo(right.time));
  return _trimStart(out);
}

List<_Token> _lyricTokens(List<LyricLine> lyrics) {
  final out = <_Token>[];
  for (var i = 0; i < lyrics.length; i++) {
    if (_creditPattern.hasMatch(lyrics[i].text)) continue;
    final words = _split(lyrics[i].text);
    final time = _seconds(lyrics[i].time);
    final until = i + 1 < lyrics.length ? _seconds(lyrics[i + 1].time) : time + 6;
    final span = min(until - time, max(1, words.length * .45));
    for (var n = 0; n < words.length; n++) {
      out.add(_Token(words[n], time + span * n / words.length, i));
    }
  }
  return out;
}

List<_Token> _cueTokens(List<SubtitleCue> cues) {
  final out = <_Token>[];
  for (final cue in cues) {
    if (cue.text.contains('♪ 音乐')) continue;
    final words = _split(cue.text);
    for (var n = 0; n < words.length; n++) {
      out.add(_Token(words[n], cue.start + (cue.end - cue.start) * n / words.length, -1));
    }
  }
  return out;
}

List<String> _split(String text) => [for (final match in _tokenPattern.allMatches(text.toLowerCase())) match.group(0)!];

/// 大概差多少秒：每一处相同的两个字投一票，票最集中的地方就是。
double? _roughShift(List<_Token> sung, List<_Token> heard) {
  final places = <(String, String), List<double>>{};
  for (var i = 0; i + 1 < heard.length; i++) {
    (places[(heard[i].text, heard[i + 1].text)] ??= []).add(heard[i].time);
  }
  final votes = <(double, double)>[];
  for (var i = 0; i + 1 < sung.length; i++) {
    final times = places[(sung[i].text, sung[i + 1].text)] ?? const [];
    for (final time in times) {
      votes.add((time - sung[i].time, 1 / times.length));
    }
  }
  if (votes.isEmpty) return null;
  votes.sort((left, right) => left.$1.compareTo(right.$1));
  var best = 0.0, result = 0.0, sum = 0.0, from = 0;
  for (final vote in votes) {
    sum += vote.$2;
    while (vote.$1 - votes[from].$1 > 2) {
      sum -= votes[from++].$2;
    }
    if (sum > best) {
      best = sum;
      result = (votes[from].$1 + vote.$1) / 2;
    }
  }
  return result;
}

/// 按先后顺序把相同的字对上（最长公共子序列），离 [guess] 越远越吃亏。
List<(int, int)> _match(List<_Token> sung, List<_Token> heard, double guess) {
  const up = 1, left = 2, both = 3;
  final width = heard.length;
  final steps = List.generate(sung.length, (_) => List<int>.filled(width + 1, up));
  var above = List<double>.filled(width + 1, 0);
  for (var i = 0; i < sung.length; i++) {
    final row = List<double>.filled(width + 1, 0);
    final token = sung[i];
    for (var k = 1; k <= width; k++) {
      var value = above[k], step = up;
      if (row[k - 1] > value) {
        value = row[k - 1];
        step = left;
      }
      if (heard[k - 1].text == token.text) {
        final joined = above[k - 1] + 1 - min(.6, (heard[k - 1].time - token.time - guess).abs() * .02);
        if (joined > value) {
          value = joined;
          step = both;
        }
      }
      row[k] = value;
      steps[i][k] = step;
    }
    above = row;
  }
  final out = <(int, int)>[];
  var i = sung.length, k = width;
  while (i > 0 && k > 0) {
    switch (steps[i - 1][k]) {
      case both:
        out.add((--i, --k));
      case up:
        i--;
      default:
        k--;
    }
  }
  return out.reversed.toList();
}

double _median(List<double> values) => ([...values]..sort())[values.length ~/ 2];
double _seconds(Duration value) => value.inMicroseconds / 1e6;
Duration _duration(double seconds) => Duration(milliseconds: (seconds * 1000).round());
