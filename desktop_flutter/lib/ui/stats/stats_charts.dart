import 'dart:math';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../neko_theme.dart';
import 'stats_text.dart';

/// 纵轴最高到多少秒：取整的分钟或小时，两格正好也是整的。
int niceTop(int seconds) {
  const steps = [2, 10, 20, 30, 60, 120, 240, 360, 480, 720, 1200, 1800, 2400, 3600, 4800, 7200, 12000];
  final minutes = (seconds + 59) ~/ 60;
  return steps.firstWhere((step) => step >= minutes, orElse: () => (minutes + 5999) ~/ 6000 * 6000) * 60;
}

String _axisLabel(int seconds) =>
    seconds < 3600 ? tr('{count} 分钟', {'count': seconds ~/ 60}) : tr('{count} 小时', {'count': seconds ~/ 3600});

/// 柱状图：鼠标移上去、点一下或者左右划，上面写出是哪一根、多久。
/// [tick] 是下面的字，空的不写；[label] 是选中时的名字。
class BarChart extends StatefulWidget {
  const BarChart({super.key, required this.values, required this.tick, required this.label, required this.description, this.height = 180});

  final List<int> values;
  final String Function(int index) tick;
  final String Function(int index) label;
  final String description;
  final double height;

  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  int? picked;

  @override
  void didUpdateWidget(BarChart old) {
    super.didUpdateWidget(old);
    if (old.values.length != widget.values.length) picked = null;
  }

  /// [gutter] 是左边写刻度的地方。
  void pick(double x, double width, double gutter) {
    final next = ((x - gutter) / (width - gutter) * widget.values.length).floor().clamp(0, widget.values.length - 1);
    if (next != picked) setState(() => picked = next);
  }

  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    if (values.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    var best = 0;
    for (final (index, value) in values.indexed) {
      if (value > values[best]) best = index;
    }
    final shown = picked ?? best;
    final text = statTime(values[shown]);
    final top = niceTop(values[best]);
    final style = theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final gutter = [top ~/ 2, top].map((value) => _widthOf(_axisLabel(value), style)).reduce(max) + 6;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          picked == null ? tr('最多：{name}，{time}', {'name': widget.label(shown), 'time': text}) : '${widget.label(shown)} · $text',
          style: theme.textTheme.bodyMedium?.copyWith(color: picked == null ? theme.colorScheme.onSurfaceVariant : null),
        ),
        const SizedBox(height: NekoSpace.xs),
        LayoutBuilder(
          builder: (context, limits) => Semantics(
            label: widget.description,
            child: MouseRegion(
              onHover: (event) => pick(event.localPosition.dx, limits.maxWidth, gutter),
              onExit: (_) => setState(() => picked = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) => pick(details.localPosition.dx, limits.maxWidth, gutter),
                onHorizontalDragUpdate: (details) => pick(details.localPosition.dx, limits.maxWidth, gutter),
                child: CustomPaint(
                  size: Size(limits.maxWidth, widget.height),
                  painter: _BarPainter(
                    values: values,
                    ticks: [for (var i = 0; i < values.length; i++) widget.tick(i)],
                    top: top,
                    gutter: gutter,
                    shown: shown,
                    color: theme.colorScheme.primary,
                    line: theme.colorScheme.outlineVariant,
                    style: style,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

TextPainter _text(String text, TextStyle style) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: TextDirection.ltr,
)..layout();

double _widthOf(String text, TextStyle style) {
  final painter = _text(text, style);
  final width = painter.width;
  painter.dispose();
  return width;
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.values,
    required this.ticks,
    required this.top,
    required this.gutter,
    required this.shown,
    required this.color,
    required this.line,
    required this.style,
  });

  final List<int> values;
  final List<String> ticks;
  final int top;
  final double gutter;
  final int shown;
  final Color color;
  final Color line;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    const head = 18.0;
    final floor = size.height - 20;
    final hair = Paint()..color = line;
    for (var step = 0; step < 3; step++) {
      final y = floor - (floor - head) * step / 2;
      canvas.drawRect(Rect.fromLTWH(gutter, y, size.width - gutter, 1), hair);
      if (step > 0) {
        final text = _text(_axisLabel(top * step ~/ 2), style);
        text.paint(canvas, Offset(gutter - 6 - text.width, y - text.height / 2));
        text.dispose();
      }
    }
    final slot = (size.width - gutter) / values.length;
    final width = max(1.0, min(slot - 2, 24.0));
    final bar = Paint()..isAntiAlias = true;
    for (final (index, value) in values.indexed) {
      final left = gutter + slot * index + (slot - width) / 2;
      if (value > 0) {
        final high = max(2.0, (floor - head) * value / top);
        final round = Radius.circular(min(4, min(width / 2, high)));
        bar.color = index == shown ? color : color.withValues(alpha: .55);
        canvas.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(left, floor - high, width, high), topLeft: round, topRight: round), bar);
      }
      if (ticks[index].isEmpty) continue;
      final text = _text(ticks[index], style);
      text.paint(canvas, Offset((left + width / 2 - text.width / 2).clamp(0, max(0, size.width - text.width)), floor + 4));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.values != values || old.gutter != gutter || old.shown != shown || old.color != color || old.line != line || old.style != style;
}

/// 一条细细的比例：满格是第一名。
class ShareBar extends StatelessWidget {
  const ShareBar(this.part, {super.key});
  final double part;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 4,
        child: LinearProgressIndicator(value: part.clamp(.01, 1), color: color, backgroundColor: color.withValues(alpha: .16)),
      ),
    );
  }
}
