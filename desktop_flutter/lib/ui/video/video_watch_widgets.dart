import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../neko_theme.dart';
import 'video_hub.dart';
import 'video_watch_layout.dart';
import 'video_widgets.dart';

/// 标题区：最多两行标题，下面一行小字是播放、弹幕、发布时间和转载声明。
class VideoWatchHeader extends StatelessWidget {
  const VideoWatchHeader({
    super.key,
    required this.title,
    required this.views,
    required this.danmakuCount,
    required this.pubdate,
    required this.onBack,
    this.reprint = false,
    this.noReprint = false,
  });

  final String title;
  final int views;
  final int danmakuCount;
  final int pubdate;
  final VoidCallback onBack;
  final bool reprint;
  final bool noReprint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w400);
    Widget stat(IconData icon, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: colors.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back, size: 20),
            tooltip: tr('返回'),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: NekoSpace.sm),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w500, height: 1.4),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: NekoSpace.md,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Tooltip(message: tr('播放'), child: stat(Icons.smart_display_outlined, formatCount(views))),
                      Tooltip(message: tr('弹幕'), child: stat(Icons.subtitles_outlined, formatCount(danmakuCount))),
                      if (pubdate > 0) Text(formatPubdate(pubdate), style: style),
                      if (reprint)
                        stat(Icons.repeat, tr('转载'))
                      else if (noReprint)
                        stat(Icons.block, tr('未经作者授权，禁止转载')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 弹幕输入框。播放器下面的弹幕栏和全屏控制条用的是同一个。
class DanmakuInput extends StatelessWidget {
  const DanmakuInput({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onSend,
    required this.onLeave,
    this.onVideo = false,
    this.leading,
  });

  /// 输入框左边的「样式」按钮。
  final Widget? leading;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final VoidCallback onSend;

  /// 输完或点到别处：把键盘焦点还给播放器，空格和方向键才继续管用。
  final VoidCallback onLeave;

  /// 叠在画面上（全屏）时用半透明底色。
  final bool onVideo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = onVideo ? Colors.white : colors.onSurface;
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: onVideo ? Colors.white.withValues(alpha: 0.14) : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?leading,
          Expanded(
            child: Center(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) {
                  onSend();
                  onLeave();
                },
                onTapOutside: (_) {
                  if (focusNode.hasFocus) onLeave();
                },
                style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13, height: 1.2, color: foreground),
                cursorColor: foreground,
                decoration: InputDecoration(
                  hintText: tr('发个友善的弹幕…'),
                  hintStyle: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    height: 1.2,
                    color: onVideo ? Colors.white60 : colors.onSurfaceVariant,
                  ),
                  isCollapsed: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.only(left: leading == null ? NekoSpace.md : 2, right: NekoSpace.md),
                ),
              ),
            ),
          ),
          Material(
            color: sending ? colors.primary.withValues(alpha: 0.5) : colors.primary,
            child: InkWell(
              onTap: sending ? null : onSend,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    tr('发送'),
                    style: theme.textTheme.labelLarge?.copyWith(fontSize: 13, color: colors.onPrimary),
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

/// 紧贴播放器下沿的弹幕栏：已装填数量、开关、设置、输入框。
class DanmakuBar extends StatelessWidget {
  const DanmakuBar({
    super.key,
    required this.count,
    required this.enabled,
    required this.onToggle,
    required this.onSettings,
    required this.input,
  });

  final int count;
  final bool enabled;
  final VoidCallback onToggle;
  final VoidCallback onSettings;
  final Widget input;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      height: VideoWatchMetrics.danmakuBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(NekoRadius.control)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            // 太窄时先让出文字，输入框始终够用
            if (box.maxWidth >= 520) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  tr('已装填 {count} 条弹幕', {'count': count}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              const SizedBox(width: NekoSpace.lg),
            ],
            IconButton(
              onPressed: onToggle,
              isSelected: enabled,
              color: enabled ? colors.primary : colors.onSurfaceVariant,
              iconSize: 20,
              visualDensity: VisualDensity.compact,
              icon: Icon(enabled ? Icons.subtitles : Icons.subtitles_off_outlined),
              tooltip: enabled ? tr('弹幕开') : tr('弹幕关'),
            ),
            IconButton(
              onPressed: onSettings,
              color: colors.onSurfaceVariant,
              iconSize: 20,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.tune),
              tooltip: tr('弹幕设置'),
            ),
            const SizedBox(width: NekoSpace.sm),
            Expanded(child: input),
          ],
        ),
      ),
    );
  }
}

