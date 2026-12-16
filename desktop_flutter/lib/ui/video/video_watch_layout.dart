import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../neko_theme.dart';

/// 播放页各块的尺寸，只由可用空间和文字缩放决定。
///
/// 宽窗口两栏：左栏跟播放器同宽，右栏固定宽度；窄窗口一栏。播放器按 16:9 铺满所在的栏，
/// 但高度封顶，让标题、播放器、弹幕栏和操作栏能同时出现在第一屏里。
@immutable
class VideoWatchMetrics {
  const VideoWatchMetrics({
    required this.twoColumns,
    required this.gutter,
    required this.mainWidth,
    required this.sideWidth,
    required this.playerHeight,
  });

  final bool twoColumns;
  final double gutter;
  final double mainWidth;

  /// 右栏宽度；一栏时等于 [mainWidth]。
  final double sideWidth;
  final double playerHeight;

  static const columnGap = 30.0;
  static const danmakuBarHeight = 48.0;

  /// 左栏再宽的话，简介和评论一行太长，不好读。
  static const _maxMain = 1600.0;

  /// 窗口很矮时左栏不再跟着播放器缩窄，播放器两侧留黑边。
  static const _minMain = 560.0;

  static VideoWatchMetrics resolve(Size box, TextScaler scaler) {
    final gutter = box.width < 720 ? NekoSpace.lg : NekoSpace.xl;
    final inner = math.max(0.0, box.width - gutter * 2);
    // 播放器以外还要露出来的部分：标题区（最多两行标题 + 一行数据）、弹幕栏、操作栏
    final around = scaler.scale(82) + 34 + danmakuBarHeight + 60;
    final tallest = math.max(math.min(200.0, box.height), box.height - around);
    final byHeight = math.max(_minMain, tallest * 16 / 9);

    for (final side in const [350.0, 320.0]) {
      final available = inner - columnGap - side;
      // 先按 350 排；左栏会太窄时右栏让出一点，再不够就变成一栏
      if (available < (side == 350 ? 640 : _minMain)) continue;
      final main = [available, byHeight, _maxMain].reduce(math.min);
      return VideoWatchMetrics(
        twoColumns: true,
        gutter: gutter,
        mainWidth: main,
        sideWidth: side,
        playerHeight: math.min(main * 9 / 16, tallest),
      );
    }
    final main = math.min(inner, math.max(byHeight, 720.0));
    return VideoWatchMetrics(
      twoColumns: false,
      gutter: gutter,
      mainWidth: main,
      sideWidth: main,
      playerHeight: math.min(main * 9 / 16, tallest),
    );
  }
}

/// 播放页的版式，和 B 站网页版同一种排法。
///
/// 左栏：标题 → 播放器 → 弹幕栏 → 操作栏 → 简介 → 评论；右栏：UP 主 → 选集 → 推荐。
/// 窄窗口只有一栏，右栏的内容接到下面。整页一起滚动。
class VideoWatchLayout extends StatelessWidget {
  const VideoWatchLayout({
    super.key,
    required this.metrics,
    required this.controller,
    required this.header,
    required this.player,
    required this.danmakuBar,
    required this.actions,
    required this.description,
    required this.comments,
    required this.uploader,
    required this.related,
    this.episodes,
  });

  final VideoWatchMetrics metrics;
  final ScrollController controller;
  final Widget header;
  final Widget player;
  final Widget danmakuBar;
  final Widget actions;
  final Widget description;
  final Widget comments;
  final Widget uploader;
  final Widget related;

  /// 「视频选集 / 合集」的位置：在 UP 主和推荐之间。还没有内容时不占地方。
  final Widget? episodes;

  @override
  Widget build(BuildContext context) {
    final m = metrics;
    final main = [header, SizedBox(height: m.playerHeight, child: player), danmakuBar, actions, description];
    // 各块单独成层：滚动时只移动图层，不用把整页文字和封面重画一遍
    final commentBlock = RepaintBoundary(child: comments);
    final episodeBlock = [
      if (episodes != null) ...[episodes!, const SizedBox(height: NekoSpace.xl)],
    ];
    final content = m.twoColumns
        ? Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: m.mainWidth,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...main, commentBlock]),
              ),
              const SizedBox(width: VideoWatchMetrics.columnGap),
              SizedBox(
                width: m.sideWidth,
                child: RepaintBoundary(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      uploader,
                      const SizedBox(height: NekoSpace.xl),
                      ...episodeBlock,
                      related,
                    ],
                  ),
                ),
              ),
            ],
          )
        : SizedBox(
            width: m.mainWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...main,
                // 关注按钮和选集跟着简介走；评论可以一直往下加载，放在它后面就找不到了
                uploader,
                const SizedBox(height: NekoSpace.xl),
                ...episodeBlock,
                commentBlock,
                const SizedBox(height: NekoSpace.xl),
                RepaintBoundary(child: related),
              ],
            ),
          );
    return SingleChildScrollView(
      controller: controller,
      padding: EdgeInsets.fromLTRB(m.gutter, NekoSpace.lg, m.gutter, NekoSpace.xxl),
      child: Center(child: content),
    );
  }
}
