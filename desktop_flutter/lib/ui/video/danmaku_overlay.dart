import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../video/bili_client.dart';
import '../../video/video_settings.dart';
import 'advanced_danmaku_layer.dart';

/// 弹幕渲染层。
///
/// 位置由外部传进来的播放进度驱动（不自己计时），所以暂停/拖动进度条时
/// 弹幕会立刻跟着停在正确的位置。轨道在数据到达时一次性分配好，
/// 每帧只做一次二分查找 + 绘制，几千条弹幕也不会掉帧。
///
/// 每条弹幕第一次出现时栅格化成一张小图（描边、阴影都在这一步完成），之后每帧
/// 只是贴图。以前每帧都要重新排版文字、对每条弹幕单独 saveLayer 做透明度、再画
/// 一遍高斯模糊阴影，弹幕一多 GPU 占用就会顶满，视频跟着卡。
class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.items,
    required this.settings,
    required this.position,
    required this.duration,
    this.width,
    this.height,
  });

  final List<BiliDanmaku> items;
  final DanmakuSettings settings;
  final Duration position;
  final Duration duration;
  final double? width;
  final double? height;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay> {
  _DanmakuLayout? _layout;
  List<BiliDanmaku>? _layoutSource;
  DanmakuSettings? _layoutSettings;
  TextStyle? _layoutStyle;

  @override
  void dispose() {
    _layout?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    // 字体跟界面走。不指定的话引擎会用系统默认字体，缺中文字形的系统上弹幕会变成一排空心方框
    final theme = Theme.of(context).textTheme.bodyMedium;
    final style = TextStyle(
      fontFamily: theme?.fontFamily,
      fontFamilyFallback: theme?.fontFamilyFallback,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = widget.width ?? constraints.maxWidth;
        final height = widget.height ?? constraints.maxHeight;
        if (_layoutSource != widget.items ||
            _layoutSettings != widget.settings ||
            _layout?.width != width ||
            _layout?.height != height ||
            _layout?.pixelRatio != pixelRatio ||
            _layoutStyle != style) {
          _layoutSource = widget.items;
          _layoutSettings = widget.settings;
          _layoutStyle = style;
          _layout?.dispose();
          _layout = _buildLayout(widget.items, widget.settings, width, height, pixelRatio, style);
        }
        return IgnorePointer(
          child: ClipRect(
            child: CustomPaint(
              painter: _DanmakuPainter(
                layout: _layout!,
                positionMs: widget.position.inMilliseconds,
                settings: widget.settings,
              ),
              size: Size(width, height),
            ),
          ),
        );
      },
    );
  }
}

/// 一条弹幕栅格化后的图像。[inset] 是为描边和阴影留出的边距。
class DanmakuSprite {
  DanmakuSprite(this.image, this.width, this.height, this.inset);

  final ui.Image image;
  final double width;
  final double height;
  final double inset;
}

/// 文字、描边、阴影一次画进一张图，之后每帧直接贴图。透明度在贴图时统一应用，
/// 不再需要逐条 saveLayer。
DanmakuSprite rasterizeDanmaku(BiliDanmaku item, DanmakuSettings settings, TextStyle font, double ratio) {
  final text = item.content;
  final fontSize =
      15.0 * settings.fontScale * (item.fontSize / 25).clamp(0.7, 1.8).toDouble();
  final gradient = settings.keepColor && item.gradient;
  final weight = settings.bold ? FontWeight.w600 : FontWeight.w400;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: font.copyWith(
        fontSize: fontSize,
        fontWeight: weight,
        color: gradient ? null : (settings.keepColor ? Color(0xFF000000 | item.color) : Colors.white),
        foreground: gradient
            ? (Paint()
                ..shader = ui.Gradient.linear(Offset.zero, Offset(fontSize * text.length, 0), vipGradient, const [0, .5, 1]))
            : null,
        shadows: settings.shadow
            ? const [Shadow(color: Color(0x99000000), blurRadius: 3, offset: Offset(0, 1))]
            : null,
      ),
    ),
    textDirection: ui.TextDirection.ltr,
    maxLines: 1,
  )..layout();
  TextPainter? stroke;
  if (settings.strokeWidth > 0) {
    stroke = TextPainter(
      text: TextSpan(
        text: text,
        style: font.copyWith(
          fontSize: fontSize,
          fontWeight: weight,
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = settings.strokeWidth * 1.6
            ..color = const Color(0xCC000000),
        ),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
    )..layout();
  }
  final inset = (settings.strokeWidth * 1.6 + (settings.shadow ? 4 : 1)).ceilToDouble();
  final width = painter.width + inset * 2;
  final height = painter.height + inset * 2;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(ratio);
  stroke?.paint(canvas, Offset(inset, inset));
  painter.paint(canvas, Offset(inset, inset));
  final picture = recorder.endRecording();
  final image = picture.toImageSync(
    math.max(1, (width * ratio).ceil()),
    math.max(1, (height * ratio).ceil()),
  );
  picture.dispose();
  painter.dispose();
  stroke?.dispose();
  return DanmakuSprite(image, width, height, inset);
}

