import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

/// 高级弹幕（mode 7）：正文是一个 JSON 数组，写着从哪走到哪、多透明、转多少度。
///
/// 顺序：起点 x、起点 y、"起始-结束透明度"、停留秒数、文字、Z 轴旋转、Y 轴旋转、
/// 终点 x、终点 y、移动毫秒数、等待毫秒数、描边、字体、匀速、路径。
/// 坐标小于 1 是比例，其余是像素，按 [stageWidth] × [stageHeight] 的舞台算；这里读进来一律换成比例：
/// 左上角 (0,0)，右下角 (1,1)，可以在外面。
///
/// 安卓端 `data/bilibili/AdvancedDanmaku.kt` 是同一套解析，改一边要一起改。
class AdvancedDanmaku {
  const AdvancedDanmaku({
    required this.text,
    this.from = const Offset(.1, .1),
    Offset? to,
    this.alphaFrom = 1,
    this.alphaTo = 1,
    this.lifeMs = 4500,
    this.rotateZ = 0,
    this.rotateY = 0,
    this.moveMs = 500,
    this.delayMs = 0,
    this.outline = true,
    this.font = '',
    this.linear = true,
    this.path = const [],
  }) : to = to ?? from;

  static const mode = 7;
  static const stageWidth = 891.0;
  static const stageHeight = 589.0;

  /// 一条最多显示这么久；别人写的更长也只显示到这里，免得一直挡着。
  static const maxLifeMs = 60000;

  final String text;
  final Offset from;
  final Offset to;
  final double alphaFrom;
  final double alphaTo;
  final int lifeMs;
  final double rotateZ;
  final double rotateY;
  final int moveMs;
  final int delayMs;
  final bool outline;
  final String font;
  final bool linear;

  /// 有路径时沿着它走，起点终点不算。
  final List<Offset> path;

  AdvancedDanmaku copyWith({
    String? text,
    Offset? from,
    Offset? to,
    double? alphaFrom,
    double? alphaTo,
    int? lifeMs,
    double? rotateZ,
    double? rotateY,
    int? moveMs,
    int? delayMs,
    bool? outline,
    String? font,
    List<Offset>? path,
  }) => AdvancedDanmaku(
    text: text ?? this.text,
    from: from ?? this.from,
    to: to ?? this.to,
    alphaFrom: alphaFrom ?? this.alphaFrom,
    alphaTo: alphaTo ?? this.alphaTo,
    lifeMs: lifeMs ?? this.lifeMs,
    rotateZ: rotateZ ?? this.rotateZ,
    rotateY: rotateY ?? this.rotateY,
    moveMs: moveMs ?? this.moveMs,
    delayMs: delayMs ?? this.delayMs,
    outline: outline ?? this.outline,
    font: font ?? this.font,
    linear: linear,
    path: path ?? this.path,
  );

  /// 出现 [t] 毫秒后在哪里。
  Offset positionAt(int t) {
    final moved = moveMs <= 0 ? (t >= delayMs ? 1.0 : 0.0) : ((t - delayMs) / moveMs).clamp(0.0, 1.0);
    if (path.length < 2) return Offset.lerp(from, to, moved)!;
    final lengths = [
      for (var i = 1; i < path.length; i++) (path[i] - path[i - 1]).scale(stageWidth, stageHeight).distance,
    ];
    var left = lengths.fold(0.0, (sum, length) => sum + length) * moved;
    for (final (i, length) in lengths.indexed) {
      if (left <= length && length > 0) return Offset.lerp(path[i], path[i + 1], left / length)!;
      left -= length;
    }
    return path.last;
  }

  double alphaAt(int t) => lifeMs <= 0 ? alphaTo : alphaFrom + (alphaTo - alphaFrom) * (t / lifeMs).clamp(0.0, 1.0);

  String encode() => jsonEncode([
    _coordinate(from.dx, stageWidth),
    _coordinate(from.dy, stageHeight),
    '${number(alphaFrom)}-${number(alphaTo)}',
    number(lifeMs / 1000),
    text,
    rotateZ.round(),
    rotateY.round(),
    _coordinate(to.dx, stageWidth),
    _coordinate(to.dy, stageHeight),
    moveMs,
    delayMs,
    outline,
    font,
    linear ? 1 : 0,
    if (path.length >= 2)
      [
        for (final (i, point) in path.indexed)
          '${i == 0 ? 'M' : 'L'}${_coordinate(point.dx, stageWidth)},${_coordinate(point.dy, stageHeight)}',
      ].join(),
  ]);