/// 操作栏：点赞、投币、收藏、分享，下面一条分隔线。
class VideoActionBar extends StatefulWidget {
  const VideoActionBar({
    super.key,
    required this.likes,
    required this.coins,
    required this.favorites,
    required this.shares,
    required this.liked,
    required this.coined,
    required this.favorited,
    required this.onLike,
    required this.onTriple,
    required this.onCoin,
    required this.onFavorite,
    required this.onShare,
    this.onDownload,
    this.onListen,
    this.menuBuilder,
  });

  final int likes;
  final int coins;
  final int favorites;
  final int shares;
  final bool liked;
  final bool coined;
  final bool favorited;
  final VoidCallback onLike;

  /// 按住点赞，圈转满后一键三连。
  final VoidCallback onTriple;
  final VoidCallback onCoin;
  final VoidCallback onFavorite;
  final VoidCallback onShare;

  /// 视频信息还没取到时不显示。
  final VoidCallback? onDownload;

  /// 「听视频」：转成音乐接着放。没有音乐播放器时不显示。
  final VoidCallback? onListen;

  /// 「更多」里的菜单；不给就没有这个按钮。
  final PopupMenuItemBuilder<VoidCallback>? menuBuilder;

  @override
  State<VideoActionBar> createState() => _VideoActionBarState();
}

