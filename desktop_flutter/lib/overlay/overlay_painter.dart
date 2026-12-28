import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../domain/library.dart';
import 'overlay_style.dart';

/// 桌面歌词现在该显示的内容。
class OverlayContent {
  const OverlayContent({
    this.title = '',
    this.line = '',
    this.words = const [],
    this.second = '',
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.playing = false,
    this.twoLines = true,
    this.showTitle = true,
    this.showProgress = true,
    this.showControls = true,
  });

  final String title;
  final String line;

  /// 逐字时间；没有就整行都算唱到了。
  final List<LyricWord> words;
  final String second;
  final Duration position;
  final Duration duration;
  final bool playing;
  final bool twoLines;
  final bool showTitle;
  final bool showProgress;
  final bool showControls;

  /// 变了就要整张重画；只有进度在走时不用。
  Object get key => (title, line, words.length, second, playing, twoLines, showTitle, showProgress, showControls, duration);
}

/// 桌面歌词窗口的排版和绘制。设置页的预览和真正的窗口用的是同一份，看到的就是得到的。
/// 数字都按 100% 缩放写，放大由画布统一做。
class OverlayPainter {
  OverlayPainter({
    required this.content,
    required this.style,
    required this.fontSize,
    required double width,
    this.fontFamily,
    this.fallback = const [],
    this.minimumBackground = 0,
  }) : width = max(width, 1) {
    _layout();
  }

  final OverlayContent content;
  final OverlayStyle style;
  final double fontSize;
  final double width;

  /// 跟随软件时用的字体。
  final String? fontFamily;
  final List<String> fallback;

  /// 背景全透明时，点在字以外的地方会漏到后面的窗口上，拖不动；留一点点看不出来的底色。
  final double minimumBackground;

  static const _gap = 6.0;
  static const _buttonWidth = 56.0;
  static const _buttonHeight = 28.0;
  static const _progressHeight = 22.0;

  late final double height;
  late final Rect titleRow;
  late final Rect lineRow;
  late final Rect secondRow;
  late final Rect progressRow;

  /// 上一首、播放 / 暂停、下一首。
  late final List<Rect> buttons;
  late final double _lineSize;
  late final double _lineLeft;

  /// 每个字唱完时，变色的边界走到哪里。
  late final List<double> _edges;

  double get padding => max(16, style.radius * .6);
  double get _inner => max(1, width - padding * 2);

  static List<String> _families(OverlayFont font) => switch (font) {
    OverlayFont.app => const [],
    OverlayFont.sans => const ['Microsoft YaHei', 'Noto Sans CJK SC', 'Source Han Sans SC', 'PingFang SC', 'sans-serif'],
    OverlayFont.serif => const ['Noto Serif CJK SC', 'Source Han Serif SC', 'SimSun', 'serif'],
    OverlayFont.kai => const ['KaiTi', 'Kaiti SC', 'AR PL UKai CN', 'FZKai-Z03', 'serif'],
  };

  TextStyle _text(double size, int weight) {
    final families = _families(style.font);
    return TextStyle(
      fontSize: size,
      height: 1.2,
      fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
      fontFamily: families.isEmpty ? fontFamily : families.first,
      fontFamilyFallback: [...families.skip(1), ...fallback],
    );
  }