  /// 读不懂时返回 null。
  static AdvancedDanmaku? parse(String content) {
    Object? decoded;
    try {
      decoded = jsonDecode(content);
    } catch (_) {
      return null;
    }
    if (decoded is! List) return null;
    final list = decoded;
    String? raw(int i) {
      final value = i < list.length ? list[i] : null;
      if (value is! String && value is! num && value is! bool) return null;
      final text = '$value'.trim();
      return text.isEmpty ? null : text;
    }

    double? real(int i) => _finite(raw(i));
    final value = list.length > 4 ? list[4] : null;
    final text = (value is String || value is num ? '$value' : '').replaceAll('/n', '\n').replaceAll(r'\n', '\n');
    if (text.trim().isEmpty) return null;
    final from = Offset(_ratio(raw(0), stageWidth) ?? 0, _ratio(raw(1), stageHeight) ?? 0);
    final alpha = raw(2)?.split('-') ?? const <String>[];
    double? alphaOf(int i) => i < alpha.length ? _finite(alpha[i])?.clamp(0.0, 1.0) : null;
    final alphaFrom = alphaOf(0) ?? 1;
    int time(double value) => value.round().clamp(0, maxLifeMs);
    final life = time((real(3) ?? 4.5) * 1000);
    final delay = time(real(10) ?? 0);
    final outline = raw(11)?.toLowerCase();
    final linear = raw(13);
    return AdvancedDanmaku(
      text: text,
      from: from,
      to: Offset(_ratio(raw(7), stageWidth) ?? from.dx, _ratio(raw(8), stageHeight) ?? from.dy),
      alphaFrom: alphaFrom,
      alphaTo: alphaOf(1) ?? alphaFrom,
      lifeMs: life,
      rotateZ: real(5) ?? 0,
      rotateY: real(6) ?? 0,
      moveMs: time(real(9) ?? (life - delay).toDouble()),
      delayMs: delay,
      outline: outline != 'false' && outline != '0',
      font: raw(12) ?? '',
      linear: linear == '1' || linear == 'true',
      path: _parsePath(raw(14) ?? ''),
    );
  }

  static final _pathPoint = RegExp(r'[ML]\s*(-?[\d.]+)[\s,]+(-?[\d.]+)', caseSensitive: false);

  static List<Offset> _parsePath(String raw) {
    final points = <Offset>[];
    for (final match in _pathPoint.allMatches(raw).take(500)) {
      final x = _ratio(match.group(1), stageWidth), y = _ratio(match.group(2), stageHeight);
      if (x != null && y != null) points.add(Offset(x, y));
    }
    return points.length >= 2 ? points : const [];
  }

  static double? _finite(String? raw) {
    final value = double.tryParse(raw?.trim() ?? '');
    return value != null && value.isFinite ? value : null;
  }

  static double? _ratio(String? raw, double size) {
    final value = _finite(raw);
    if (value == null) return null;
    // 「1.0」是最右边，「1」是第一个像素
    return value.abs() < 1 || (value == 1 && raw!.contains('.')) ? value : value / size;
  }

  static String _coordinate(double ratio, double size) =>
      ratio >= 0 && ratio < .99995 ? number(ratio, 4) : '${(ratio * size).round()}';

  static String number(double value, [int digits = 2]) {
    final text = value.toStringAsFixed(digits);
    return text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
  }
}

/// 舞台在画面里的位置：保持比例居中，字号跟着一起缩放。
class DanmakuStage {
  DanmakuStage(Size size)
    : scale = math.min(size.width / AdvancedDanmaku.stageWidth, size.height / AdvancedDanmaku.stageHeight),
      _size = size;

  final Size _size;
  final double scale;

  Offset get _origin => Offset(
    (_size.width - AdvancedDanmaku.stageWidth * scale) / 2,
    (_size.height - AdvancedDanmaku.stageHeight * scale) / 2,
  );

  Offset place(Offset ratio) =>
      _origin + ratio.scale(AdvancedDanmaku.stageWidth * scale, AdvancedDanmaku.stageHeight * scale);

  Offset ratioOf(Offset point) =>
      (point - _origin).scale(1 / (AdvancedDanmaku.stageWidth * scale), 1 / (AdvancedDanmaku.stageHeight * scale));
}
