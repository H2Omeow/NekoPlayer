import 'library.dart';
import 'lyric_aligner.dart';

final _notes = RegExp(r'[♪♫♬♩\s　]+');
final _sound = RegExp(r'^[\[(（【]?(音乐|纯音乐|前奏|间奏|伴奏|掌声|笑声|music|applause|laughter)[\])）】]?$', caseSensitive: false);

/// 把字幕变成歌词：去掉音符记号和「音乐」「掌声」这类说明。
/// 双语字幕的两种语言分成原文和翻译，只是换行的接成一句。
///
/// 安卓端的 `SubtitleLyrics.kt` 是同一套规则，改动时两边一起改。
List<LyricLine> subtitleLyrics(List<SubtitleCue> cues) {
  final lines = <LyricLine>[];
  for (final cue in [...cues]..sort((left, right) => left.start.compareTo(right.start))) {
    final parts = [
      for (final part in cue.text.split(RegExp(r'\r?\n')))
        if (part.replaceAll(_notes, ' ').trim() case final text when text.isNotEmpty && !_sound.hasMatch(text)) text,
    ];
    if (parts.isEmpty) continue;
    final script = _script(parts.first);
    lines.add(
      LyricLine(
        Duration(milliseconds: (cue.start * 1000).round()),
        parts.where((part) => _script(part) == script).join(' '),
        translation: parts.where((part) => _script(part) != script).join(' '),
      ),
    );
  }
  return lines;
}

int _script(String text) {
  if (text.contains(RegExp('[぀-ヿ]'))) return 1;
  if (text.contains(RegExp('[가-힣]'))) return 2;
  if (text.contains(RegExp('[一-鿿]'))) return 3;
  return 4;
}
