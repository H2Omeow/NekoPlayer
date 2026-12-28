import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../neko_theme.dart';
import '../widgets/still_image.dart';
import 'video_hub.dart';
import 'video_feedback_menu.dart';
import 'video_music_actions.dart';

const biliImageHeaders = {
  'Referer': 'https://www.bilibili.com/',
  'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
};

/// B 站图片 CDN 的缩略图地址；别的网站或已经带参数的原样返回。
String thumbnailUrl(String url, int width) =>
    // 动图多加一个 1s，只取第一帧
    url.contains('.hdslb.com/') && !url.contains('@')
    ? '$url@${width}w${url.endsWith('.gif') ? '_1s' : ''}.webp'
    : url;

/// 最多显示 [width] 这么宽（逻辑像素）的 B 站图片：只下载、解码到这么大。
/// 原图常有两三千像素宽，一页几十张会占掉几百兆内存和显存。
ImageProvider biliImage(BuildContext context, String url, double width) {
  final pixels = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
  return ResizeImage(NetworkImage(thumbnailUrl(url, pixels), headers: biliImageHeaders), width: pixels);
}

/// 统一的封面图：带 B 站需要的 Referer，加载失败退化成占位块。
class VideoCoverImage extends StatelessWidget {
  const VideoCoverImage({super.key, required this.url, this.width, this.fit = BoxFit.cover, this.still = false});

  final String url;

  /// 最多显示多宽；不给就取原图。
  final double? width;
  final BoxFit fit;

  /// 动图只显示第一帧。
  final bool still;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (url.isEmpty) return Container(color: colors.surfaceContainerHigh);
    final ImageProvider image = switch (width) {
      final width? => biliImage(context, url, width),
      null => NetworkImage(url, headers: biliImageHeaders),
    };
    return Image(
      image: still ? StillImage(image) : image,
      fit: fit,
      errorBuilder: (_, _, _) => Container(
        color: colors.surfaceContainerHigh,
        child: Icon(Icons.movie_outlined, color: colors.onSurfaceVariant.withValues(alpha: 0.6)),
      ),
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : Container(color: colors.surfaceContainerHigh),
    );
  }
}

/// 圆形头像；没有地址或加载失败时是一个人形图标。动态头像只显示第一帧。
class VideoAvatar extends StatelessWidget {
  const VideoAvatar({super.key, required this.url, required this.radius});

  final String url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.surfaceContainerHigh,
      foregroundImage: url.isEmpty ? null : StillImage(biliImage(context, url, radius * 2)),
      // 头像取不到很常见，退回图标就行，不用当成程序错误记进日志
      onForegroundImageError: url.isEmpty ? null : (_, _) {},
      child: Icon(Icons.person_outline, size: radius * 0.9, color: colors.onSurfaceVariant),
    );
  }
}

/// 视频卡片的右键 / 长按菜单：当音乐播放、加入播放列表、添加到歌单。
class VideoMenuRegion extends StatelessWidget {
  const VideoMenuRegion({super.key, required this.hub, required this.video, required this.child});

  final VideoHub? hub;
  final BiliVideo video;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hub = this.hub;
    if (hub == null || (hub.music == null && !VideoFeedbackScope.of(context))) return child;
    return GestureDetector(
      onSecondaryTapUp: (details) => showVideoMenu(context, hub, video, details.globalPosition),
      onLongPressStart: (details) => showVideoMenu(context, hub, video, details.globalPosition),
      child: child,
    );
  }
}

/// UP 主的名字；知道是谁时可以点进主页。
class UploaderName extends StatelessWidget {
  const UploaderName({super.key, required this.video, required this.hub, required this.style});

  final BiliVideo video;
  final VideoHub? hub;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Text(video.upName, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    final hub = this.hub;
    if (hub == null || video.upMid <= 0 || video.upName.isEmpty) return text;
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () => hub.openSpace(context, video.upMid, name: video.upName, face: video.upFace),
      child: text,
    );
  }
}

/// 播放数和弹幕数，图标加数字。数据源没给的（历史记录、关注动态）不显示，免得写成「0 播放」。
class VideoStatsRow extends StatelessWidget {
  const VideoStatsRow({super.key, required this.video, required this.style});