class _PlacedDanmaku {
  const _PlacedDanmaku({
    required this.item,
    required this.lane,
    required this.startMs,
    required this.endMs,
    required this.kind,
  });

  final BiliDanmaku item;
  final int lane;
  final int startMs;
  final int endMs;
  final _DanmakuKind kind;
}

enum _DanmakuKind { scroll, top, bottom }

class _DanmakuLayout {
  _DanmakuLayout({
    required this.width,
    required this.height,
    required this.pixelRatio,
    required this.style,
    required this.laneHeight,
    required this.lanes,
    required this.entries,
    required this.byStart,
    required this.advanced,
  });

  final double width;
  final double height;
  final double pixelRatio;

  /// 只带字体；字号、颜色、描边逐条决定。
  final TextStyle style;
  final double laneHeight;
  final int lanes;
  final List<_PlacedDanmaku> entries;

  /// 按开始时间排序后的同一批数据，二分查找用。
  final List<_PlacedDanmaku> byStart;

  /// 高级弹幕自己定位置，不占轨道。
  final AdvancedLayer advanced;

  /// 只保存当前在屏幕上的弹幕的图像；离开屏幕即释放。
  final Map<_PlacedDanmaku, DanmakuSprite> sprites = Map.identity();

  void dispose() {
    for (final sprite in sprites.values) {
      sprite.image.dispose();
    }
    sprites.clear();
    advanced.dispose();
  }
}

