import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_upload.dart';
import '../neko_theme.dart';
import '../widgets/still_image.dart';

/// 选图片。测试里换掉，不会真的弹出系统窗口。
Future<List<XFile>> Function({required bool many}) pickPictures = ({required many}) async {
  final group = XTypeGroup(
    label: tr('图片'),
    extensions: const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'],
    mimeTypes: const ['image/*'],
  );
  if (many) return openFiles(acceptedTypeGroups: [group]);
  final file = await openFile(acceptedTypeGroups: [group]);
  return [?file];
};

/// 读出一张可以直接上传的图片；不行时抛出带说明的 [BiliException]。
Future<Uint8List> readPicture(XFile file) async {
  final Uint8List bytes;
  try {
    // 远远超过上限的（比如选错了视频）不读进内存
    if (await file.length() > pictureMaxBytes * 4) {
      throw BiliException(tr('图片太大了，一张最多 {size} MB', {'size': pictureMaxBytes ~/ 1024 ~/ 1024}));
    }
    bytes = await file.readAsBytes();
  } on BiliException {
    rethrow;
  } catch (_) {
    throw BiliException(tr('这张图片读不出来，换一张试试'));
  }
  return uploadablePicture(bytes);
}

class PickedPicture {
  PickedPicture(this.bytes) : animated = isAnimatedPicture(bytes);

  final Uint8List bytes;
  final bool animated;

  /// 传过一次的不用再传，发送失败重试时能省流量。
  UploadedPicture? uploaded;
}

/// 正在写的评论里要带的图片。
class CommentPictures extends ChangeNotifier {
  List<PickedPicture> items = const [];

  /// 正在传第几张；0 是没在传。
  int uploading = 0;
  BiliCancel? _cancel;
  bool _disposed = false;

  /// 逐张读进来；不能发的跳过，原因交给 [say]。
  Future<void> add(List<XFile> files, {required bool vip, required void Function(String message) say}) async {
    for (final file in files) {
      if (items.length >= commentMaxPictures) {
        say(tr('一条评论最多 {count} 张图片', {'count': commentMaxPictures}));
        return;
      }
      try {
        final picture = PickedPicture(await readPicture(file));
        if (_disposed) return;
        if (picture.animated && !vip) {
          say(tr('动图只有 B 站大会员能发，这张没有加进来'));
          continue;
        }
        items = [...items, picture];
        notifyListeners();
      } on BiliException catch (error) {
        say(error.message);
      }
    }
  }

  void remove(PickedPicture picture) {
    items = [
      for (final item in items)
        if (item != picture) item,
    ];
    notifyListeners();
  }

  void clear() {
    items = const [];
    notifyListeners();
  }

  /// 全部传完返回图床地址；中途取消返回 null，失败抛出。
  Future<List<UploadedPicture>?> upload(BiliClient client) async {
    final cancel = _cancel = BiliCancel();
    try {
      final chosen = items;
      for (final (index, picture) in chosen.indexed) {
        uploading = index + 1;
        if (!_disposed) notifyListeners();
        picture.uploaded ??= await client.uploadPicture(picture.bytes, cancel: cancel);
        if (cancel.cancelled) return null;
      }
      return [for (final picture in chosen) picture.uploaded!];
    } catch (_) {
      if (cancel.cancelled) return null;
      rethrow;
    } finally {
      uploading = 0;
      _cancel = null;
      if (!_disposed) notifyListeners();
    }
  }

  /// 传图片时可以取消；已经在提交评论就来不及了。
  void cancel() => _cancel?.cancel();

  @override
  void dispose() {
    _disposed = true;
    _cancel?.cancel();
    super.dispose();
  }
}

/// 选好的图片，点右上角的叉去掉。
class PickedPictureStrip extends StatelessWidget {
  const PickedPictureStrip({super.key, required this.pictures, required this.locked});

  final CommentPictures pictures;

  /// 正在发送，不能再删。
  final bool locked;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: NekoSpace.sm,
    runSpacing: NekoSpace.sm,
    children: [
      for (final picture in pictures.items)
        SizedBox.square(
          dimension: 76,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image(
                  image: StillImage(ResizeImage(MemoryImage(picture.bytes), width: 160)),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    child: const Icon(Icons.image_outlined),
                  ),
                ),
              ),
              if (picture.animated) const Positioned(left: 4, bottom: 4, child: GifBadge()),
              if (!locked)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Semantics(
                    button: true,
                    label: tr('去掉这张图片'),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => pictures.remove(picture),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(color: Color(0xB3000000), shape: BoxShape.circle),
                        child: const Icon(Icons.close, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
    ],
  );
}

/// 图片角上的「动图」。
class GifBadge extends StatelessWidget {
  const GifBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(4)),
    child: Text(
      tr('动图'),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10, color: Colors.white),
    ),
  );
}
