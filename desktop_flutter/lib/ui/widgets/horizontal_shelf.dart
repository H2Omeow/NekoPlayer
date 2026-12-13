import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../neko_theme.dart';

/// 横向一排卡片（最近播放、继续观看）。
///
/// 桌面上普通鼠标滚轮只能竖着滚，横排后面的内容很难拉过来：鼠标移上去时
/// 两端浮出翻页箭头，每次翻大约一屏，滚到头的一侧不显示。触屏和触控板照常拖动。
class HorizontalShelf extends StatefulWidget {
  const HorizontalShelf({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.spacing = NekoSpace.lg,
    this.arrowCenter,
  });

  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double spacing;

  /// 箭头中心离顶部的距离，一般对准封面中间；默认取整排高度的一半。
  final double? arrowCenter;

  @override
  State<HorizontalShelf> createState() => _HorizontalShelfState();
}

class _HorizontalShelfState extends State<HorizontalShelf> {
  final controller = ScrollController();
  bool hovering = false;
  bool canBack = false;
  bool canForward = false;

  @override
  void initState() {
    super.initState();
    controller.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  void _update() {
    if (!mounted || !controller.hasClients) return;
    final position = controller.position;
    final back = position.pixels > position.minScrollExtent + 1;
    final forward = position.pixels < position.maxScrollExtent - 1;
    if (back != canBack || forward != canForward) {
      setState(() {
        canBack = back;
        canForward = forward;
      });
    }
  }

  void _page(int direction) {
    final position = controller.position;
    final target =
        (position.pixels + direction * position.viewportDimension * 0.8).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Widget _arrow({
    required bool visible,
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 150),
      child: IconButton.filledTonal(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final top = (widget.arrowCenter ?? widget.height / 2) - 20;
    return MouseRegion(
      onEnter: (_) => setState(() => hovering = true),
      onExit: (_) => setState(() => hovering = false),
      child: SizedBox(
        height: widget.height,
        // 条目增减或窗口变宽时，重新判断两侧还能不能翻
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _update();
            return false;
          },
          child: Stack(
            children: [
              ListView.separated(
                controller: controller,
                scrollDirection: Axis.horizontal,
                itemCount: widget.itemCount,
                separatorBuilder: (_, _) => SizedBox(width: widget.spacing),
                itemBuilder: widget.itemBuilder,
              ),
              Positioned(
                left: NekoSpace.xs,
                top: top,
                child: _arrow(
                  visible: hovering && canBack,
                  icon: Icons.chevron_left_rounded,
                  tooltip: tr('向左滚动'),
                  onPressed: () => _page(-1),
                ),
              ),
              Positioned(
                right: NekoSpace.xs,
                top: top,
                child: _arrow(
                  visible: hovering && canForward,
                  icon: Icons.chevron_right_rounded,
                  tooltip: tr('向右滚动'),
                  onPressed: () => _page(1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