_DanmakuLayout _buildLayout(
  List<BiliDanmaku> items,
  DanmakuSettings settings,
  double width,
  double height,
  double pixelRatio,
  TextStyle style,
) {
  final laneHeight = 26.0 * settings.fontScale;
  final usable = height * settings.area.clamp(0.2, 1.0).toDouble();
  final lanes = math.max(1, (usable / laneHeight).floor());
  final laneFreeAt = List<int>.filled(lanes, 0);

  final placed = <_PlacedDanmaku>[];
  // 同屏数量由轨道数限制（没有空闲轨道的弹幕会被跳过）。这里曾有一个按「整片」计数的
  // 上限，弹幕多的视频放到几分钟后就再也没有弹幕了。

  for (final item in items) {
    final isTop = item.mode == 5;
    final isBottom = item.mode == 4;
    if (!settings.enabled) break;
    if (item.mode > 6) continue;
    if (!isTop && !isBottom && !settings.showScroll) continue;
    if (isTop && !settings.showTop) continue;
    if (isBottom && !settings.showBottom) continue;
    if (!settings.keepColor && item.color != 0xFFFFFF) continue;
    if (settings.blockWords.any(
      (w) => w.isNotEmpty && item.content.toLowerCase().contains(w.toLowerCase()),
    )) {
      continue;
    }
    if (item.content.trim().isEmpty) continue;

    final duration = isBottom || isTop
        ? 4200
        : (9000 / settings.speed.clamp(0.4, 3.0)).round();
    final start = item.progressMs;
    final end = start + duration;

    if (isBottom || isTop) {
      var lane = isTop ? 0 : lanes - 1;
      // 固定弹幕也做简单去重：找到第一个空闲轨道
      for (var i = 0; i < lanes; i++) {
        final candidate = isTop ? i : lanes - 1 - i;
        if (laneFreeAt[candidate] <= start) {
          lane = candidate;
          break;
        }
      }
      if (laneFreeAt[lane] > start) continue;
      laneFreeAt[lane] = end;
      placed.add(
        _PlacedDanmaku(
          item: item,
          lane: lane,
          startMs: start,
          endMs: end,
          kind: isTop ? _DanmakuKind.top : _DanmakuKind.bottom,
        ),
      );
    } else {
      var lane = -1;
      for (var i = 0; i < lanes; i++) {
        if (laneFreeAt[i] <= start) {
          lane = i;
          break;
        }
      }
      if (lane < 0) continue;
      laneFreeAt[lane] = end;
      placed.add(
        _PlacedDanmaku(
          item: item,
          lane: lane,
          startMs: start,
          endMs: end,
          kind: _DanmakuKind.scroll,
        ),
      );
    }
  }

  placed.sort((a, b) => a.startMs.compareTo(b.startMs));
  return _DanmakuLayout(
    width: width,
    height: height,
    pixelRatio: pixelRatio,
    style: style,
    laneHeight: laneHeight,
    lanes: lanes,
    entries: placed,
    byStart: placed,
    advanced: AdvancedLayer(
      entries: prepareAdvanced(items, settings),
      size: Size(width, height),
      pixelRatio: pixelRatio,
      style: style,
    ),
  );
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.layout,
    required this.positionMs,
    required this.settings,
  });

  final _DanmakuLayout layout;
  final int positionMs;
  final DanmakuSettings settings;

  @override
  void paint(Canvas canvas, Size size) {
    final sprites = layout.sprites;
    if (!settings.enabled) {
      if (sprites.isNotEmpty) layout.dispose();
      return;
    }
    final paint = Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.fromRGBO(255, 255, 255, settings.opacity.clamp(0.1, 1.0).toDouble());
    final visible = <_PlacedDanmaku>{};
    // 「同屏密度」是同一时刻最多显示多少条
    final limit = math.max(1, settings.density);
    // 只画窗口内的弹幕：往前找 start <= position 的最后一条，往前回溯。
    final startIndex = _lowerBound(layout.byStart, positionMs);
    for (var i = startIndex; i < layout.byStart.length; i++) {
      final entry = layout.byStart[i];
      if (entry.startMs > positionMs) break;
      if (entry.endMs <= positionMs) continue;
      if (visible.length >= limit) break;
      visible.add(entry);
      final sprite = sprites[entry] ??= rasterizeDanmaku(entry.item, settings, layout.style, layout.pixelRatio);
      _paintSprite(canvas, size, entry, sprite, paint);
    }
    if (sprites.length > visible.length) {
      sprites.removeWhere((entry, sprite) {
        if (visible.contains(entry)) return false;
        sprite.image.dispose();
        return true;
      });
    }
    layout.advanced.paint(canvas, positionMs, settings.opacity.clamp(0.1, 1.0).toDouble());
  }

  int _lowerBound(List<_PlacedDanmaku> list, int value) {
    var low = 0;
    var high = list.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (list[mid].startMs < value) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    // 回退一段，保证跨窗口仍在显示的长弹幕不会漏画
    return math.max(0, low - 400);
  }

  void _paintSprite(Canvas canvas, Size size, _PlacedDanmaku entry, DanmakuSprite sprite, Paint paint) {
    final textWidth = sprite.width - sprite.inset * 2;
    final progress =
        ((positionMs - entry.startMs) / (entry.endMs - entry.startMs)).clamp(0.0, 1.0).toDouble();
    final y = entry.lane * layout.laneHeight + 6;
    final double x;
    switch (entry.kind) {
      case _DanmakuKind.scroll:
        x = size.width - progress * (size.width + textWidth);
      case _DanmakuKind.top:
      case _DanmakuKind.bottom:
        x = (size.width - textWidth) / 2;
    }
    final image = sprite.image;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(x - sprite.inset, y - sprite.inset, sprite.width, sprite.height),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter old) =>
      old.positionMs != positionMs ||
      old.layout != layout ||
      old.settings != settings;
}
