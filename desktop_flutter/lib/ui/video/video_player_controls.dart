import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_player_api.dart';
import '../widgets/paced.dart';
import 'video_session.dart';

/// 播放器进度条：一条细线加一个小圆点，已缓冲的部分颜色浅一些。
///
/// 鼠标移上去显示所指的时间；按下或拖动时只移动圆点和时间，松手才调用 [onSeek]，
/// 不会在拖动过程中连着跳转几十次。
/// 播放进度每帧都在变，这里只重画自己，不重建组件。
class VideoProgressBar extends StatefulWidget {
  const VideoProgressBar({
    super.key,
    required this.position,
    required this.buffered,
    required this.duration,
    required this.preview,
    required this.onSeek,
    this.onDragging,
    this.chapters = const [],
  });

  final ValueListenable<Duration> position;
  final ValueListenable<Duration> buffered;
  final Duration duration;

  /// 拖动中的位置（0–1），没有拖动时为 null。时间文字也看它。
  final ValueNotifier<double?> preview;
  final ValueChanged<Duration> onSeek;

  /// 开始拖动时为 true，结束或取消时为 false。
  final ValueChanged<bool>? onDragging;

  /// 分了段的视频在段与段之间留一道缝。
  final List<BiliChapter> chapters;

  @override
  State<VideoProgressBar> createState() => _VideoProgressBarState();
}

class _VideoProgressBarState extends State<VideoProgressBar> {
  final hover = ValueNotifier<double?>(null);
  late PacedBuffer buffered = PacedBuffer(widget.buffered, widget.duration);

  @override
  void didUpdateWidget(VideoProgressBar old) {
    super.didUpdateWidget(old);
    if (old.buffered == widget.buffered && old.duration == widget.duration) return;
    buffered.dispose();
    buffered = PacedBuffer(widget.buffered, widget.duration);
  }

  @override
  void dispose() {
    hover.dispose();
    buffered.dispose();
    super.dispose();
  }

  bool get _enabled => widget.duration > Duration.zero;

  Duration _at(double fraction) => Duration(milliseconds: (widget.duration.inMilliseconds * fraction).round());

  void _preview(double dx, double width) {
    if (!_enabled || width <= 0) return;
    final starting = widget.preview.value == null;
    widget.preview.value = (dx / width).clamp(0.0, 1.0);
    if (starting) widget.onDragging?.call(true);
  }

  void _finish({required bool seek}) {
    final target = widget.preview.value;
    if (target == null) return;
    widget.preview.value = null;
    if (seek) widget.onSeek(_at(target));
    widget.onDragging?.call(false);
  }

