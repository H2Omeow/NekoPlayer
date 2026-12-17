import 'bili_client.dart';

/// 把弹幕写成 ASS 字幕：和视频放在一起、名字一样，多数播放器会自动加载。
///
/// 安卓端 `data/bilibili/DanmakuAss.kt` 是同一套排法，改一边要一起改。
String danmakuToAss(List<BiliDanmaku> comments, {String title = ''}) {
  const width = 1920, height = 1080, lineHeight = 54, scrollMs = 9000, fixedMs = 4500;
  // 滚动弹幕最多占上面四分之三，别挡住画面下半截
  final scroll = List.filled(height * 3 ~/ 4 ~/ lineHeight, (start: -100000, width: 0));
  final top = List.filled(height ~/ 2 ~/ lineHeight, -100000);
  final bottom = List.filled(height ~/ 2 ~/ lineHeight, -100000);
  final lines = <String>[];

  String time(int ms) {
    final cs = ms ~/ 10;
    String two(int value) => '$value'.padLeft(2, '0');
    return '${cs ~/ 360000}:${two(cs ~/ 6000 % 60)}:${two(cs ~/ 100 % 60)}.${two(cs % 100)}';
  }

  for (final item in [...comments]..sort((a, b) => a.progressMs.compareTo(b.progressMs))) {
    // 高级弹幕和代码弹幕不是普通文字
    if (item.mode > 6 || item.content.trim().isEmpty) continue;
    final text = item.content.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll('\\', '＼').replaceAll('{', '｛').replaceAll('}', '｝');
    final start = item.progressMs;
    final size = (item.fontSize * 1.8).round().clamp(28, 64);
    final int end;
    final String place;
    if (item.mode == 4 || item.mode == 5) {
      final rows = item.mode == 5 ? top : bottom;
      final row = rows.indexWhere((busy) => busy <= start);
      if (row < 0) continue;
      end = start + fixedMs;
      rows[row] = end;
      place = item.mode == 5
          ? '\\an8\\pos(${width ~/ 2},${row * lineHeight})'
          : '\\an2\\pos(${width ~/ 2},${height - row * lineHeight})';
    } else {
      final length = text.runes.fold(0, (sum, rune) => sum + (rune < 0x2e80 ? size * 6 ~/ 10 : size));
      // 前一条的尾巴已经进来，而且在它离开前追不上
      final row = scroll.indexWhere((last) {
        final passed = start - last.start;
        final entered = passed * (width + last.width) >= scrollMs * last.width;
        return entered && (scrollMs - passed) * (width + length) <= scrollMs * width;
      });
      // 排不下就不显示，叠在一起谁也看不清
      if (row < 0) continue;
      scroll[row] = (start: start, width: length);
      end = start + scrollMs;
      final y = row * lineHeight;
      place = item.mode == 6
          ? '\\move(${-length},$y,$width,$y)'
          : '\\move($width,$y,${-length},$y)';
    }
    final rgb = item.color & 0xffffff;
    final bgr = (rgb & 0xff) << 16 | (rgb & 0xff00) | rgb >> 16;
    final color = rgb == 0xffffff ? '' : '\\c&H${bgr.toRadixString(16).toUpperCase().padLeft(6, '0')}&';
    lines.add('Dialogue: 0,${time(start)},${time(end)},Danmaku,,0,0,0,,{$place$color\\fs$size}$text');
  }
  return '''
[Script Info]
Title: ${title.replaceAll(RegExp(r'[\r\n]+'), ' ')}
ScriptType: v4.00+
PlayResX: $width
PlayResY: $height
WrapStyle: 2
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Danmaku,sans-serif,45,&H33FFFFFF,&H33FFFFFF,&H33000000,&H33000000,0,0,0,0,100,100,0,0,1,2,0,7,0,0,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
${lines.join('\n')}
''';
}
