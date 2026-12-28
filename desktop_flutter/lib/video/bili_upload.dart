import 'dart:typed_data';
import 'dart:ui' as ui;

import '../i18n/tr.dart';
import 'bili_client.dart';

/// 单张图片的大小上限。
const pictureMaxBytes = 10 * 1024 * 1024;

/// 一条评论最多几张图。
const commentMaxPictures = 9;

/// 图片格式，按文件开头的内容认，不看扩展名。
enum PictureKind {
  jpeg('image/jpeg', 'jpg'),
  png('image/png', 'png'),
  gif('image/gif', 'gif'),
  webp('image/webp', 'webp');

  const PictureKind(this.mime, this.extension);

  final String mime;
  final String extension;
}

PictureKind? pictureKind(List<int> bytes) {
  bool at(int offset, List<int> head) {
    if (bytes.length < offset + head.length) return false;
    for (var i = 0; i < head.length; i++) {
      if (bytes[offset + i] != head[i]) return false;
    }
    return true;
  }

  if (at(0, const [0xFF, 0xD8, 0xFF])) return PictureKind.jpeg;
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return PictureKind.png;
  if (at(0, const [0x47, 0x49, 0x46, 0x38])) return PictureKind.gif;
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) && at(8, const [0x57, 0x45, 0x42, 0x50])) return PictureKind.webp;
  return null;
}

/// 会不会动：GIF 数到第二帧，WebP 看文件头的标记。
bool isAnimatedPicture(List<int> bytes) => switch (pictureKind(bytes)) {
  PictureKind.gif => _gifHasFrames(bytes),
  // VP8X 块的第 2 位是「有动画」
  PictureKind.webp =>
    bytes.length > 20 && String.fromCharCodes(bytes.sublist(12, 16)) == 'VP8X' && bytes[20] & 0x02 != 0,
  _ => false,
};

bool _gifHasFrames(List<int> b) {
  if (b.length < 13) return false;
  int table(int flags) => flags & 0x80 != 0 ? 3 * (1 << ((flags & 7) + 1)) : 0;
  var at = 13 + table(b[10]);
  var frames = 0;
  void skipBlocks() {
    while (at < b.length) {
      final size = b[at++];
      if (size == 0) return;
      at += size;
    }
  }

  while (at < b.length) {
    switch (b[at++]) {
      case 0x21:
        at++;
        skipBlocks();
      case 0x2C:
        if (++frames > 1) return true;
        if (at + 9 > b.length) return false;
        at += 9 + table(b[at + 8]) + 1;
        skipBlocks();
      default:
        return false;
    }
  }
  return false;
}

/// 传到 B 站图床以后的图片。
class UploadedPicture {
  const UploadedPicture(this.url, this.width, this.height, this.sizeKb);

  final String url;
  final int width;
  final int height;
  final double sizeKb;
}

/// 读出来的内容能不能直接上传；静止的 WebP 和太大的照片转成 PNG，动图转了就不动了，所以直接说明。
Future<Uint8List> uploadablePicture(Uint8List bytes, {Future<Uint8List?> Function(Uint8List)? convert}) async {
  final kind = pictureKind(bytes);
  const limit = pictureMaxBytes ~/ 1024 ~/ 1024;
  final tooLarge = BiliException(tr('图片太大了，一张最多 {size} MB', {'size': limit}));
  if (isAnimatedPicture(bytes)) {
    if (kind != PictureKind.gif) throw BiliException(tr('动图只能发 GIF 格式的'));
    if (bytes.length > pictureMaxBytes) throw BiliException(tr('动图太大了，最多 {size} MB', {'size': limit}));
    return bytes;
  }
  if (kind != null && kind != PictureKind.webp) {
    if (bytes.length > pictureMaxBytes) throw tooLarge;
    return bytes;
  }
  final converted = await (convert ?? _asPng)(bytes);
  if (converted == null) throw BiliException(tr('这个文件不是图片，或者格式不支持'));
  if (converted.length > pictureMaxBytes) throw tooLarge;
  return converted;
}

Future<Uint8List?> _asPng(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

extension BiliUpload on BiliClient {
  /// 上传一张图片。[purpose] 是用途：评论用 new_dyn，私信用 im。
  Future<UploadedPicture> uploadPicture(Uint8List bytes, {String purpose = 'new_dyn', BiliCancel? cancel}) async {
    final kind = pictureKind(bytes);
    if (kind == null || kind == PictureKind.webp) throw BiliException(tr('只能发 JPG、PNG、GIF 图片'));
    if (bytes.length > pictureMaxBytes) {
      throw BiliException(tr('图片太大了，一张最多 {size} MB', {'size': pictureMaxBytes ~/ 1024 ~/ 1024}));
    }
    final data = await postFile(
      'https://api.bilibili.com/x/dynamic/feed/draw/upload_bfs',
      {'category': 'daily', 'biz': purpose},
      file: BiliFile(field: 'file_up', name: 'image.${kind.extension}', mime: kind.mime, bytes: bytes),
      cancel: cancel,
    );
    final url = normalizeUrl(asText(data['image_url']));
    if (url.isEmpty) throw BiliException(tr('图片没有传上去，请再试一次'));
    final size = double.tryParse('${data['img_size']}') ?? 0;
    return UploadedPicture(
      url,
      asInt(data['image_width']),
      asInt(data['image_height']),
      size > 0 ? size : bytes.length / 1024,
    );
  }
}
