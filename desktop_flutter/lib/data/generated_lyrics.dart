import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../domain/lyric_source.dart';

/// 本机生成的字幕和歌词，一首一个 LRC 文件；视频和歌词页用同一份。删掉扩展也还在。
class GeneratedLyrics {
  GeneratedLyrics(this.directory);

  final Future<Directory> Function() directory;

  Future<File> _file(String key) async => File(p.join((await directory()).path, '${sha1.convert(utf8.encode(key))}.lrc'));

  /// 没有生成过，或者读不出来，都是 null。
  Future<SongLyric?> read(String key) async {
    try {
      final file = await _file(key);
      if (!await file.exists()) return null;
      final lyric = SongLyric(lyric: await file.readAsString(), origin: LyricOrigin.generated);
      return lyric.lines.isEmpty ? null : lyric;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String lrc) async {
    final file = await _file(key);
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    await part.writeAsString(lrc, flush: true);
    await part.rename(file.path);
  }

  Future<void> remove(String key) async {
    final file = await _file(key);
    if (await file.exists()) await file.delete();
  }
}