class _VideoActionBarState extends State<VideoActionBar> with SingleTickerProviderStateMixin {
  /// 按住点赞时三个图标外面的圈一起转满，转满才算数，中途松手就取消。
  late final AnimationController charge = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    reverseDuration: const Duration(milliseconds: 200),
  )..addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      charge.value = 0;
      widget.onTriple();
    });

  @override
  void dispose() {
    charge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String label(int count, String name) => count > 0 ? formatCount(count) : name;
    return Container(
      padding: const EdgeInsets.only(top: NekoSpace.sm, bottom: NekoSpace.sm),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
      ),
      child: Wrap(
        spacing: NekoSpace.md,
        children: [
          _Action(
            icon: _Action.glyph(widget.liked ? Icons.thumb_up : Icons.thumb_up_outlined),
            label: label(widget.likes, tr('点赞')),
            tooltip: tr('点赞，长按一键三连'),
            charge: charge,
            onHold: (down) => down ? charge.forward() : charge.reverse(),
            active: widget.liked,
            onTap: widget.onLike,
          ),
          _Action(
            icon: (color) => CoinIcon(size: 24, color: color, filled: widget.coined),
            label: label(widget.coins, tr('投币')),
            tooltip: tr('投币'),
            charge: charge,
            active: widget.coined,
            onTap: widget.onCoin,
          ),
          _Action(
            icon: _Action.glyph(widget.favorited ? Icons.star : Icons.star_border),
            label: label(widget.favorites, tr('收藏')),
            tooltip: tr('收藏'),
            charge: charge,
            active: widget.favorited,
            onTap: widget.onFavorite,
          ),
          _Action(
            icon: _Action.glyph(Icons.share_outlined),
            label: label(widget.shares, tr('分享')),
            tooltip: tr('分享'),
            onTap: widget.onShare,
          ),
          if (widget.onDownload != null)
            _Action(
              icon: _Action.glyph(Icons.download_outlined),
              label: tr('下载'),
              tooltip: tr('下载视频、音频或弹幕'),
              onTap: widget.onDownload!,
            ),
          if (widget.onListen != null)
            _Action(
              icon: _Action.glyph(Icons.headphones_outlined),
              label: tr('听视频'),
              tooltip: tr('转成音乐接着放，视频停掉'),
              onTap: widget.onListen!,
            ),
          if (widget.menuBuilder != null)
            SizedBox(
              height: 42,
              child: PopupMenuButton<VoidCallback>(
                tooltip: tr('更多'),
                icon: Icon(Icons.more_horiz, color: Theme.of(context).colorScheme.onSurfaceVariant),
                constraints: const BoxConstraints(minWidth: 220, maxWidth: 360),
                onSelected: (run) => run(),
                itemBuilder: widget.menuBuilder!,
              ),
            ),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.charge,
    this.onHold,
  });

  static Widget Function(Color) glyph(IconData icon) =>
      (color) => Icon(icon, size: 24, color: color);

  final Widget Function(Color color) icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  /// 图标外面那一圈画到多少。
  final Animation<double>? charge;

  /// 长按开始是 true，松手是 false。
  final ValueChanged<bool>? onHold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = active ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onLongPressStart: onHold == null ? null : (_) => onHold!(true),
        onLongPressEnd: onHold == null ? null : (_) => onHold!(false),
        onLongPressCancel: onHold == null ? null : () => onHold!(false),
        child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (charge == null)
                icon(color)
              else
                AnimatedBuilder(
                  animation: charge!,
                  builder: (context, child) => Stack(
                    clipBehavior: Clip.none,
                    children: [
                      child!,
                      if (charge!.value > 0)
                        Positioned(
                          left: -5,
                          top: -5,
                          right: -5,
                          bottom: -5,
                          child: CircularProgressIndicator(
                            value: charge!.value,
                            strokeWidth: 2,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                  child: icon(color),
                ),
              const SizedBox(width: NekoSpace.sm),
              // 数字变长变短时旁边的按钮不要跟着挪
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44),
                child: Text(
                  label,
                  maxLines: 1,
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13, height: 1.3, color: color),
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

/// 简介：默认收起，放得下就不显示「展开」。后面跟分区。
class VideoDescription extends StatefulWidget {
  const VideoDescription({super.key, required this.text, required this.category});

  final String text;
  final String category;

  @override
  State<VideoDescription> createState() => _VideoDescriptionState();
}

class _VideoDescriptionState extends State<VideoDescription> {
  static const _collapsedLines = 4;
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = widget.text.trim();
    // 没写简介的视频，接口给的是一个「-」
    final hasText = text.isNotEmpty && text != '-';
    if (!hasText && widget.category.isEmpty) return const SizedBox(height: NekoSpace.lg);
    final style = theme.textTheme.bodyMedium?.copyWith(height: 1.65);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasText)
            LayoutBuilder(
              builder: (context, box) {
                final measure = TextPainter(
                  text: TextSpan(text: text, style: style),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: _collapsedLines,
                )..layout(maxWidth: box.maxWidth);
                final long = measure.didExceedMaxLines;
                measure.dispose();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      text,
                      maxLines: expanded ? null : _collapsedLines,
                      overflow: expanded ? null : TextOverflow.fade,
                      style: style,
                    ),
                    if (long)
                      Padding(
                        padding: const EdgeInsets.only(top: NekoSpace.xs),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: () => setState(() => expanded = !expanded),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              expanded ? tr('收起') : tr('展开'),
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontSize: 13,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          if (widget.category.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: hasText ? NekoSpace.md : 0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 5),
                decoration: BoxDecoration(color: colors.surfaceContainer, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  tr('分区：{name}', {'name': widget.category}),
                  style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// UP 主卡片。[card] 取不到时只是少一行数字。
class UploaderCard extends StatelessWidget {
  const UploaderCard({
    super.key,
    required this.name,
    required this.face,
    required this.card,
    required this.following,
    required this.onFollow,
    this.onOpen,
  });

  /// 点头像和名字进 UP 主主页。
  final VoidCallback? onOpen;
  final String name;
  final String face;
  final BiliUpCard? card;
  final bool following;
  final VoidCallback? onFollow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = card;
    final child = following ? Text(tr('已关注')) : Text('+ ${tr('关注')}');
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: NekoSpace.lg)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(NekoRadius.control))),
    );
    return Row(
      children: [
        InkWell(
          onTap: onOpen,
          customBorder: const CircleBorder(),
          child: VideoAvatar(url: face, radius: 24),
        ),
        const SizedBox(width: NekoSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: onOpen,
                borderRadius: BorderRadius.circular(4),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
              ),
              if (info != null) ...[
                const SizedBox(height: 2),
                Text(
                  [
                    tr('{count} 粉丝', {'count': formatCount(info.follower)}),
                    tr('{count} 个视频', {'count': formatCount(info.archiveCount)}),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: NekoSpace.md),
        following
            ? FilledButton.tonal(style: buttonStyle, onPressed: onFollow, child: child)
            : FilledButton(style: buttonStyle, onPressed: onFollow, child: child),
      ],
    );
  }
}

/// 推荐视频：左边小封面，右边两行标题、UP 主、播放和弹幕数。
class RelatedVideoTile extends StatelessWidget {
  const RelatedVideoTile({super.key, required this.video, required this.onTap, this.hub});

  final BiliVideo video;
  final VideoHub? hub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w400);
    return VideoMenuRegion(
      hub: hub,
      video: video,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              VideoCoverThumb(video: video, width: 142),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.35, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 4),
                    UploaderName(video: video, hub: hub, style: small),
                    const SizedBox(height: 2),
                    VideoStatsRow(video: video, style: small),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
