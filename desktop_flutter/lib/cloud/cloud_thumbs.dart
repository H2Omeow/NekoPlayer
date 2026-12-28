import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';

import '../data/text_decoder.dart';
import '../diagnostics/crash_log.dart';
import 'apk_icon.dart';
import 'audio_cover.dart';
import 'cloud_files_client.dart';
import 'cloud_transfers.dart';
import 'file_bytes.dart';
import 'file_kind.dart';
import 'pe_icon.dart';

/// 服务器最多收 64 KB。
const maxCloudThumb = 60 * 1024;
const _side = 256;
const _maxPicture = 12 * 1024 * 1024;

/// 给要存进云存储的文件做一张小图。做不出来就返回 null，界面显示类型图标；不会抛错。
Future<Uint8List?> makeCloudThumb(String path, String name) async {
  final kind = FileKind.of(name);
  try {
    return await switch (kind) {
      FileKind.image => _picture(path),
      FileKind.video => _video(path),
      _ when kind.readable => _page(path),
      FileKind.apk ||
      FileKind.program ||
      FileKind.audio ||
      FileKind.document ||
      FileKind.sheet ||
      FileKind.slides => _inside(path, kind, name),
      _ => Future<Uint8List?>.value(),
    }.timeout(const Duration(seconds: 20));
  } on Object catch (failure) {
    CrashLog.info('cloud', 'No thumbnail for ${kind.name}: ${failure.runtimeType}');
    return null;
  }
}

/// 做一张交上去；失败了不影响文件本身，只返回 false。
Future<bool> sendCloudThumb(CloudFilesClient client, String path, String name, String fileId) async {
  final bytes = await makeCloudThumb(path, name);
  if (bytes == null) return false;
  try {
    await client.putThumb(fileId, bytes);
    return true;
  } on Object catch (failure) {
    CrashLog.info('cloud', 'Thumbnail not sent: ${failure.runtimeType}');
    return false;
  }
}

final _tried = <String>{};

/// 旧文件没有缩略图，本机又正好有原文件的，补交一张。不会为了这个去下载。返回补了几张。
Future<int> fillCloudThumbs(CloudFilesClient client, List<CloudFile> files, List<CloudTransfer> tasks) async {
  final local = {
    for (final task in tasks)
      if (task.phase == TransferPhase.done) task.fileId: task,
  };
  var added = 0;
  for (final file in files) {
    if (added >= 20) break;
    final task = local[file.id];
    if (file.thumb.isNotEmpty || file.savedFrom.isNotEmpty || task == null || task.size != file.size) continue;
    if (!_tried.add(file.id)) continue;
    // 传完以后可能改过
    if (await FileStat.stat(task.path) case final stat when stat.type != FileSystemEntityType.file || stat.size != file.size) {
      continue;
    }
    if (await sendCloudThumb(client, task.path, file.name, file.id)) added++;
  }
  return added;
}

/// 解析文件放到后台，不卡界面。
Future<Uint8List?> _inside(String path, FileKind kind, String name) =>
    Isolate.run(() => readInnerPicture(path, kind, name));

Uint8List? readInnerPicture(String path, FileKind kind, String name) {
  final opened = File(path).openSync();
  try {
    final file = FileBytes.open(opened);
    img.Image? zipped(bool Function(String name) wanted) {
      final zip = ZipPeek(file);
      final found = zip.names.where(wanted).firstOrNull;
      return _decode(found == null ? null : zip.read(found, _maxPicture));
    }

    final picture = switch (kind) {
      FileKind.program => readProgramIcon(file),
      FileKind.apk => name.toLowerCase().endsWith('.apk') ? readApkIcon(file) : zipped((name) => name == 'icon.png'),
      FileKind.audio => _decode(readAudioCover(file)),
      _ => zipped((name) {
        final lower = name.toLowerCase();
        return lower.startsWith('docprops/thumbnail.') || lower.startsWith('thumbnails/thumbnail.');
      }),
    };
    return picture == null ? null : packCloudThumb(picture);
  } finally {
    opened.closeSync();
  }
}

/// 太大的不解，免得占满内存。
img.Image? _decode(Uint8List? bytes) {
  if (bytes == null) return null;
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null || info.width * info.height > 40 * 1000 * 1000) return null;
  return decoder!.decode(bytes, frame: 0);
}

img.Image _shrink(img.Image picture, int side) {
  final longest = picture.width > picture.height ? picture.width : picture.height;
  if (longest <= side) return picture;
  int scaled(int value) => (value * side / longest).round().clamp(8, side);
  return img.copyResize(
    picture,
    width: scaled(picture.width),
    height: scaled(picture.height),
    interpolation: img.Interpolation.average,
  );
}

