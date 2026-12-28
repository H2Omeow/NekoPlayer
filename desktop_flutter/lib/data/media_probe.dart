import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as paths;

import '../diagnostics/crash_log.dart';
import '../domain/local_media.dart';
import '../playback/dsp_playback_engine.dart';
import 'text_decoder.dart';

/// 读出一个文件的标题、歌手、时长、音质等；标识另外算。
typedef MediaProbe = Future<LocalMedia> Function(String path, int size);

/// 用自带的 ffprobe 读。读不出来的（格式不认识、文件坏了）只按文件名来。
Future<LocalMedia> probeMedia(String path, int size) async {
  Process? process;
  try {
    process = await Process.start(DspPlaybackEngine.executable('ffprobe'), [
      '-v', 'error', '-threads', '1', '-protocol_whitelist', 'file,pipe', //
      '-show_format', '-show_streams', '-of', 'json', path,
    ]);
    unawaited(process.stderr.drain<void>().catchError((Object _) {}));
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in process.stdout.timeout(const Duration(seconds: 15))) {
      bytes.add(chunk);
      // 正常只有几 KB；内嵌的封面不会输出
      if (bytes.length > 1024 * 1024) break;
    }
    return await describeMedia(path, size, jsonDecode(utf8.decode(bytes.takeBytes(), allowMalformed: true)));
  } catch (failure) {
    CrashLog.warn('local', 'Cannot read media info: ${failure.runtimeType}');
    return describeMedia(path, size, null);
  } finally {
    process?.kill();
  }
}

/// 把 ffprobe 的结果整理成文件信息。
Future<LocalMedia> describeMedia(String path, int size, Object? probed) async {
  final name = paths.basename(path);
  final report = probed is Map<String, dynamic> ? probed : const <String, dynamic>{};
  final format = report['format'] is Map<String, dynamic>
      ? report['format'] as Map<String, dynamic>
      : const <String, dynamic>{};
  final streams = [
    if (report['streams'] is List)
      for (final stream in report['streams'] as List)
        if (stream is Map<String, dynamic>) stream,
  ];
  Map<String, dynamic> stream(String type) =>
      streams
          .where((item) => item['codec_type'] == type && (item['disposition'] as Map?)?['attached_pic'] != 1)
          .firstOrNull ??
      const {};
  final audio = stream('audio');
  final picture = stream('video');
  final tags = <String, String>{
    // Ogg 把标签写在音频流里，别的写在文件上
    for (final source in [audio['tags'], format['tags']])
      if (source is Map)
        for (final MapEntry(:key, :value) in source.entries) '$key'.toLowerCase(): '$value'.trim(),
  };
  int number(Object? value) => double.tryParse('$value')?.round() ?? 0;
  final seconds = double.tryParse('${format['duration'] ?? audio['duration']}') ?? 0;
  // 只有声音的 mp4 当音乐
  final video = videoExtensions.contains(extensionOf(name)) && (picture.isNotEmpty || audio.isEmpty);
  final guess = guessFromName(name);
  final title = await fixTagText(tags['title'] ?? '');
  final artist = await fixTagText(tags['artist'] ?? tags['album_artist'] ?? '');
  final bitrate = number(audio['bit_rate']);
  final codec = '${audio['codec_name'] ?? ''}';
  return LocalMedia(
    name: name,
    size: size,
    video: video,
    title: title.isEmpty ? guess.title : title,
    artist: artist.isEmpty ? guess.artist : artist,
    album: await fixTagText(tags['album'] ?? ''),
    duration: Duration(milliseconds: seconds.isFinite && seconds > 0 ? (seconds * 1000).round() : 0),
    format: video ? extensionOf(name).toUpperCase() : _formatName(codec, name),
    // 视频要整个文件的码率；音乐优先用音频自己的，不把封面图片算进去
    bitrate: video || bitrate <= 0 ? number(format['bit_rate']) : bitrate,
    sampleRate: number(audio['sample_rate']),
    bitDepth: _lossless(codec)
        ? [number(audio['bits_per_raw_sample']), number(audio['bits_per_sample'])].firstWhere(
            (bits) => bits > 0,
            orElse: () => 0,
          )
        : 0,
    width: video ? number(picture['width']) : 0,
    height: video ? number(picture['height']) : 0,
  );
}

bool _lossless(String codec) =>
    const {'flac', 'alac', 'ape', 'wmalossless', 'tta', 'wavpack'}.contains(codec) || codec.startsWith('pcm_');

String _formatName(String codec, String name) => switch (codec) {
  'mp3' => 'MP3',
  'aac' => 'AAC',
  'alac' => 'ALAC',
  'flac' => 'FLAC',
  'vorbis' => 'OGG',
  'opus' => 'OPUS',
  'ape' => 'APE',
  _ when codec.startsWith('wma') => 'WMA',
  _ when codec.startsWith('pcm_') => 'WAV',
  _ => extensionOf(name).toUpperCase(),
};

/// 老的 MP3 常把 GBK 的中文当成西欧文字存，读出来是「ÖÜ½ÜÂ×」这样的。只有非 ASCII 的字符都成对、
/// 又都落在常用汉字的范围里才转换，真正的西欧文字（Björk）不会被改。
Future<String> fixTagText(String text) async {
  if (!RegExp(r'^[\x00-\x7f]*(?:[\xb0-\xf7][\xa1-\xfe][\x00-\x7f]*)+$').hasMatch(text)) return text;
  return decodeText(Uint8List.fromList(text.codeUnits));
}
