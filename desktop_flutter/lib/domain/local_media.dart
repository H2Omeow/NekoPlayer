import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 能当音乐放的和能当视频放的扩展名。
const musicExtensions = ['mp3', 'flac', 'wav', 'm4a', 'aac', 'ogg', 'opus', 'ape', 'wma', 'alac'];
const videoExtensions = [
  'mp4', 'mkv', 'webm', 'mov', 'm4v', 'avi', 'flv', 'wmv', 'ts', 'm2ts', 'mpg', 'mpeg', '3gp', 'rmvb', //
];

String extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// 没有标签时按「歌手 - 标题」来猜。
({String title, String artist}) guessFromName(String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot <= 0 ? name : name.substring(0, dot);
  final split = stem.indexOf(' - ');
  return split <= 0
      ? (title: stem, artist: '')
      : (title: stem.substring(split + 3).trim(), artist: stem.substring(0, split).trim());
}

/// 一个本地文件的内容信息。它跟着歌单同步，别的设备靠 [fingerprint] 认出同一个文件；
/// 文件在哪个文件夹不会写进来。
class LocalMedia {
  const LocalMedia({
    this.fingerprint = '',
    this.name = '',
    this.size = 0,
    this.video = false,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.duration = Duration.zero,
    this.format = '',
    this.bitrate = 0,
    this.sampleRate = 0,
    this.bitDepth = 0,
    this.width = 0,
    this.height = 0,
    this.cloudId = '',
  });

  /// 同步用的来源名，也是找不到文件时歌曲的地址前缀。
  static const source = 'local';
  static const prefix = '$source:';

  final String fingerprint;

  /// 文件名，带扩展名。
  final String name;
  final int size;
  final bool video;
  final String title;
  final String artist;
  final String album;
  final Duration duration;

  /// 编码或容器，例如 FLAC。
  final String format;

  /// 比特每秒。
  final int bitrate;
  final int sampleRate;

  /// 有损格式没有位深，为 0。
  final int bitDepth;
  final int width;
  final int height;

  /// 传到自己的云存储以后的文件编号。
  final String cloudId;

  /// 标题是从文件里读出来的，不是按文件名猜的。
  bool get tagged => title.isNotEmpty && title != guessFromName(name).title;

  /// 不是导入来的歌没有固定的路径，在歌单里用它当编号。
  String get key => '$prefix$fingerprint';

  static bool isKey(String path) => path.startsWith(prefix);

  LocalMedia copyWith({String? fingerprint, String? cloudId}) => LocalMedia(
    fingerprint: fingerprint ?? this.fingerprint,
    name: name,
    size: size,
    video: video,
    title: title,
    artist: artist,
    album: album,
    duration: duration,
    format: format,
    bitrate: bitrate,
    sampleRate: sampleRate,
    bitDepth: bitDepth,
    width: width,
    height: height,
    cloudId: cloudId ?? this.cloudId,
  );

  factory LocalMedia.fromJson(
    Map<String, dynamic> json, {
    String? fingerprint,
    String? title,
    String? artist,
  }) {
    String text(String key) => json[key] is String ? json[key] as String : '';
    int number(String key) => json[key] is num ? (json[key] as num).toInt() : 0;
    return LocalMedia(
      fingerprint: fingerprint ?? text('hash'),
      name: text('name'),
      size: number('size'),
      video: json['kind'] == 'video',
      title: title ?? text('title'),
      artist: artist ?? text('artist'),
      album: text('album'),
      duration: Duration(milliseconds: number('duration')),
      format: text('format'),
      bitrate: number('bitrate'),
      sampleRate: number('sampleRate'),
      bitDepth: number('bitDepth'),
      width: number('width'),
      height: number('height'),
      cloudId: text('cloudId'),
    );
  }

  /// 同步条目里 `local` 那一段；标识、标题和歌手写在外层，和在线歌曲一样。
  Map<String, dynamic> toCloudJson() => {
    'name': name,
    'size': size,
    'kind': video ? 'video' : 'audio',
    if (album.isNotEmpty) 'album': album,
    if (duration > Duration.zero) 'duration': duration.inMilliseconds,
    if (format.isNotEmpty) 'format': format,
    if (bitrate > 0) 'bitrate': bitrate,
    if (sampleRate > 0) 'sampleRate': sampleRate,
    if (bitDepth > 0) 'bitDepth': bitDepth,
    if (width > 0) 'width': width,
    if (height > 0) 'height': height,
    if (cloudId.isNotEmpty) 'cloudId': cloudId,
  };

  Map<String, dynamic> toJson() => {
    if (fingerprint.isNotEmpty) 'hash': fingerprint,
    'title': title,
    'artist': artist,
    ...toCloudJson(),
  };

  /// 音质：采样率、位深、码率；视频先写分辨率。没读出来的不写。
  String get quality => [
    if (video && height > 0) '$width×$height',
    if (sampleRate > 0) '${_short(sampleRate / 1000)} kHz',
    if (bitDepth > 0) '$bitDepth bit',
    if (bitrate > 0) '${(bitrate / 1000).round()} kbps',
  ].join(' · ');

  static String _short(double value) =>
      value.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
}

const _sampleBytes = 64 * 1024;

/// 认文件用的标识：大小加上开头、正中、结尾各 64 KB 的 SHA-256，取前 32 位十六进制。
/// 几个 GB 的视频也只读这三段；两端算法必须一样，改了就认不出以前同步的歌。
///
/// 大小相同、三段也相同，只有别处不同的两个文件会被当成同一个。正常的歌和视频不会这样，
/// 只有特意改过中间一小段的副本才会。
Future<String> mediaFingerprint(File file) async {
  final reader = await file.open();
  try {
    final size = await reader.length();
    final bytes = BytesBuilder(copy: false)
      ..add((ByteData(8)..setUint64(0, size)).buffer.asUint8List());
    if (size <= _sampleBytes * 3) {
      bytes.add(await reader.read(size));
    } else {
      for (final start in [0, size ~/ 2 - _sampleBytes ~/ 2, size - _sampleBytes]) {
        await reader.setPosition(start);
        bytes.add(await reader.read(_sampleBytes));
      }
    }
    return '${sha256.convert(bytes.takeBytes())}'.substring(0, 32);
  } finally {
    await reader.close();
  }
}
