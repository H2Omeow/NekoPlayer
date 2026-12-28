import 'dart:convert';

import 'library.dart';
import 'online_music.dart';

/// 歌词从哪来，决定界面上怎么说明、能不能撤回。
enum LyricOrigin {
  normal,
  subtitle(LyricChoice.subtitle),
  aligned(LyricChoice.matched),
  unaligned(LyricChoice.matched),
  shared(LyricChoice.corrected),
  synced(LyricChoice.corrected),
  mine(LyricChoice.corrected),
  generated(LyricChoice.generated);

  const LyricOrigin([this.choice]);

  /// 属于哪个可选的来源；普通歌曲没有来源可选。
  final LyricChoice? choice;
}

/// B 站视频的歌词可以选的来源：视频自己的字幕、按歌名在网易云找的歌词、用户修正过的歌词、本机听声音生成的。
enum LyricChoice { subtitle, matched, corrected, generated }

/// 修正过的歌词存到哪：只在这台设备、自己的本站账号（别人看不到）、共享给所有人。
enum LyricSaveTo { device, account, everyone }

/// 一份歌词和它的来历。
class SongLyric {
  const SongLyric({this.lyric = '', this.translation = '', this.origin = LyricOrigin.normal, this.author = '', this.owned = false});

  factory SongLyric.fromLines(List<LyricLine> lines, {LyricOrigin origin = LyricOrigin.normal, bool owned = false}) {
    final text = renderTimedLyrics(lines);
    return SongLyric(lyric: text.lyric, translation: text.translation, origin: origin, owned: owned);
  }

  /// 读 [encode] 写出来的文字；普通歌词原样当作 [LyricOrigin.normal]。
  factory SongLyric.decode(String content) {
    if (content.startsWith('{')) {
      try {
        final map = jsonDecode(content);
        if (map is Map && map['format'] == 'nekoplayer.lyrics.v1') {
          return SongLyric(
            lyric: '${map['original'] ?? ''}',
            translation: '${map['translation'] ?? ''}',
            origin: LyricOrigin.values.asNameMap()[map['origin']] ?? LyricOrigin.normal,
            author: '${map['author'] ?? ''}',
            owned: map['owned'] == true,
          );
        }
      } on FormatException catch (_) {}
    }
    return SongLyric(lyric: content);
  }

  final String lyric;
  final String translation;
  final LyricOrigin origin;

  /// 共享歌词是谁修正的。
  final String author;

  /// 是自己的修正，可以撤回。
  final bool owned;

  bool get isEmpty => lyric.trim().isEmpty;

  List<LyricLine> get lines => parseLrc(lyric, translation: translation);

  /// 和普通歌词走同一条字符串通道，[parseLrc] 直接能读。
  String encode() => origin == LyricOrigin.normal
      ? encodeLyrics(lyric, translation)
      : isEmpty
      ? ''
      : jsonEncode({
          'format': 'nekoplayer.lyrics.v1',
          'original': lyric,
          'translation': translation,
          'origin': origin.name,
          if (author.isNotEmpty) 'author': author,
          if (owned) 'owned': true,
        });
}

/// 能修正并共享歌词的来源。
abstract interface class LyricCorrections {
  /// 先存本机，要同步或共享的再传本站；没传成功时修正还在本机，抛出的错误只说明原因。
  Future<SongLyric> saveLyrics(OnlineSong song, List<LyricLine> lines, LyricSaveTo to);

  /// 换一个来源并记住。这个来源没有歌词时返回 null，原来的选择不变。
  Future<SongLyric?> chooseLyrics(OnlineSong song, LyricChoice choice);

  /// 不要自己的修正了，返回换回去的歌词。
  Future<SongLyric> withdrawLyrics(OnlineSong song, LyricOrigin origin);
}

/// 存盘和共享用的歌词文字：逐字时间和翻译都留着，两端都能读回来。
({String lyric, String translation}) renderTimedLyrics(List<LyricLine> lines) {
  int ms(Duration value) => value.isNegative ? 0 : value.inMilliseconds;
  String stamp(Duration value) {
    final time = ms(value);
    String pad(int number, int width) => '$number'.padLeft(width, '0');
    return '[${pad(time ~/ 60000, 2)}:${pad(time ~/ 1000 % 60, 2)}.${pad(time % 1000, 3)}]';
  }

  String plain(String text) => text.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ');
  final main = <String>[], extra = <String>[];
  for (final line in lines) {
    if (line.text.trim().isEmpty) continue;
    if (line.words.isEmpty) {
      main.add('${stamp(line.time)}${plain(line.text).trim()}');
    } else {
      final end = line.words.map((word) => word.time + word.duration).reduce((a, b) => a > b ? a : b);
      main.add(
        '[${ms(line.time)},${ms(end - line.time)}]'
        '${[for (final word in line.words) '(${ms(word.time)},${ms(word.duration)},0)${plain(word.text)}'].join()}',
      );
    }
    if (line.translation.trim().isNotEmpty) extra.add('${stamp(line.time)}${plain(line.translation).trim()}');
  }
  return (lyric: main.join('\n'), translation: extra.join('\n'));
}
