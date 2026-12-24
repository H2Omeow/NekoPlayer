import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_space.dart';
import '../neko_theme.dart';
import 'video_feedback.dart';
import 'video_hub.dart';
import 'video_images.dart';
import 'video_widgets.dart';

/// 在系统浏览器里打开 B 站网页；测试里可以换掉。
Future<bool> Function(Uri uri) openBiliWeb = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// 一条动态。
class DynamicCard extends StatelessWidget {
  const DynamicCard({super.key, required this.item, required this.hub});

  final BiliDynamic item;
  final VideoHub hub;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant);
    Widget count(IconData icon, int value) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: colors.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(formatCount(value), style: small),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(bottom: NekoSpace.md),
      padding: const EdgeInsets.all(NekoSpace.lg),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(NekoRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              VideoAvatar(url: item.face, radius: 18),
              const SizedBox(width: NekoSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      [item.time, item.action].where((part) => part.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: NekoSpace.md),
          _DynamicContent(item: item, hub: hub),
          if (item.origin != null || item.originMissing) ...[
            const SizedBox(height: NekoSpace.md),
            _buildOrigin(context),
          ],
          const SizedBox(height: NekoSpace.md),
          Wrap(
            spacing: NekoSpace.xl,
            runSpacing: NekoSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              count(Icons.reply_outlined, item.forwards),
              count(Icons.mode_comment_outlined, item.comments),
              count(Icons.thumb_up_outlined, item.likes),
              if (item.id.isNotEmpty) _WebLink(url: item.webUrl),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOrigin(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final origin = item.origin;
    return Container(
      padding: const EdgeInsets.all(NekoSpace.md),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      child: origin == null || item.originMissing
          ? Text(tr('原动态已被删除'), style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: origin.mid > 0
                        ? () => hub.openSpace(context, origin.mid, name: origin.name, face: origin.face)
                        : null,
                    child: Text(
                      '@${origin.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(color: colors.primary),
                    ),
                  ),
                ),
                const SizedBox(height: NekoSpace.sm),
                _DynamicContent(item: origin, hub: hub),
                if (!origin.recognized && origin.id.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: NekoSpace.sm),
                      child: _WebLink(url: origin.webUrl),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _WebLink extends StatelessWidget {
  const _WebLink({required this.url});

  final String url;

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await openBiliWeb(Uri.parse(url));
    } catch (_) {
      // 没有能打开网页的程序
    }
    if (!opened && context.mounted) showVideoToast(context, tr('无法打开浏览器'));
  }

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(4),
    onTap: () => unawaited(_open(context)),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        tr('在 B 站查看'),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    ),
  );
}

/// 动态的正文：标题、文字、图片、视频或专栏。
class _DynamicContent extends StatefulWidget {
  const _DynamicContent({required this.item, required this.hub});

  final BiliDynamic item;
  final VideoHub hub;

  @override
  State<_DynamicContent> createState() => _DynamicContentState();
}

class _DynamicContentState extends State<_DynamicContent> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final item = widget.item;
    final bare = item.text.isEmpty && item.title.isEmpty && !item.recognized;
    final blocks = <Widget>[
      if (item.title.isNotEmpty)
        Text(item.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
      if (item.text.isNotEmpty) _buildText(context),
      if (bare) Text(tr('这种动态暂时无法在软件里显示'), style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
      if (item.images.isNotEmpty)
        LayoutBuilder(
          builder: (context, box) {
            final first = item.images.first;
            // 三张一行，窗口窄的时候跟着缩小
            final size = ((box.maxWidth - 12) / 3).clamp(60.0, 150.0);
            return ImageThumbs(
              urls: [for (final image in item.images) image.url],
              aspect: first.width > 0 && first.height > 0 ? first.width / first.height : 1,
              size: size,
              columns: 3,
            );
          },
        ),
      if (item.video != null) _buildVideo(context, item.video!),
      if (item.link != null) _buildLink(context, item.link!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, block) in blocks.indexed) ...[if (index > 0) const SizedBox(height: NekoSpace.sm), block],
      ],
    );
  }

  Widget _buildText(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final theme = Theme.of(context);
      final style = theme.textTheme.bodyMedium?.copyWith(height: 1.6);
      final measure = TextPainter(
        text: TextSpan(text: widget.item.text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 6,
      )..layout(maxWidth: box.maxWidth);
      final long = measure.didExceedMaxLines;
      measure.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.item.text,
            style: style,
            maxLines: long && !expanded ? 6 : null,
            overflow: long && !expanded ? TextOverflow.ellipsis : null,
          ),
          if (long)
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () => setState(() => expanded = !expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  expanded ? tr('收起') : tr('展开'),
                  style: theme.textTheme.labelLarge?.copyWith(fontSize: 13, color: theme.colorScheme.primary),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _buildVideo(BuildContext context, BiliVideo video) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return VideoMenuRegion(
      hub: widget.hub,
      video: video,
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(NekoRadius.control),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.hub.openVideo(context, video),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                VideoCoverThumb(video: video, width: (box.maxWidth * 0.38).clamp(110.0, 190.0)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500, height: 1.4),
                        ),
                        const SizedBox(height: 6),
                        VideoStatsRow(video: video, style: small),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLink(BuildContext context, BiliDynamicLink link) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(NekoRadius.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: link.url.isEmpty ? null : () => unawaited(openBiliWeb(Uri.parse(link.url))),
        child: Row(
          children: [
            if (link.cover.isNotEmpty) SizedBox(width: 130, height: 80, child: VideoCoverImage(url: link.cover, width: 160)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(NekoSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      link.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                    ),
                    if (link.desc.isNotEmpty)
                      Text(
                        link.desc,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
