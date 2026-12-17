import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart';
import 'package:nekoplayer_desktop/domain/lyric_draft.dart';
import 'package:nekoplayer_desktop/domain/lyric_source.dart';

/// 每句 7 个字、5 秒一句；字是随机的，但每次都一样。
String _text(int song, int i) {
  final random = Random(song * 1000 + i);
  return String.fromCharCodes([for (var n = 0; n < 7; n++) 0x4e00 + random.nextInt(3000)]);
}

Duration _at(num seconds) => Duration(milliseconds: (seconds * 1000).round());
double _sec(LyricLine line) => line.time.inMilliseconds / 1000;

List<LyricLine> _lyrics([int song = 1]) => [
  LyricLine(Duration.zero, '作词 : 某人'),
  for (var i = 0; i < 30; i++) LyricLine(_at(20 + i * 5), _text(song, i)),
];

/// 听出来的字幕：每句错一个字。
SubtitleCue _cue(double start, String text) => SubtitleCue(start, start + 3.15, '♪ 错${text.substring(1)} ♪');

void main() {
  test('片头只让整首歌往后挪', () {
    final lyrics = _lyrics();
    final fit = alignLyrics(lyrics, [for (final line in lyrics.skip(1)) _cue(_sec(line) + 13.4, line.text)])!;
    expect(fit.steady && fit.excellent, isTrue);
    expect(_sec(fit.lines[1]), closeTo(33.4, .1));
    expect(_sec(fit.lines[9]) - _sec(fit.lines[8]), closeTo(5, .001));
  });

  test('中间多出一段，只挪后面的', () {
    final lyrics = _lyrics();
    final fit = alignLyrics(lyrics, [
      for (var i = 1; i <= 30; i++) _cue(_sec(lyrics[i]) + (i <= 18 ? 2 : 23), lyrics[i].text),
    ])!;
    expect(fit.steady, isFalse);
    expect(_sec(fit.lines[5]), closeTo(_sec(lyrics[5]) + 2, .2));
    expect(_sec(fit.lines[28]), closeTo(_sec(lyrics[28]) + 23, .2));
  });

  test('视频剪掉的句子不显示', () {
    final lyrics = _lyrics();
    final kept = [for (var i = 1; i <= 30; i++) if (i <= 10 || i > 18) lyrics[i]];
    final fit = alignLyrics(lyrics, [
      for (var i = 0; i < kept.length; i++) _cue(_sec(kept[i]) - (i < 10 ? 0 : 40), kept[i].text),
    ])!;
    expect(fit.lines.skip(1).map((line) => line.text), kept.map((line) => line.text));
  });

  test('别的歌、没有字的字幕不采用', () {
    final lyrics = _lyrics();
    expect(alignLyrics(lyrics, [for (final line in _lyrics(50).skip(1)) _cue(_sec(line), line.text)]), isNull);
    expect(alignLyrics(lyrics, [for (var i = 0; i < 40; i++) SubtitleCue(i * 5, i * 5 + 4, '♪ 音乐 ♪')]), isNull);
    expect(alignLyrics([], []), isNull);
  });

  group('修正草稿', () {
    final lines = [
      LyricLine(_at(1), '一', translation: 'one', words: [LyricWord('一', _at(1), _at(.5))]),
      LyricLine(_at(5), '二'),
      LyricLine(_at(9), '三'),
    ];
    List<double> times(LyricDraft draft) => [for (final item in draft.lines) _sec(item.line)];

    test('点时间时后面的可以跟着走，也可以不跟', () {
      final draft = LyricDraft.of(lines);
      expect(times(draft.stamp(1, _at(7), following: true)), [1, 7, 11]);
      expect(times(draft.stamp(1, _at(7), following: false)), [1, 7, 9]);
      expect(times(draft.move(0, _at(-3), following: true)), [0, 4, 8]);
    });

    test('改字去掉逐字时间，空句子不保存', () {
      var draft = LyricDraft.of(lines).edit(0, text: '改');
      expect(draft.lines.first.line.words, isEmpty);
      expect(draft.lines.first.line.translation, 'one');
      draft = draft.insertAfter(0, _at(99));
      expect(times(draft)[1], 3);
      expect(draft.toLines(), hasLength(3));
    });

    test('粘贴带时间的照用，纯文字按顺序排好', () {
      expect(times(LyricDraft.paste('[00:12.50]你好', _at(3))), [12.5]);
      expect(times(LyricDraft.paste('你好\n\n再见\n', _at(3))), [3, 6]);
    });

    test('存下来再读回来一样', () {
      final source = [...lines, LyricLine(_at(83.457), '没有逐字 [现场]')];
      final back = SongLyric.decode(SongLyric.fromLines(source, origin: LyricOrigin.mine, owned: true).encode());
      expect(back.origin, LyricOrigin.mine);
      expect(back.owned, isTrue);
      expect(back.lines.map((line) => line.text), source.map((line) => line.text));
      expect(back.lines.first.translation, 'one');
      expect(back.lines.first.words.single.duration, _at(.5));
      expect(back.lines.last.time, _at(83.457));
    });
  });
}
