import 'package:flutter/material.dart';

import '../neko_theme.dart';

/// 内容还没到时占住同样大小的地方：页面先画出来，内容到了版面不跳。

class _Bar extends StatelessWidget {
  const _Bar(this.widthFactor, {this.height = 12});

  final double widthFactor;
  final double height;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    alignment: Alignment.centerLeft,
    widthFactor: widthFactor,
    child: Container(
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(4),
      ),
    ),
  );
}

class _Cover extends StatelessWidget {
  const _Cover(this.radius);

  final double radius;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 16 / 9,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(radius),
      ),
    ),
  );
}

/// 封面墙上的卡片，尺寸与 VideoGridCard 一致。
class VideoCardSkeleton extends StatelessWidget {
  const VideoCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [_Cover(NekoRadius.card), SizedBox(height: 10), _Bar(0.92), SizedBox(height: 8), _Bar(0.55)],
    ),
  );
}

/// 播放页右边的一条推荐，尺寸与 RelatedVideoTile 一致。
class RelatedVideoSkeleton extends StatelessWidget {
  const RelatedVideoSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(width: 142, child: _Cover(NekoRadius.cover)),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [_Bar(1), SizedBox(height: 7), _Bar(0.7), SizedBox(height: 12), _Bar(0.4, height: 10)],
            ),
          ),
        ],
      ),
    ),
  );
}

/// 评论区里的几条评论。
class CommentsSkeleton extends StatelessWidget {
  const CommentsSkeleton({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Column(
      children: [
        for (final width in const [0.8, 0.55, 0.95, 0.65])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(radius: 20, backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh),
                const SizedBox(width: NekoSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      const _Bar(0.16),
                      const SizedBox(height: 10),
                      _Bar(width, height: 14),
                      const SizedBox(height: 10),
                      const _Bar(0.22, height: 10),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
