import '../domain/lyric_aligner.dart' show SubtitleCue;
import 'bili_subtitles.dart';

/// 字幕存成 SRT 文件。安卓端的 `SubtitleSrt.kt` 是同一套规则，改动时两边一起改。
String subtitleSrt(List<SubtitleCue> cues) {
  final out = StringBuffer();
  var number = 0;
  for (final cue in cues) {
    // 空行表示这一条结束，中间不能有
    final text = cue.text.split(RegExp(r'[\r\n]+')).map((line) => line.trim()).where((line) => line.isNotEmpty).join('\n');
    if (text.isEmpty) continue;
    out.write('${++number}\n${_stamp(cue.start)} --> ${_stamp(cue.end < cue.start ? cue.start : cue.end)}\n$text\n\n');
  }
  return '$out';
}

String _stamp(double seconds) {
  final ms = (seconds < 0 ? 0 : seconds * 1000).round();
  String pad(int value, [int width = 2]) => '$value'.padLeft(width, '0');
  return '${pad(ms ~/ 3600000)}:${pad(ms ~/ 60000 % 60)}:${pad(ms ~/ 1000 % 60)},${pad(ms % 1000, 3)}';
}

/// 文件名最后那一段，如 `zh-CN.srt`：和弹幕的 `.ass` 分得开，播放器也认得出是什么语言。
String subtitleSuffix(BiliSubtitle track) {
  // 修正过的和本机生成的，没有记是哪种语言
  if (track.cues != null) return 'srt';
  final language = switch (track.family) {
    'zh' => 'zh-CN',
    'zh-hant' => 'zh-TW',
    final other => other.replaceAll(RegExp('[^a-z0-9]'), ''),
  };
  return language.isEmpty ? 'srt' : '$language.srt';
}

/// 下载视频时存哪几份：每种语言留最好的一份。机器翻译的不要，除非只有它们。[tracks] 好的在前。
List<BiliSubtitle> subtitlesToSave(List<BiliSubtitle> tracks) {
  final written = tracks.where((track) => !track.translated);
  final seen = <String>{};
  return [
    for (final track in written.isEmpty ? tracks.take(1) : written)
      if (seen.add(subtitleSuffix(track))) track,
  ];
}