  void _step(int seconds) {
    if (!_enabled) return;
    final next = widget.position.value + Duration(seconds: seconds);
    widget.onSeek(next < Duration.zero ? Duration.zero : (next > widget.duration ? widget.duration : next));
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Semantics(
      slider: true,
      label: tr('播放进度'),
      onIncrease: _enabled ? () => _step(5) : null,
      onDecrease: _enabled ? () => _step(-5) : null,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return MouseRegion(
            cursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
            onHover: (event) => hover.value = width <= 0 ? null : (event.localPosition.dx / width).clamp(0.0, 1.0),
            onExit: (_) => hover.value = null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) => _preview(details.localPosition.dx, width),
              // 松手时拖动识别先取消、会把预览清掉，所以这里按抬起的位置重新算
              onTapUp: (details) {
                _preview(details.localPosition.dx, width);
                _finish(seek: true);
              },
              onHorizontalDragStart: (details) => _preview(details.localPosition.dx, width),
              onHorizontalDragUpdate: (details) => _preview(details.localPosition.dx, width),
              onHorizontalDragEnd: (_) => _finish(seek: true),
              onHorizontalDragCancel: () => _finish(seek: false),
              // 拖动被系统打断（切窗口、触摸取消）时，拖动识别会按正常松手处理；
              // 这里先一步清掉预览，后面就不会跳转
              child: Listener(
                onPointerCancel: (_) => _finish(seek: false),
                child: SizedBox(
                  height: 18,
                  width: double.infinity,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _ProgressPainter(
                              position: widget.position,
                              buffered: buffered,
                              preview: widget.preview,
                              hover: hover,
                              duration: widget.duration,
                              accent: accent,
                              chapters: widget.chapters,
                            ),
                          ),
                        ),
                      ),
                      ListenableBuilder(
                        listenable: Listenable.merge([hover, widget.preview]),
                        builder: (context, _) {
                          final at = widget.preview.value ?? hover.value;
                          if (at == null || !_enabled) return const SizedBox.shrink();
                          final title = widget.chapters.where((chapter) => chapter.start <= _at(at)).lastOrNull?.title;
                          final bubble = title == null ? 64.0 : 220.0;
                          final left = (at * width - bubble / 2).clamp(0.0, width > bubble ? width - bubble : 0.0);
                          return Positioned(
                            left: left,
                            bottom: 22,
                            width: bubble,
                            child: IgnorePointer(
                              child: Center(
                                child: Container(
                                  key: const ValueKey('video-seek-bubble'),
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xD9000000),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    [?title, formatDuration(_at(at).inSeconds)].join('\n'),
                                    maxLines: title == null ? 1 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      height: 1.2,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter({
    required this.position,
    required this.buffered,
    required this.preview,
    required this.hover,
    required this.duration,
    required this.accent,
    required this.chapters,
  }) : super(repaint: Listenable.merge([position, buffered, preview, hover]));

  final ValueListenable<Duration> position;
  final ValueListenable<Duration> buffered;
  final ValueListenable<double?> preview;
  final ValueListenable<double?> hover;
  final Duration duration;
  final Color accent;
  final List<BiliChapter> chapters;

  double _fraction(Duration value) =>
      duration <= Duration.zero ? 0 : (value.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final active = hover.value != null || preview.value != null;
    final thickness = active ? 5.0 : 3.0;
    final y = size.height / 2;
    void line(double from, double to, Color color) {
      if (to <= from) return;
      canvas.drawRRect(
        RRect.fromLTRBR(from, y - thickness / 2, to, y + thickness / 2, Radius.circular(thickness / 2)),
        Paint()..color = color,
      );
    }

    final played = (preview.value ?? _fraction(position.value)) * size.width;
    line(0, size.width, const Color(0x40FFFFFF));
    line(0, _fraction(buffered.value) * size.width, const Color(0x59FFFFFF));
    line(0, played, accent);
    for (final chapter in chapters.skip(1)) {
      canvas.drawRect(
        Rect.fromCenter(center: Offset(_fraction(chapter.start) * size.width, y), width: 3, height: thickness),
        Paint()..color = const Color(0xE6000000),
      );
    }
    if (duration > Duration.zero) {
      canvas.drawCircle(Offset(played, y), active ? 7 : 5, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      old.position != position ||
      old.buffered != buffered ||
      old.preview != preview ||
      old.hover != hover ||
      old.duration != duration ||
      old.chapters != chapters ||
      old.accent != accent;
}

/// 控制条上的按钮，鼠标移上去（或点一下）在上方弹出一小块面板：清晰度、倍速、音量都用它。
class PlayerPopup extends StatefulWidget {
  const PlayerPopup({
    super.key,
    required this.button,
    required this.popup,
    required this.onOpenChanged,
    this.onPressed,
    this.tooltip,
  });

  final Widget button;

  /// [close] 用来在选中一项之后收起面板。
  final Widget Function(BuildContext context, VoidCallback close) popup;

  /// 面板开着的时候控制条不能自动隐藏。
  final ValueChanged<bool> onOpenChanged;

  /// 按钮自己的动作（例如静音）；不给的话点按钮就是打开面板。
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  State<PlayerPopup> createState() => _PlayerPopupState();
}

class _PlayerPopupState extends State<PlayerPopup> {
  final overlay = OverlayPortalController();
  final link = LayerLink();
  Timer? closing;

  @override
  void dispose() {
    closing?.cancel();
    super.dispose();
  }

  void _open() {
    closing?.cancel();
    if (overlay.isShowing) return;
    overlay.show();
    widget.onOpenChanged(true);
  }

  void _close() {
    closing?.cancel();
    if (!mounted || !overlay.isShowing) return;
    overlay.hide();
    widget.onOpenChanged(false);
  }

  /// 留一点时间让鼠标从按钮移到面板上。
  void _closeSoon() {
    closing?.cancel();
    closing = Timer(const Duration(milliseconds: 180), _close);
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: this,
    child: CompositedTransformTarget(
      link: link,
      child: OverlayPortal(
        controller: overlay,
        overlayChildBuilder: (context) => Align(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: link,
            targetAnchor: Alignment.topCenter,
            followerAnchor: Alignment.bottomCenter,
            child: TapRegion(
              groupId: this,
              onTapOutside: (_) => _close(),
              child: MouseRegion(
                onEnter: (_) => closing?.cancel(),
                onExit: (_) => _closeSoon(),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: const Color(0xF01A191B),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: widget.popup(context, _close),
                  ),
                ),
              ),
            ),
          ),
        ),
        child: MouseRegion(
          onEnter: (_) => _open(),
          onExit: (_) => _closeSoon(),
          child: Semantics(
            button: true,
            label: widget.tooltip,
            child: InkResponse(
              radius: 22,
              onTap: widget.onPressed ?? _open,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                child: Center(widthFactor: 1, heightFactor: 1, child: widget.button),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 弹出面板里的单选列表。
class PlayerMenuList extends StatelessWidget {
  const PlayerMenuList({super.key, required this.items, this.footer, this.width = 120});

  final List<PlayerMenuItem> items;
  final Widget? footer;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      // 播放器很矮时列表自己滚动，不会伸出画面太多
      constraints: BoxConstraints(minWidth: width, maxWidth: width, maxHeight: 280),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in items)
              InkWell(
                onTap: item.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: DefaultTextStyle.merge(
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      height: 1.3,
                      fontWeight: item.selected ? FontWeight.w600 : FontWeight.w400,
                      color: item.selected ? theme.colorScheme.primary : Colors.white,
                    ),
                    child: item.time == null
                        ? Text(item.label, textAlign: TextAlign.center)
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: Text(item.label)),
                              const SizedBox(width: 12),
                              Opacity(opacity: .7, child: Text(item.time!)),
                            ],
                          ),
                  ),
                ),
              ),
            ?footer,
          ],
        ),
      ),
    );
  }
}

class PlayerMenuItem {
  const PlayerMenuItem({required this.label, required this.selected, required this.onTap, this.time});

  final String label;

  /// 靠右的时间，分段列表用；有时间的靠左排。
  final String? time;
  final bool selected;
  final VoidCallback onTap;
}

/// 竖着的音量条，上面是当前数值。
class PlayerVolumePanel extends StatelessWidget {
  const PlayerVolumePanel({super.key, required this.session});

  final VideoSession session;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 150,
    child: Column(
      children: [
        const SizedBox(height: 10),
        Text(
          '${session.volume.round()}',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Colors.white),
        ),
        Expanded(
          child: RotatedBox(
            quarterTurns: 3,
            // 不让音量条抢走键盘焦点，否则方向键就不再控制播放器
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: Theme.of(context).colorScheme.primary,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  value: session.volume.clamp(0, 100).toDouble(),
                  max: 100,
                  semanticFormatterCallback: (value) => tr('音量 {percent}%', {'percent': value.round()}),
                  onChangeStart: (_) => session.holdVolume(),
                  onChanged: session.setVolume,
                  onChangeEnd: (_) => session.releaseVolume(),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
      ],
    ),
  );
}

/// 控制条上的纯图标按钮。
class PlayerIconButton extends StatelessWidget {
  const PlayerIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 22,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    icon: Icon(icon, color: Colors.white),
    iconSize: size,
    tooltip: tooltip,
    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
  );
}