  final BiliVideo video;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final iconSize = (style?.fontSize ?? 12) + 2;
    Widget stat(IconData icon, int count) => Flexible(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: iconSize, color: style?.color),
          const SizedBox(width: 3),
          Flexible(
            child: Text(formatCount(count), maxLines: 1, overflow: TextOverflow.clip, softWrap: false, style: style),
          ),
        ],
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (video.views > 0) stat(Icons.smart_display_outlined, video.views),
        if (video.views > 0 && video.danmakuCount > 0) const SizedBox(width: 10),
        if (video.danmakuCount > 0) stat(Icons.subtitles_outlined, video.danmakuCount),
      ],
    );
  }
}

/// 硬币：圆里一个「币」字。Material 图标只有美元符号，放在投币上不合适。和手机版是同一个图形。
class CoinIcon extends StatelessWidget {
  const CoinIcon({super.key, required this.size, required this.color, this.filled = false});

  final double size;
  final Color color;

  /// 已投币：实心圆，字镂空；没投：空心圆。
  final bool filled;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _CoinPainter(color: color, filled: filled),
  );
}

class _CoinPainter extends CustomPainter {
  const _CoinPainter({required this.color, required this.filled});

  final Color color;
  final bool filled;

  /// 「币」字轮廓，坐标按 24×24 的图标网格。
  static final _glyph = Path()
    ..addPolygon(const [
      Offset(7.25, 6.5),
      Offset(16.75, 6.5),
      Offset(16.75, 8),
      Offset(12.75, 8),
      Offset(12.75, 10),
      Offset(16.5, 10),
      Offset(16.5, 15),
      Offset(15, 15),
      Offset(15, 11.5),
      Offset(12.75, 11.5),
      Offset(12.75, 18),
      Offset(11.25, 18),
      Offset(11.25, 11.5),
      Offset(9, 11.5),
      Offset(9, 15),
      Offset(7.5, 15),
      Offset(7.5, 10),
      Offset(11.25, 10),
      Offset(11.25, 8),
      Offset(7.25, 8),
    ], true);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final disc = Rect.fromCircle(center: const Offset(12, 12), radius: 10);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(disc);
    // 空心圆：再挖掉里面一圈，字就变成实心的了
    if (!filled) path.addOval(disc.deflate(2));
    path.addPath(_glyph, Offset.zero);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CoinPainter old) => old.color != color || old.filled != filled;
}

/// 封面墙每列目标宽度约 240：窄窗口 2 列，宽屏自动加列。
SliverGridDelegate videoGridDelegate(BuildContext context, double width) {
  final columns = (width / 240).floor().clamp(2, 8);
  final cardWidth = (width - NekoSpace.lg * (columns - 1)) / columns;
  // 行高 = 封面 + 两行标题 + 一行副标题。按宽高比硬算的话窄卡片放不下文字，会被裁掉
  final textHeight = MediaQuery.textScalerOf(context).scale(56) + 16;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    mainAxisSpacing: NekoSpace.lg,
    crossAxisSpacing: NekoSpace.lg,
    mainAxisExtent: cardWidth * 9 / 16 + textHeight,
  );
}

/// 封面墙里的一张卡片：播放数、弹幕数、时长压在封面底部，下面是两行标题和 UP 主。
class VideoGridCard extends StatefulWidget {
  const VideoGridCard({
    super.key,
    required this.video,
    required this.onTap,
    this.hub,
    this.note,
    this.showUploader = true,
    this.progress,
  });

  /// 在 UP 主自己的主页里不用每张卡片都写一遍名字。
  final bool showUploader;

  /// 看到哪里了，画在封面底部；不给就不画。
  final double? progress;

  final BiliVideo video;

  /// 给了才有右键菜单，UP 主名字也才能点。
  final VideoHub? hub;

  /// 代替发布日期的说明，例如「看到 12:30」。
  final String? note;
  final VoidCallback onTap;

  @override
  State<VideoGridCard> createState() => _VideoGridCardState();
}

