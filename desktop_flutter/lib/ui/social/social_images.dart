import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/social_community.dart';
import '../../i18n/tr.dart';
import '../../social_pictures.dart';
import '../neko_theme.dart';
import '../video/comment_pictures.dart' show pickPictures;
import '../video/video_images.dart' show showImageViewer;

class _Picture extends StatelessWidget {
  const _Picture({required this.url, this.width, this.fit = BoxFit.cover});
  final String url;

  /// 解到多宽；不给就是原图。
  final double? width;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Image.network(
      url,
      fit: fit,
      cacheWidth: width == null ? null : (width! * MediaQuery.devicePixelRatioOf(context)).round(),
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : ColoredBox(color: colors.surfaceContainerHigh),
      errorBuilder: (_, _, _) => ColoredBox(
        color: colors.surfaceContainerHigh,
        child: Center(child: Icon(Icons.broken_image_outlined, color: colors.onSurfaceVariant)),
      ),
    );
  }
}

/// 动态和私信里的图片：一张时照原来的比例，多张排成三列方格，点开看大图。
class SocialImages extends StatelessWidget {
  const SocialImages({super.key, required this.images, this.size = 120});
  final List<SocialImage> images;

  /// 一格多大。
  final double size;

  static const _gap = 6.0;

  void _open(BuildContext context, int index) => unawaited(
    showImageViewer(
      context,
      [for (final image in images) image.url],
      index,
      picture: (url, _) => _Picture(url: url, fit: BoxFit.contain),
    ),
  );

  Widget _tile(BuildContext context, int index, double width, double height) {
    // 横图裁成方格时比格子宽，要解得大一些才清楚
    final aspect = images[index].aspect;
    final decoded = images.length > 1 && aspect > 1 ? height * aspect.clamp(1, 3) : width;
    return Semantics(
      button: true,
      label: tr('查看图片'),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(NekoRadius.control),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _Picture(url: images[index].url, width: decoded),
              InkWell(onTap: () => _open(context, index)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (images.length == 1) {
      final aspect = images.single.aspect.clamp(.5, 2.2);
      final longest = size * 2.2;
      return LayoutBuilder(
        builder: (context, limits) {
          final width = (aspect >= 1 ? longest : longest * aspect).clamp(0.0, limits.maxWidth);
          return Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: _tile(context, 0, width, width / aspect),
          );
        },
      );
    }
    return LayoutBuilder(
      builder: (context, limits) {
        final side = ((limits.maxWidth - _gap * 2) / 3).floorToDouble().clamp(24.0, size);
        return SizedBox(
          width: images.length == 2 ? side * 2 + _gap : side * 3 + _gap * 2,
          child: Wrap(
            spacing: _gap,
            runSpacing: _gap,
            children: [for (var index = 0; index < images.length; index++) _tile(context, index, side, side)],
          ),
        );
      },
    );
  }
}

/// 选图片加进来；太多了会说一声。
Future<void> pickInto(PictureUploads pictures, void Function(String message)? say) async {
  final files = await pickPictures(many: true);
  if (files.isEmpty) return;
  if (!pictures.add(files)) say?.call(tr('一次最多 {count} 张图片，多的没有加进来', {'count': PictureUploads.limit}));
}

/// 选好的图片：右上角的叉去掉，没传成的点一下重试。
class PictureStrip extends StatelessWidget {
  const PictureStrip({super.key, required this.pictures, this.locked = false, this.onAdd});
  final PictureUploads pictures;

  /// 正在发，不能再改。
  final bool locked;

  /// 给了就在最后放一个「加图片」的格子。
  final VoidCallback? onAdd;

  static const _side = 80.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: pictures,
    builder: (context, _) => Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      children: [
        for (final image in pictures.items) _tile(context, image),
        if (onAdd != null && !pictures.isFull)
          Tooltip(
            message: tr('加图片'),
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(NekoRadius.control),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: locked ? null : onAdd,
                child: const SizedBox.square(dimension: _side, child: Icon(Icons.add_photo_alternate_outlined)),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _tile(BuildContext context, PickedImage image) {
    final colors = Theme.of(context).colorScheme;
    final bytes = image.bytes;
    return SizedBox.square(
      dimension: _side,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (bytes == null)
              ColoredBox(color: colors.surfaceContainerHigh)
            else
              Image.memory(
                bytes,
                fit: BoxFit.cover,
                cacheHeight: (_side * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (_, _, _) => ColoredBox(color: colors.surfaceContainerHigh),
              ),
            if (image.error case final error?)
              Tooltip(
                message: error,
                child: Material(
                  color: const Color(0xB3000000),
                  child: InkWell(
                    onTap: locked ? null : () => pictures.retry(image),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.refresh_rounded, size: 20, color: Colors.white),
                        Text(
                          tr('没传成，重试'),
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (image.uploaded == null)
              Semantics(
                label: tr('正在上传'),
                child: const ColoredBox(
                  color: Color(0x66000000),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (!locked)
              Positioned(
                top: 2,
                right: 2,
                child: Semantics(
                  button: true,
                  label: tr('去掉这张图片'),
                  child: Material(
                    color: const Color(0xB3000000),
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => pictures.remove(image),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.close, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
