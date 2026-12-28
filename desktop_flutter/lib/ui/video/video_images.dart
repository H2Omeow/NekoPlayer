import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import 'comment_pictures.dart';
import 'video_widgets.dart';

bool isGifUrl(String url) => (Uri.tryParse(url)?.path ?? url).toLowerCase().contains('.gif');

/// 评论和动态里的图片网格：1 张大一些，多张排成三列的方格，点开看大图。
class ImageThumbs extends StatelessWidget {
  const ImageThumbs({super.key, required this.urls, this.aspect = 1, this.size = 108, this.columns = 3});

  final List<String> urls;

  /// 只有一张图时的宽高比。
  final double aspect;
  final double size;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final single = urls.length == 1;
    final ratio = aspect.clamp(0.5, 2.2);
    final width = single ? (ratio >= 1 ? size * 1.7 : size * 1.7 * ratio) : size;
    final height = single ? width / ratio : size;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: single ? double.infinity : size * columns + 6 * (columns - 1) + 1),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (index, url) in urls.indexed)
            Semantics(
              button: true,
              label: tr('查看图片'),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => unawaited(showImageViewer(context, urls, index)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 横图裁成方格时比格子宽，所以多取一倍。动图在这里只显示第一帧，点开才动
                        VideoCoverImage(url: url, width: width * 2, still: true),
                        if (isGifUrl(url)) const Positioned(right: 4, bottom: 4, child: GifBadge()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 看大图。[picture] 自己画每张图，不给就按 B 站的图来取；`current` 是不是正在看的那张。
Future<void> showImageViewer(
  BuildContext context,
  List<String> urls,
  int index, {
  Widget Function(String url, bool current)? picture,
}) => showDialog<void>(
  context: context,
  useSafeArea: false,
  barrierColor: const Color(0xE6000000),
  builder: (_) => _ImageViewer(urls: urls, initial: index, picture: picture),
);

class _ImageViewer extends StatefulWidget {
  const _ImageViewer({required this.urls, required this.initial, this.picture});

  final List<String> urls;
  final int initial;
  final Widget Function(String url, bool current)? picture;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late final controller = PageController(initialPage: widget.initial);
  late int index = widget.initial;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _go(int step) {
    final next = index + step;
    if (next < 0 || next >= widget.urls.length) return;
    unawaited(controller.animateToPage(next, duration: const Duration(milliseconds: 200), curve: Curves.easeOut));
  }

  @override
  Widget build(BuildContext context) {
    final many = widget.urls.length > 1;
    Widget arrow(IconData icon, String tooltip, int step, bool enabled) =>
        IconButton.filledTonal(onPressed: enabled ? () => _go(step) : null, tooltip: tooltip, icon: Icon(icon));
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: controller,
                itemCount: widget.urls.length,
                onPageChanged: (value) => setState(() => index = value),
                itemBuilder: (context, page) => GestureDetector(
                  onTap: () => Navigator.of(context).maybePop(),
                  child: InteractiveViewer(
                    maxScale: 6,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: many ? 72 : 24, vertical: 56),
                      child:
                          widget.picture?.call(widget.urls[page], page == index) ??
                          // 只有正在看的这张会动
                          VideoCoverImage(
                            url: widget.urls[page],
                            fit: BoxFit.contain,
                            still: page != index && isGifUrl(widget.urls[page]),
                          ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: IconButton.filledTonal(
                  onPressed: () => Navigator.of(context).maybePop(),
                  tooltip: tr('关闭'),
                  icon: const Icon(Icons.close),
                ),
              ),
              if (many) ...[
                Positioned(
                  left: 12,
                  top: 0,
                  bottom: 0,
                  child: Center(child: arrow(Icons.chevron_left, tr('上一张'), -1, index > 0)),
                ),
                Positioned(
                  right: 12,
                  top: 0,
                  bottom: 0,
                  child: Center(child: arrow(Icons.chevron_right, tr('下一张'), 1, index < widget.urls.length - 1)),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 20,
                  child: Text(
                    '${index + 1} / ${widget.urls.length}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
