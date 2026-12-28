import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as jpeg;
import 'package:media_kit/media_kit.dart';

import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'wallpaper.dart';

/// 存到云端时附带的小图最多这么大。
const maxWallpaperThumb = 64 * 1024;

/// 一张壁纸有多大、视频有多长。
class WallpaperFacts {
  const WallpaperFacts(this.width, this.height, {this.duration = 0, this.poster, this.thumb});
  final int width;
  final int height;
  final int duration;

  /// 视频不放时显示的那一帧。
  final Uint8List? poster;

  /// 列表里用的小图。
  final Uint8List? thumb;
}

typedef WallpaperProbe = Future<WallpaperFacts> Function(String path, WallpaperKind kind);

Future<WallpaperFacts> probeWallpaper(String path, WallpaperKind kind) =>
    kind == WallpaperKind.video ? _probeVideo(path) : _probeImage(path);

Future<WallpaperFacts> _probeImage(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    final (width, height) = await _size(bytes);
    return WallpaperFacts(width, height, thumb: await smallPicture(bytes));
  } on FileSystemException {
    rethrow;
  } on Object {
    throw MusicSearchException(tr('图片打不开，可能已经损坏。'));
  }
}

Future<(int, int)> _size(Uint8List bytes) async {
  var size = (0, 0);
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      size = (width, height);
      return const ui.TargetImageSize(width: 16);
    },
  );
  codec.dispose();
  return size;
}

/// 缩成 [maxWallpaperThumb] 以内的 JPG。
Future<Uint8List?> smallPicture(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) =>
        width > height ? const ui.TargetImageSize(width: 480) : const ui.TargetImageSize(height: 480),
  );
  final image = (await codec.getNextFrame()).image;
  final (width, height) = (image.width, image.height);
  final data = await image.toByteData();
  image.dispose();
  codec.dispose();
  if (data == null) return null;
  final pixels = jpeg.Image.fromBytes(width: width, height: height, bytes: data.buffer, numChannels: 4);
  for (final quality in const [82, 65, 45, 25]) {
    final small = jpeg.encodeJpg(pixels, quality: quality);
    if (small.length <= maxWallpaperThumb) return small;
  }
  return null;
}

/// 用播放内核打开，不出声也不显示，截下一帧就关掉。
Future<WallpaperFacts> _probeVideo(String path) async {
  final player = Player(configuration: const PlayerConfiguration(muted: true, vo: 'null'));
  try {
    final native = player.platform;
    if (native is NativePlayer) await native.setProperty('vid', 'auto');
    final sized = player.stream.videoParams.firstWhere((params) => (params.dw ?? 0) > 0 && (params.dh ?? 0) > 0);
    final timed = player.stream.duration.firstWhere((duration) => duration > Duration.zero);
    // 先等着，免得还没开始等它就已经报过了
    final facts = Future.wait<Object>([sized, timed]).timeout(const Duration(seconds: 15));
    await player.open(Media(File(path).absolute.path), play: false);
    final [Object params, Object duration] = await facts;
    final view = params as VideoParams;
    // 手机竖着拍的视频是横着存的
    final turned = (view.rotate ?? 0) % 180 != 0;
    Uint8List? poster;
    for (var tries = 0; poster == null && tries < 10; tries++) {
      poster = await player.screenshot(format: 'image/jpeg');
      if (poster == null) await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (poster == null) throw StateError('no frame');
    return WallpaperFacts(
      turned ? view.dh! : view.dw!,
      turned ? view.dw! : view.dh!,
      duration: (duration as Duration).inMilliseconds,
      poster: poster,
      thumb: await smallPicture(poster),
    );
  } on Object {
    throw MusicSearchException(tr('视频打不开，可能已经损坏或者格式不支持。'));
  } finally {
    await player.dispose();
  }
}
