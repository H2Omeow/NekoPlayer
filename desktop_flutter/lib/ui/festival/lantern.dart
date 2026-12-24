import 'package:flutter/material.dart';

const _red = Color(0xFFD9342B);
const _glow = Color(0xFFFF7A4D);
const _gold = Color(0xFFFFC24B);

/// 小灯笼，灯身正好画在 [body] 里，穗子往下多出一截。
void _paintLantern(Canvas canvas, Rect body, {double opacity = 1, bool tassel = true}) {
  Color shade(Color color) => color.withValues(alpha: color.a * opacity);
  final width = body.width;
  final cap = Rect.fromCenter(center: body.topCenter, width: width * .5, height: body.height * .16);
  final gold = Paint()..color = shade(_gold);

  if (tassel) {
    final top = body.bottomCenter + Offset(0, cap.height / 2);
    final line = Paint()
      ..color = shade(_gold)
      ..strokeWidth = width * .06
      ..strokeCap = StrokeCap.round;
    for (final (x, length) in const [(-.12, .3), (0.0, .4), (.12, .3)]) {
      canvas.drawLine(top + Offset(x * width, 0), top + Offset(x * width, length * body.height), line);
    }
  }

  canvas.drawOval(
    body,
    Paint()
      ..shader = RadialGradient(colors: [shade(_glow), shade(_red)], radius: .75).createShader(body),
  );
  // 灯骨：越靠边越弯
  final rib = Paint()
    ..color = shade(_gold.withValues(alpha: .55))
    ..style = PaintingStyle.stroke
    ..strokeWidth = width * .035;
  for (final part in const [.36, .74]) {
    canvas.drawOval(Rect.fromCenter(center: body.center, width: width * part, height: body.height), rib);
  }
  final corner = Radius.circular(cap.height * .4);
  canvas.drawRRect(RRect.fromRectAndRadius(cap, corner), gold);
  canvas.drawRRect(RRect.fromRectAndRadius(cap.shift(Offset(0, body.height)), corner), gold);
}

/// 挂在角上的灯笼，[cord] 是绳子的长度。
class Lantern extends StatelessWidget {
  const Lantern({super.key, this.size = 28, this.cord = 0});

  /// 灯身的宽。
  final double size;
  final double cord;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size(size, cord + size * 1.4), painter: _LanternPainter(size, cord)),
  );
}

class _LanternPainter extends CustomPainter {
  const _LanternPainter(this.width, this.cord);
  final double width;
  final double cord;

  @override
  void paint(Canvas canvas, Size size) {
    if (cord > 0) {
      canvas.drawLine(
        Offset(size.width / 2, 0),
        Offset(size.width / 2, cord),
        Paint()
          ..color = _gold.withValues(alpha: .7)
          ..strokeWidth = 1,
      );
    }
    _paintLantern(canvas, Rect.fromLTWH(0, cord + width * .07, width, width * .84));
  }

  @override
  bool shouldRepaint(_LanternPainter old) => old.width != width || old.cord != cord;
}

/// 播放进度条上的小灯笼，拖动时大一点。
class LanternThumbShape extends SliderComponentShape {
  const LanternThumbShape({required this.radius});

  /// 平时圆点的半径，灯笼比它大一圈。
  final double radius;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final width = radius * 2.8 * (1 + .25 * activationAnimation.value);
    _paintLantern(
      context.canvas,
      Rect.fromCenter(center: center, width: width, height: width * .86),
      opacity: .4 + .6 * enableAnimation.value,
      tassel: false,
    );
  }
}