class _VideoGridCardState extends State<VideoGridCard> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final video = widget.video;
    const onCover = TextStyle(color: Colors.white, fontSize: 12, height: 1.3);
    final overlay = theme.textTheme.labelMedium?.merge(onCover) ?? onCover;
    final note = widget.note ?? (video.pubdate > 0 ? formatPubdate(video.pubdate, full: false) : '');
    final named = widget.showUploader && video.upName.isNotEmpty;
    final small = theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant);
    return Semantics(
      button: true,
      label: video.title,
      child: VideoMenuRegion(
        hub: widget.hub,
        video: video,
        child: InkWell(
          borderRadius: BorderRadius.circular(NekoRadius.card),
          onTap: widget.onTap,
          onHover: (value) => setState(() => hovered = value),
          onFocusChange: (value) => setState(() => hovered = value),
          hoverColor: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(NekoRadius.card),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: hovered ? 1.04 : 1,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        child: VideoCoverImage(url: video.cover, width: 480),
                      ),
                      AnimatedOpacity(
                        opacity: hovered ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        child: Container(
                          color: Colors.black.withValues(alpha: 0.28),
                          alignment: Alignment.center,
                          child: const Icon(Icons.play_circle_fill, color: Colors.white, size: 44),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 18, 10, 7),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xB3000000)],
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: VideoStatsRow(video: video, style: overlay),
                                ),
                              ),
                              if (video.durationSec > 0) ...[
                                const SizedBox(width: 6),
                                Text(formatDuration(video.durationSec), style: overlay),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if ((widget.progress ?? 0) > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: widget.progress,
                            minHeight: 3,
                            backgroundColor: const Color(0x66FFFFFF),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                video.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                  color: hovered ? colors.primary : colors.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (named)
                    Flexible(
                      child: UploaderName(video: video, hub: widget.hub, style: small),
                    ),
                  if (note.isNotEmpty)
                    Text(!named ? note : ' · $note', maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 封面 + 时长的角标。
class VideoCoverThumb extends StatelessWidget {
  const VideoCoverThumb({super.key, required this.video, this.width = 168, this.progress});

  final BiliVideo video;
  final double width;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(NekoRadius.cover),
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoCoverImage(url: video.cover, width: width),
              if (video.durationSec > 0)
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      formatDuration(video.durationSec),
                      style: const TextStyle(color: Colors.white, fontSize: 10.5, height: 1.2),
                    ),
                  ),
                ),
              if (progress != null && progress! > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: progress!.clamp(0.0, 1.0),
                    minHeight: 2.5,
                    backgroundColor: Colors.white.withValues(alpha: 0.28),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 列表行：左封面、右标题 + UP + 数据。
class VideoListRow extends StatelessWidget {
  const VideoListRow({
    super.key,
    required this.video,
    required this.onTap,
    this.progress,
    this.trailing,
    this.subtitle,
    this.hub,
  });

  final BiliVideo video;
  final VoidCallback onTap;
  final double? progress;
  final Widget? trailing;
  final String? subtitle;
  final VideoHub? hub;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return VideoMenuRegion(
      hub: hub,
      video: video,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: NekoSpace.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              VideoCoverThumb(video: video, width: 168, progress: progress),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500, height: 1.35),
                    ),
                    const SizedBox(height: 6),
                    UploaderName(
                      video: video,
                      hub: hub,
                      style: text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle ??
                          '${formatCount(video.views)} ${tr('播放')} · '
                              '${formatCount(video.danmakuCount)} ${tr('弹幕')}',
                      style: text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页横向滚动的卡片。
class VideoRailCard extends StatelessWidget {
  const VideoRailCard({super.key, required this.video, required this.onTap, this.progress, this.width = 236});

  final BiliVideo video;
  final VoidCallback onTap;
  final double? progress;
  final double width;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.card),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VideoCoverThumb(video: video, width: width, progress: progress),
            const SizedBox(height: 8),
            Text(
              video.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(height: 1.35),
            ),
            const SizedBox(height: 4),
            Text(
              video.upName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// 分组标题 + 右侧可选操作。
class VideoSectionHeader extends StatelessWidget {
  const VideoSectionHeader({super.key, required this.title, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        const Spacer(),
        if (action != null)
          TextButton(
            onPressed: onAction,
            child: Text(action!, style: TextStyle(color: colors.onSurfaceVariant)),
          ),
      ],
    );
  }
}
