import 'dart:async';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'domain/online_music.dart';
import 'domain/social_community.dart';
import 'i18n/tr.dart';
import 'social_controller.dart';

/// 服务器最多收 3 MB。
const maxSocialPicture = 3 * 1024 * 1024;
const _longest = 2048;
const _shortest = 16;

/// 比这大的不读进内存，多半是选错了文件。
const _maxFile = 80 * 1024 * 1024;
const _maxPixels = 120 * 1000 * 1000;

/// 把一张图处理成能传的样子。测试里换掉，不开后台。
Future<Uint8List?> Function(Uint8List bytes) preparePicture = (bytes) => Isolate.run(() => packSocialPicture(bytes));

/// 转正、缩小、铺白底，存成 JPEG。打不开的返回 null。
///
/// 服务器会去掉拍摄信息，照片要在这里就转正。动图只留第一帧。
Uint8List? packSocialPicture(Uint8List bytes) {
  final img.Image picture;
  try {
    final decoder = img.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (info == null || info.width * info.height > _maxPixels) return null;
    final decoded = decoder!.decode(bytes, frame: 0);
    if (decoded == null) return null;
    picture = _shrink(img.bakeOrientation(decoded));
  } catch (_) {
    // 坏文件会在解码的各种地方出错
    return null;
  }
  // 画到一张新图上，拍摄地点这些信息就不会跟着走；颜色配置要留着，不然颜色会偏
  final flat = img.Image(width: picture.width, height: picture.height)..iccProfile = picture.iccProfile;
  img.fill(flat, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(flat, picture.convert(format: img.Format.uint8, numChannels: 4));
  for (final quality in const [85, 75, 60]) {
    final packed = img.encodeJpg(flat, quality: quality, chroma: img.JpegChroma.yuv420);
    if (packed.length <= maxSocialPicture) return packed;
  }
  return null;
}

img.Image _shrink(img.Image picture) {
  final longest = picture.width > picture.height ? picture.width : picture.height;
  final scale = longest > _longest ? _longest / longest : 1.0;
  int side(int value) => (value * scale).round().clamp(_shortest, _longest);
  final (width, height) = (side(picture.width), side(picture.height));
  if (width == picture.width && height == picture.height) return picture;
  return img.copyResize(picture, width: width, height: height, interpolation: img.Interpolation.average);
}

/// 选好的一张图。
class PickedImage {
  PickedImage(this.file);
  final XFile file;

  /// 处理好的样子，也拿它当预览；还没处理好是 null。
  Uint8List? bytes;

  /// 传上去以后服务器给的。
  SocialImage? uploaded;

  /// 没传成的原因。
  String? error;
}

/// 要发的图片：一加进来就开始一张张传，没传成的能重试。
class PictureUploads extends ChangeNotifier {
  PictureUploads(this._upload);

  static const limit = 9;

  final Future<SocialImage> Function(Uint8List jpeg) _upload;
  List<PickedImage> items = const [];
  bool _running = false;
  bool _disposed = false;

  bool get isEmpty => items.isEmpty;
  bool get isFull => items.length >= limit;

  /// 都传好了，可以发了。
  bool get ready => items.every((item) => item.uploaded != null);
  bool get failed => items.any((item) => item.error != null);
  List<String> get keys => [for (final item in items) item.uploaded!.key];

  /// 返回 false 表示太多了，只加进来一部分。
  bool add(List<XFile> files) {
    final room = limit - items.length;
    items = [...items, for (final file in files.take(room)) PickedImage(file)];
    _changed();
    unawaited(_run());
    return files.length <= room;
  }

  void remove(PickedImage image) {
    items = [
      for (final item in items)
        if (!identical(item, image)) item,
    ];
    _changed();
  }

  void retry(PickedImage image) {
    image.error = null;
    _changed();
    unawaited(_run());
  }

  void clear() {
    items = const [];
    _changed();
  }

  /// 一张一张来：几张大照片同时解开很占内存。
  Future<void> _run() async {
    if (_running) return;
    _running = true;
    while (!_disposed) {
      final next = items.where((item) => item.uploaded == null && item.error == null).firstOrNull;
      if (next == null) break;
      try {
        final bytes = next.bytes ??= await _prepare(next.file);
        _changed();
        next.uploaded = await _upload(bytes);
      } catch (error) {
        next.error = socialFailure(error);
      }
      _changed();
    }
    _running = false;
  }

  static Future<Uint8List> _prepare(XFile file) async {
    Uint8List? packed;
    try {
      if (await file.length() > _maxFile) throw MusicSearchException(tr('这个文件太大了，换一张图片试试。'));
      packed = await preparePicture(await file.readAsBytes());
    } on MusicSearchException {
      rethrow;
    } catch (_) {
      // 文件被移走、没有权限，和打不开一样处理
    }
    return packed ?? (throw MusicSearchException(tr('这张图片打不开，换一张试试。')));
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