  TextPainter _painter(String text, TextStyle style) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  );

  /// 放不下时先缩小一点，最多缩到六成，再放不下才省略。
  double _fit(String text, double size, int weight) {
    if (text.isEmpty) return size;
    final painter = _painter(text, _text(size, weight))..layout();
    final wide = painter.width;
    painter.dispose();
    return wide <= _inner ? size : size * max(.6, _inner / wide * .995);
  }

  double _left(double textWidth) => switch (style.align) {
    OverlayAlign.left => padding,
    OverlayAlign.center => (width - textWidth) / 2,
    OverlayAlign.right => width - padding - textWidth,
  };

  String get _line => content.words.isEmpty ? content.line : content.words.map((word) => word.text).join();

  void _layout() {
    var y = 10.0;
    Rect row(double height, {double after = 0}) {
      final rect = Rect.fromLTWH(0, y, width, height);
      y += height + after;
      return rect;
    }

    titleRow = content.showTitle ? row(max(20, fontSize * .62)) : Rect.zero;
    lineRow = row(fontSize * 1.5);
    secondRow = content.twoLines ? row(fontSize * .65 * 1.5) : Rect.zero;
    if (content.showProgress) y += _gap / 2;
    progressRow = content.showProgress ? row(_progressHeight) : Rect.zero;
    if (content.showControls) {
      y += _gap;
      final left = (width - _buttonWidth * 3 - 24) / 2;
      buttons = [
        for (var index = 0; index < 3; index++)
          Rect.fromLTWH(left + index * (_buttonWidth + 12), y, _buttonWidth, _buttonHeight),
      ];
      y += _buttonHeight;
    } else {
      buttons = const [];
    }
    height = (y + 10).ceilToDouble();

    _lineSize = _fit(_line, fontSize, style.weight);
    final painter = _painter(_line, _text(_lineSize, style.weight))..layout(maxWidth: _inner);
    _lineLeft = _left(painter.width);
    var offset = 0;
    _edges = [
      for (final word in content.words)
        _lineLeft +
            painter
                .getOffsetForCaret(TextPosition(offset: offset += word.text.length), Rect.zero)
                .dx
                .clamp(0, painter.width),
    ];
    painter.dispose();
  }

  bool get timed => _edges.isNotEmpty;

  /// 唱到 [position] 时，变色的边界在哪里。
  double fillAt(Duration position) {
    var from = _lineLeft;
    for (var index = 0; index < _edges.length; index++) {
      final word = content.words[index];
      if (position < word.time) return from;
      final progress = word.progress(position);
      if (progress < 1) return from + (_edges[index] - from) * progress;
      from = _edges[index];
    }
    return width;
  }

  Paint _fill(Color color, Color? end, double left, double width, {double alpha = 1}) {
    Color faded(Color color) => color.withValues(alpha: color.a * alpha);
    if (end == null) return Paint()..color = faded(color);
    return Paint()
      ..shader = ui.Gradient.linear(Offset(left, 0), Offset(left + max(1, width), 0), [faded(color), faded(end)]);
  }

  void _drawText(Canvas canvas, String text, Rect row, double size, int weight, Color color, Color? end, {double alpha = 1}) {
    if (text.isEmpty) return;
    final base = _text(size, weight);
    final measured = _painter(text, base)..layout(maxWidth: _inner);
    final left = _left(measured.width);
    final at = Offset(left, row.top + (row.height - measured.height) / 2);
    final shadows = style.shadow <= 0
        ? null
        : [Shadow(color: style.shadowColor, blurRadius: style.shadow, offset: Offset(0, style.shadow * .12))];
    // 小字配同样粗的描边会糊成一团，按字号缩
    final stroke = style.strokeWidth * min(1, size / 30);
    void draw(TextStyle style) => _painter(text, style)
      ..layout(maxWidth: _inner)
      ..paint(canvas, at)
      ..dispose();
    if (stroke > 0) {
      draw(
        base.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 2
            ..strokeJoin = StrokeJoin.round
            ..color = style.stroke,
          shadows: shadows,
        ),
      );
    }
    draw(
      base.copyWith(
        foreground: _fill(color, end, left, measured.width, alpha: alpha),
        shadows: stroke > 0 ? null : shadows,
      ),
    );
    measured.dispose();
  }

  /// [sung]：这一行画成已经唱到的样子。没有逐字时间时总是这样。
  void paint(Canvas canvas, {required bool sung}) {
    final alpha = max(style.backgroundAlpha, minimumBackground);
    if (alpha > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, width, height), Radius.circular(min(style.radius, height / 2))),
        Paint()..color = style.background.withValues(alpha: alpha),
      );
    }
    if (content.showTitle) {
      final size = max(12.0, fontSize * .42);
      _drawText(canvas, content.title, titleRow, _fit(content.title, size, 400), 400, style.idle, null, alpha: .7);
    }
    final lit = sung || !timed;
    _drawText(
      canvas, _line, lineRow, _lineSize, style.weight, //
      lit ? style.sung : style.idle, lit ? style.sungEnd : style.idleEnd,
    );
    if (content.twoLines) {
      final size = fontSize * .65;
      final weight = max(400, style.weight - 200);
      _drawText(canvas, content.second, secondRow, _fit(content.second, size, weight), weight, style.idle, style.idleEnd);
    }
    if (content.showProgress) _paintProgress(canvas);
    if (content.showControls) _paintButtons(canvas);
  }

  static String _clock(Duration value) =>
      '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

  void _paintProgress(Canvas canvas) {
    final total = content.duration;
    final time = _painter('${_clock(content.position)} / ${_clock(total)}', _text(12, 400).copyWith(
      color: style.idle.withValues(alpha: .8),
      fontFeatures: const [FontFeature.tabularFigures()],
    ))..layout();
    time.paint(canvas, Offset(width - padding - time.width, progressRow.top + (progressRow.height - time.height) / 2));
    final right = width - padding - time.width - 12;
    time.dispose();
    if (right <= padding) return;
    final track = RRect.fromLTRBR(padding, progressRow.center.dy - 2.5, right, progressRow.center.dy + 2.5, const Radius.circular(3));
    canvas.drawRRect(track, Paint()..color = style.idle.withValues(alpha: .24));
    if (total <= Duration.zero) return;
    final part = (content.position.inMicroseconds / total.inMicroseconds).clamp(0.0, 1.0);
    canvas
      ..save()
      ..clipRRect(track)
      ..drawRect(
        Rect.fromLTRB(track.left, track.top, track.left + track.width * part, track.bottom),
        _fill(style.sung, style.sungEnd, track.left, track.width),
      )
      ..restore();
  }

  void _paintButtons(Canvas canvas) {
    final paint = Paint()..color = style.idle;
    for (var index = 0; index < buttons.length; index++) {
      final box = buttons[index];
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(8)),
        Paint()..color = style.idle.withValues(alpha: .14),
      );
      final center = box.center;
      void triangle(double left, double right) => canvas.drawPath(
        Path()
          ..moveTo(center.dx + left, center.dy - 6)
          ..lineTo(center.dx + right, center.dy)
          ..lineTo(center.dx + left, center.dy + 6)
          ..close(),
        paint,
      );
      void bar(double left) =>
          canvas.drawRect(Rect.fromLTWH(center.dx + left, center.dy - 6, 3, 12), paint);
      switch (index) {
        case 0:
          bar(-7);
          triangle(6, -3);
        case 1 when content.playing:
          bar(-5);
          bar(2);
        case 1:
          triangle(-4, 7);
        default:
          triangle(-6, 3);
          bar(4);
      }
    }
  }
}
