import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../video/video_settings.dart';
import '../danmaku_overlay.dart';
import 'live_chat_log.dart';

const _fixedMs = 4200;

/// 弹幕走哪一行。和点播不同，这里不知道后面还有什么，只能来一条排一条：
/// 前一条整个进了画面、后一条又追不上它，就能走同一行。
class LiveDanmakuLanes {
  LiveDanmakuLanes({required this.count, required this.width, required this.scrollMs, this.gap = 16});

  final int count;
  final double width;
  final int scrollMs;
  final double gap;

  late final _scrolling = List<({int start, double width})?>.filled(count, null);
  late final _top = List.filled(count, 0);
  late final _bottom = List.filled(count, 0);

  /// 滚动弹幕能走的那一行，都占着时返回 -1。
  int scroll(int now, double textWidth) {
    for (var lane = 0; lane < count; lane++) {
      final before = _scrolling[lane];
      if (before != null) {
        final elapsed = now - before.start;
        final entered = elapsed * (width + before.width) / scrollMs >= before.width + gap;
        // 新的一条到达左边时，前一条得已经走完
        final reachesLeft = scrollMs * width / (width + textWidth);
        if (!entered || elapsed + reachesLeft < scrollMs) continue;
      }
      _scrolling[lane] = (start: now, width: textWidth);
      return lane;
    }
    return -1;
  }

  int fixed(int now, {required bool bottom}) {
    final until = bottom ? _bottom : _top;
    final lane = until.indexWhere((end) => end <= now);
    if (lane >= 0) until[lane] = now + _fixedMs;
    return lane;
  }
}

class _Flying {
  _Flying(this.sprite, this.mode, this.lane, this.start, this.end);

  final DanmakuSprite sprite;
  final int mode;
  final int lane;
  final int start;
  final int end;

  double get textWidth => sprite.width - sprite.inset * 2;
}

/// 直播弹幕：来一条飞一条。没有弹幕时不刷新画面。
class LiveDanmakuLayer extends StatefulWidget {
  const LiveDanmakuLayer({super.key, required this.queue, required this.settings});

  final LiveDanmakuQueue queue;
  final DanmakuSettings settings;

  @override
  State<LiveDanmakuLayer> createState() => LiveDanmakuLayerState();
}

@visibleForTesting
class LiveDanmakuLayerState extends State<LiveDanmakuLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => _step());
  final _frame = ValueNotifier(0);
  final _flying = <_Flying>[];
  LiveDanmakuLanes _lanes = LiveDanmakuLanes(count: 1, width: 1, scrollMs: 9000);
  TextStyle _font = const TextStyle();
  double _ratio = 1;
  Size _size = Size.zero;

  int get flying => _flying.length;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() => widget.queue.onArrive = () {
    if (mounted && !_ticker.isActive) _ticker.start();
  };

  @override
  void didUpdateWidget(LiveDanmakuLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queue != widget.queue) {
      oldWidget.queue.onArrive = null;
      _attach();
    }
    // 字号、速度变了，正在飞的按旧样子飞完会叠在一起
    if (oldWidget.settings != widget.settings) _reset(_size);
  }

  @override
  void dispose() {
    widget.queue
      ..onArrive = null
      ..clear();
    _ticker.dispose();
    _drop();
    _frame.dispose();
    super.dispose();
  }

  void _drop() {
    for (final item in _flying) {
      item.sprite.image.dispose();
    }
    _flying.clear();
  }

  double get _laneHeight => 26 * widget.settings.fontScale;

  void _reset(Size size) {
    _drop();
    _size = size;
    final lanes = size.height * widget.settings.area.clamp(.2, 1) / _laneHeight;
    _lanes = LiveDanmakuLanes(
      count: math.max(1, lanes.floor()),
      width: size.width,
      scrollMs: (9000 / widget.settings.speed.clamp(.4, 3)).round(),
    );
  }

  void _step() {
    final queue = widget.queue;
    final now = queue.now;
    _flying.removeWhere((item) {
      if (item.end > now) return false;
      item.sprite.image.dispose();
      return true;
    });
    // 一帧最多排几条，突然来一大批也不会卡这一帧
    for (var room = 3; room > 0 && _flying.length < math.max(1, widget.settings.density); room--) {
      final next = queue.first;
      if (next == null) break;
      final sprite = rasterizeDanmaku(next.item, widget.settings, _font, _ratio);
      final mode = next.item.mode;
      final fixed = mode == 4 || mode == 5;
      final lane = fixed
          ? _lanes.fixed(now, bottom: mode == 4)
          : _lanes.scroll(now, sprite.width - sprite.inset * 2);
      if (lane < 0) {
        sprite.image.dispose();
        // 现在没有空行。等太久的不要了，不然画面上全是很早以前的话
        if (now - next.at > 2000) queue.take();
        break;
      }
      queue.take();
      _flying.add(_Flying(sprite, mode, lane, now, now + (fixed ? _fixedMs : _lanes.scrollMs)));
    }
    if (_flying.isEmpty && queue.first == null) _ticker.stop();
    _frame.value++;
  }

  @override
  Widget build(BuildContext context) {
    _ratio = MediaQuery.devicePixelRatioOf(context);
    final theme = Theme.of(context).textTheme.bodyMedium;
    _font = TextStyle(fontFamily: theme?.fontFamily, fontFamilyFallback: theme?.fontFamilyFallback);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.biggest != _size) _reset(box.biggest);
          return RepaintBoundary(
            child: ClipRect(child: CustomPaint(size: box.biggest, painter: _LivePainter(this, _frame))),
          );
        },
      ),
    );
  }
}

class _LivePainter extends CustomPainter {
  _LivePainter(this.layer, Listenable repaint) : super(repaint: repaint);

  final LiveDanmakuLayerState layer;

  @override
  void paint(Canvas canvas, Size size) {
    final now = layer.widget.queue.now;
    final paint = Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.fromRGBO(255, 255, 255, layer.widget.settings.opacity.clamp(.1, 1));
    for (final item in layer._flying) {
      final sprite = item.sprite;
      final fixed = item.mode == 4 || item.mode == 5;
      final x = fixed
          ? (size.width - item.textWidth) / 2
          : size.width - (now - item.start) / (item.end - item.start) * (size.width + item.textWidth);
      final y = item.mode == 4
          ? size.height - (item.lane + 1) * layer._laneHeight - 6
          : item.lane * layer._laneHeight + 6;
      canvas.drawImageRect(
        sprite.image,
        Rect.fromLTWH(0, 0, sprite.image.width.toDouble(), sprite.image.height.toDouble()),
        Rect.fromLTWH(x - sprite.inset, y - sprite.inset, sprite.width, sprite.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) => old.layer != layer;
}
