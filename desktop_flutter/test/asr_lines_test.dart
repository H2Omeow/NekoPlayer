import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/asr/asr_lines.dart';
import 'package:nekoplayer_desktop/asr/asr_worker.dart';
import 'package:nekoplayer_desktop/asr/lyric_maker.dart';
import 'package:nekoplayer_desktop/asr/speech_joiner.dart';
import 'package:nekoplayer_desktop/domain/lyric_aligner.dart' show SubtitleCue;
import 'package:nekoplayer_desktop/domain/lyric_source.dart';

/// 每个字隔 [step] 秒，[pauses] 里的字前面多停几秒。
AsrPiece piece(List<String> tokens, {double start = 10, double step = .2, Map<int, double> pauses = const {}}) {
  final times = <double>[];
  var at = 0.0;
  for (var index = 0; index < tokens.length; index++) {
    at += pauses[index] ?? 0;
    times.add(at);
    at += step;
  }
  return AsrPiece(start, start + at, tokens, times);
}

List<String> texts(AsrPiece value) => [for (final line in asrLines(value)) line.text];

void main() {
  test('碰到标点断开，标点去掉，问号感叹号留着', () {
    expect(texts(piece('故事的小黄花，从出生那年就飘着。真的吗？是的！'.split(''))), ['故事的小黄花', '从出生那年就飘着', '真的吗？', '是的！']);
  });

  test('停顿超过 0.9 秒断开，时间从那个字开始', () {
    final lines = asrLines(piece('你好世界'.split(''), pauses: {2: 1.5}));
    expect([for (final line in lines) line.text], ['你好', '世界']);
    expect(lines.first.start, 10);
    expect(lines.first.end, closeTo(10.8, .001));
    expect(lines.last.start, closeTo(11.9, .001));
  });

  test('太长的从停得最久的地方分开，英文不从单词中间断', () {
    final han = List.generate(26, (index) => String.fromCharCode(0x4e00 + index));
    expect([for (final line in texts(piece(han, pauses: {14: .5}))) line.length], [14, 12]);
    final english = texts(piece(['▁when', '▁the', '▁night', '▁has', '▁come', '▁and', '▁the', '▁la', 'nd', '▁is', '▁dark', '▁and', '▁the', '▁moon'], pauses: {8: .6, 5: .3}));
    expect(english, ['when the night has come', 'and the land is dark and the moon']);
    for (final line in english) {
      expect(line.length, lessThanOrEqualTo(42));
    }
  });

  test('小数和千分位不断开，英文缩写留着撇号', () {
    expect(texts(piece(['一', '共', '3', '.', '14', '元', '▁don', "'", 't', '.'])), ["一共3.14元 don't"]);
  });

  test('没有文字的不要', () {
    expect(texts(piece(['。'])), isEmpty);
    expect(texts(piece([])), isEmpty);
    expect(texts(piece(['♪', '？'])), isEmpty);
  });

  test('同一句连着 4 次以上只留一次，3 次的照留；不到 10 个字当没有人声', () {
    SubtitleCue line(int at, String text) => SubtitleCue(at.toDouble(), at + 1.0, text);
    final song = [for (var i = 0; i < 5; i++) line(i, '谢谢观看'), for (var i = 5; i < 8; i++) line(i, '啦啦啦'), line(9, '再见')];
    expect([for (final line in cleanAsrLines(song)) line.text], ['谢谢观看', '啦啦啦', '啦啦啦', '啦啦啦', '再见']);
    expect(cleanAsrLines([line(0, '我'), line(1, '嗯嗯')]), isEmpty);
    expect(cleanAsrLines([line(0, 'oh yeah')]), isEmpty);
    expect(cleanAsrLines([line(0, 'I will always love you and I will always do')]), isNotEmpty);
  });

  test('每行提前 0.25 秒，不早于上一行，也不早于开头', () {
    final lines = cleanAsrLines(const [SubtitleCue(.1, 1, '一二三四五'), SubtitleCue(1, 1.1, '六七八'), SubtitleCue(1.1, 1.2, '九十'), SubtitleCue(8, 9, '最后')]);
    expect([for (final line in lines) line.start], [0, .75, closeTo(.85, .001), 7.75]);
    expect([for (final line in lines) line.end], [.75, closeTo(.85, .001), 1.2, 9]);
  });

  group('并段', () {
    // 每秒 100 个采样，值就是第几个，方便看截得对不对
    List<(int, int)> joined(List<(double, double)> speech, {double length = 60}) {
      final out = <(int, int)>[];
      final joiner = SpeechJoiner(100, 15, (start, sound) {
        expect(sound.first, start);
        expect(sound.last, start + sound.length - 1);
        out.add((start, start + sound.length));
      });
      var fed = 0;
      void feed(double until) {
        final to = (until * 100).round();
        while (fed < to) {
          joiner.add([for (var i = 0; i < 5 && fed < to; i++, fed++) fed.toDouble()]);
        }
      }

      for (final (from, to) in speech) {
        feed(to + .3);
        joiner.speech((from * 100).round(), (to * 100).round());
      }
      feed(length);
      joiner.flush();
      return out;
    }

    test('前后各多留 0.3 秒，隔不到 3 秒并成一段', () {
      expect(joined([(1, 2), (5, 6)]), [(70, 630)]);
      expect(joined([(1, 2), (5.7, 6)]), [(70, 230), (540, 630)]);
    });
    test('并起来超过 15 秒就在停顿处切开，不重叠', () {
      expect(joined([(1, 8), (8.4, 14), (14.4, 20)]), [(70, 1430), (1430, 2030)]);
    });
    test('太短的不要，开头不会是负的', () {
      expect(joined([(.1, 1), (30, 30.2)]), [(0, 130)]);
    });
    test('缓冲转了几圈以后也对', () {
      expect(joined([(1, 2), (100, 110), (175, 180)], length: 200), [(70, 230), (9970, 11030), (17470, 18030)]);
    });
  });

  test('存成 LRC：隔得久才补空行，读回来当字幕时按时消失', () {
    final lrc = asrLrc(const [SubtitleCue(1, 3, '甲'), SubtitleCue(3.5, 5, '乙'), SubtitleCue(65.25, 67, '丙')]);
    expect(lrc, '[00:01.000]甲\n[00:03.500]乙\n[00:05.000]\n[01:05.250]丙\n[01:07.000]');
    final lyric = SongLyric(lyric: lrc, origin: LyricOrigin.generated);
    expect([for (final line in lyric.lines) line.text], ['甲', '乙', '丙']);
    expect([for (final cue in lyricCues(lyric)) (cue.start, cue.end, cue.text)], [(1, 3.5, '甲'), (3.5, 5, '乙'), (65.25, 67, '丙')]);
    expect(SongLyric.decode(lyric.encode()).origin, LyricOrigin.generated);
  });

  test('没有空行的歌词当字幕时不会一直挂着', () {
    final cues = lyricCues(const SongLyric(lyric: '[00:01.00]一句话\n[01:00.00]后面'));
    expect(cues.first.end, lessThan(8));
  });

  test('歌名写明没有人声', () {
    for (final title in ['晴天（伴奏）', 'Lemon (Instrumental)', '群青 Off Vocal ver.', '夜に駆ける カラオケ']) {
      expect(isInstrumentalTitle(title), isTrue, reason: title);
    }
    expect(isInstrumentalTitle('晴天'), isFalse);
  });

  test('读得出总时长', () {
    expect(ffmpegDuration('Input #0\n  Duration: 01:02:03.50, start: 0'), 3723.5);
    expect(ffmpegDuration('  Duration: N/A, start'), 0);
  });
}