/// 压到 [maxCloudThumb] 以内；有透明的地方用 PNG，没有就用 JPG。
Uint8List? packCloudThumb(img.Image source) {
  final picture = _shrink(source.convert(format: img.Format.uint8, numChannels: 4), _side);
  // 服务器不收太小的图
  if (picture.width < 8 || picture.height < 8) return null;
  if (picture.any((pixel) => pixel.a < 250)) {
    for (final side in const [_side, 160, 96]) {
      final bytes = img.encodePng(_shrink(picture, side), level: 9);
      if (bytes.length <= maxCloudThumb) return bytes;
    }
    return null;
  }
  for (final quality in const [82, 65, 45]) {
    final bytes = img.encodeJpg(picture, quality: quality);
    if (bytes.length <= maxCloudThumb) return bytes;
  }
  return null;
}

Future<Uint8List?> _pack(ui.Image image) async {
  final (width, height) = (image.width, image.height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  image.dispose();
  return data == null
      ? null
      : packCloudThumb(img.Image.fromBytes(width: width, height: height, bytes: data.buffer, numChannels: 4));
}

/// 用系统的解码器，照片的方向它会转好。
Future<ui.Image> _small(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) {
      if (width * height > 200 * 1000 * 1000) throw const FormatException('picture too large');
      if (width <= _side && height <= _side) return const ui.TargetImageSize();
      return width > height ? const ui.TargetImageSize(width: _side) : const ui.TargetImageSize(height: _side);
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Uint8List?> _picture(String path) async {
  final file = File(path);
  if (await file.length() > 64 * 1024 * 1024) return null;
  return _pack(await _small(await file.readAsBytes()));
}

/// 用播放内核打开，不出声也不显示。开头常常是黑的，往后再取几次，都黑就用最后一次的。
Future<Uint8List?> _video(String path) async {
  final player = Player(configuration: const PlayerConfiguration(muted: true, vo: 'null'));
  try {
    final native = player.platform;
    if (native is NativePlayer) await native.setProperty('vid', 'auto');
    final ready = player.stream.duration
        .firstWhere((duration) => duration > Duration.zero)
        .timeout(const Duration(seconds: 8), onTimeout: () => Duration.zero);
    await player.open(Media(File(path).absolute.path), play: false);
    final length = await ready;
    Uint8List? last;
    final early = length ~/ 10;
    for (final at in {
      Duration.zero,
      early > const Duration(seconds: 3) ? const Duration(seconds: 3) : early,
      length ~/ 4,
      length ~/ 2,
    }) {
      if (at > Duration.zero) {
        await player.seek(at);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      Uint8List? shot;
      for (var tries = 0; shot == null && tries < 8; tries++) {
        shot = await player.screenshot(format: 'image/jpeg');
        if (shot == null) await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (shot == null) break;
      last = await _pack(await _small(shot)) ?? last;
      if (last != null && !isDarkPicture(img.decodeImage(last)!)) break;
    }
    return last;
  } finally {
    await player.dispose();
  }
}

bool isDarkPicture(img.Image picture) {
  var bright = 0;
  for (var y = 0; y < 12; y++) {
    for (var x = 0; x < 12; x++) {
      final pixel = picture.getPixel(x * picture.width ~/ 12, y * picture.height ~/ 12);
      if (pixel.r > 32 || pixel.g > 32 || pixel.b > 32) bright++;
    }
  }
  return bright < 8;
}

/// 看着不像文字的返回 null。
Future<String?> readableText(Uint8List head) async {
  if (head.isEmpty) return null;
  // 最后一个字可能只读到一半
  var end = head.length;
  while (end > 0 && head.length - end < 3 && head[end - 1] & 0xC0 == 0x80) {
    end--;
  }
  if (end > 0 && head[end - 1] >= 0xC0) end--;
  var text = await decodeText(head);
  if (text.contains('\uFFFD')) text = await decodeText(Uint8List.sublistView(head, 0, end));
  text = text.replaceFirst('\uFEFF', '').replaceFirst(RegExp(r'\uFFFD$'), '');
  if (text.contains(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\uFFFD]')) || text.trim().isEmpty) return null;
  return text;
}

/// 开头几行画在一张白纸上。
Future<Uint8List?> _page(String path) async {
  final file = await File(path).open();
  final Uint8List head;
  try {
    head = await file.read(4096);
  } finally {
    await file.close();
  }
  final text = await readableText(head);
  if (text == null) return null;
  final lines = text.split(RegExp(r'\r?\n')).map((line) => line.replaceAll('\t', '  ').trimRight());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..drawColor(const ui.Color(0xFFFAFAF8), ui.BlendMode.src);
  var y = 16.0;
  for (final line in lines.where((line) => line.isNotEmpty).take(8)) {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(maxLines: 1, ellipsis: '…'))
      ..pushStyle(ui.TextStyle(color: const ui.Color(0xFF34343A), fontSize: 22))
      ..addText(line.length > 60 ? String.fromCharCodes(line.runes.take(60)) : line);
    canvas.drawParagraph(builder.build()..layout(const ui.ParagraphConstraints(width: _side - 36)), ui.Offset(18, y));
    y += 29;
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(_side, _side);
  picture.dispose();
  return _pack(image);
}
