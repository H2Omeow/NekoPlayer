import 'library.dart';
import 'lyric_aligner.dart';

/// 正在修改的一句歌词；[id] 在增删之后也不变，界面靠它认出是哪一句。
class DraftLine {
  const DraftLine(this.id, this.line);
  final int id;
  final LyricLine line;
}

/// 修正歌词时的草稿，每次修改都返回新的一份。
class LyricDraft {
  const LyricDraft._(this.lines, this._nextId);

  factory LyricDraft.of(List<LyricLine> lines) => LyricDraft._([
    for (var i = 0; i < lines.length; i++)
      DraftLine(i, lines[i].time.isNegative ? lines[i].movedBy(-lines[i].time) : lines[i]),
  ], lines.length);

  /// 粘贴来的歌词：带时间的照用；只有文字时从 [now] 起先按 3 秒一句排好，再一句句定时间。
  factory LyricDraft.paste(String source, Duration now) {
    final timed = parseLrc(source);
    if (timed.isNotEmpty) return LyricDraft.of(timed);
    final texts = [
      for (final line in source.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    return LyricDraft.of([
      for (var i = 0; i < texts.length; i++) LyricLine(now + Duration(seconds: 3 * i), texts[i]),
    ]);
  }

  final List<DraftLine> lines;
  final int _nextId;

  /// 这一句从 [now] 开始；[following] 为真时后面的句子跟着一起移动。
  LyricDraft stamp(int id, Duration now, {required bool following}) {
    final at = lines.indexWhere((item) => item.id == id);
    return at < 0 ? this : move(id, now - lines[at].line.time, following: following);
  }

  LyricDraft move(int id, Duration by, {required bool following}) {
    final at = lines.indexWhere((item) => item.id == id);
    if (at < 0) return this;
    // 不让它跑到开头之前
    final limited = lines[at].line.time + by < Duration.zero ? -lines[at].line.time : by;
    return LyricDraft._([
      for (var i = 0; i < lines.length; i++)
        if (i == at || following && i > at)
          DraftLine(lines[i].id, _notNegative(lines[i].line.movedBy(limited)))
        else
          lines[i],
    ], _nextId);
  }

  /// 改了字，逐字时间就对不上了，会去掉。
  LyricDraft edit(int id, {String? text, String? translation}) => LyricDraft._([
    for (final item in lines)
      if (item.id != id)
        item
      else
        DraftLine(
          id,
          LyricLine(
            item.line.time,
            text ?? item.line.text,
            translation: translation ?? item.line.translation,
            words: text == null || text == item.line.text ? item.line.words : const [],
          ),
        ),
  ], _nextId);

  /// 在这一句后面插入空行；[id] 为 null 时加在最后。
  LyricDraft insertAfter(int? id, Duration now) {
    final found = lines.indexWhere((item) => item.id == id);
    final at = found < 0 ? lines.length : found + 1;
    final before = at > 0 ? lines[at - 1].line.time : null;
    final after = at < lines.length ? lines[at].line.time : null;
    final Duration time;
    if (before == null) {
      time = now;
    } else if (after == null) {
      final earliest = before + const Duration(seconds: 2);
      time = now > earliest ? now : earliest;
    } else {
      time = (before + after) ~/ 2;
    }
    return LyricDraft._([...lines]..insert(at, DraftLine(_nextId, LyricLine(time, ''))), _nextId + 1);
  }

  LyricDraft remove(int id) => LyricDraft._([...lines.where((item) => item.id != id)], _nextId);

  List<LyricLine> toLines() => [
    for (final item in lines)
      if (item.line.text.trim().isNotEmpty) item.line,
  ]..sort((left, right) => left.time.compareTo(right.time));

  static LyricLine _notNegative(LyricLine line) => line.time.isNegative ? line.movedBy(-line.time) : line;
}
