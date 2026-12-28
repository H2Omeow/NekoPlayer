import 'dart:ui';

import '../i18n/tr.dart';

enum OverlayAlign { left, center, right }

/// 桌面歌词的字体。[app] 跟着软件用的字体走。
enum OverlayFont { app, sans, serif, kai }

/// 桌面歌词长什么样。字号、不透明度和要不要显示歌名这些开关在 DesktopIntegration 里，这里只管外观。
class OverlayStyle {
  const OverlayStyle({
    this.preset = 'neko',
    this.sung = const Color(0xFFFF8C96),
    this.sungEnd,
    this.idle = const Color(0xFFCAC2DC),
    this.idleEnd,
    this.stroke = const Color(0xFF000000),
    this.strokeWidth = 0,
    this.shadowColor = const Color(0xFF000000),
    this.shadow = 0,
    this.background = const Color(0xFF111116),
    this.backgroundAlpha = 1,
    this.radius = 12,
    this.weight = 700,
    this.font = OverlayFont.app,
    this.align = OverlayAlign.center,
    this.width = 760,
  });

  static const maxStroke = 6.0;
  static const maxShadow = 16.0;
  static const maxRadius = 40.0;
  static const minWidth = 320.0;
  static const maxWidth = 1600.0;

  /// 用的是哪套现成配色；自己改过颜色后是空的。
  final String preset;

  /// 已经唱到的字。[sungEnd] 不为空就从左到右渐变过去。
  final Color sung;
  final Color? sungEnd;

  /// 还没唱到的字，第二行和歌名也用它。
  final Color idle;
  final Color? idleEnd;
  final Color stroke;
  final double strokeWidth;
  final Color shadowColor;
  final double shadow;
  final Color background;
  final double backgroundAlpha;
  final double radius;
  final int weight;
  final OverlayFont font;
  final OverlayAlign align;
  final double width;

  OverlayStyle copyWith({
    String? preset,
    Color? sung,
    Color? Function()? sungEnd,
    Color? idle,
    Color? Function()? idleEnd,
    Color? stroke,
    double? strokeWidth,
    Color? shadowColor,
    double? shadow,
    Color? background,
    double? backgroundAlpha,
    double? radius,
    int? weight,
    OverlayFont? font,
    OverlayAlign? align,
    double? width,
  }) => OverlayStyle(
    preset: preset ?? this.preset,
    sung: sung ?? this.sung,
    sungEnd: sungEnd == null ? this.sungEnd : sungEnd(),
    idle: idle ?? this.idle,
    idleEnd: idleEnd == null ? this.idleEnd : idleEnd(),
    stroke: stroke ?? this.stroke,
    strokeWidth: (strokeWidth ?? this.strokeWidth).clamp(0, maxStroke),
    shadowColor: shadowColor ?? this.shadowColor,
    shadow: (shadow ?? this.shadow).clamp(0, maxShadow),
    background: background ?? this.background,
    backgroundAlpha: (backgroundAlpha ?? this.backgroundAlpha).clamp(0, 1),
    radius: (radius ?? this.radius).clamp(0, maxRadius),
    weight: (weight ?? this.weight).clamp(300, 900) ~/ 100 * 100,
    font: font ?? this.font,
    align: align ?? this.align,
    width: (width ?? this.width).clamp(minWidth, maxWidth),
  );

  /// 换一套配色，字体、对齐和宽度不动。
  OverlayStyle withPreset(OverlayPreset preset) => preset.style.copyWith(
    preset: preset.id,
    weight: weight,
    font: font,
    align: align,
    width: width,
  );

  Map<String, dynamic> toJson() => {
    'preset': preset,
    'sung': sung.toARGB32(),
    if (sungEnd case final end?) 'sungEnd': end.toARGB32(),
    'idle': idle.toARGB32(),
    if (idleEnd case final end?) 'idleEnd': end.toARGB32(),
    'stroke': stroke.toARGB32(),
    'strokeWidth': strokeWidth,
    'shadowColor': shadowColor.toARGB32(),
    'shadow': shadow,
    'background': background.toARGB32(),
    'backgroundAlpha': backgroundAlpha,
    'radius': radius,
    'weight': weight,
    'font': font.name,
    'align': align.name,
    'width': width,
  };

  /// 认不出的项用默认值，不会因为一项坏了整套都丢。
  static OverlayStyle fromJson(Object? value) {
    const fallback = OverlayStyle();
    if (value is! Map) return fallback;
    Color? color(String key) => switch (value[key]) {
      final int argb => Color(argb & 0xFFFFFFFF),
      _ => null,
    };
    double? number(String key) => switch (value[key]) {
      final num number when number.isFinite => number.toDouble(),
      _ => null,
    };
    return fallback.copyWith(
      preset: value['preset'] is String ? value['preset'] as String : '',
      sung: color('sung'),
      sungEnd: () => color('sungEnd'),
      idle: color('idle'),
      idleEnd: () => color('idleEnd'),
      stroke: color('stroke'),
      strokeWidth: number('strokeWidth'),
      shadowColor: color('shadowColor'),
      shadow: number('shadow'),
      background: color('background'),
      backgroundAlpha: number('backgroundAlpha'),
      radius: number('radius'),
      weight: number('weight')?.round(),
      font: OverlayFont.values.asNameMap()[value['font']],
      align: OverlayAlign.values.asNameMap()[value['align']],
      width: number('width'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OverlayStyle &&
      other.preset == preset &&
      other.sung == sung &&
      other.sungEnd == sungEnd &&
      other.idle == idle &&
      other.idleEnd == idleEnd &&
      other.stroke == stroke &&
      other.strokeWidth == strokeWidth &&
      other.shadowColor == shadowColor &&
      other.shadow == shadow &&
      other.background == background &&
      other.backgroundAlpha == backgroundAlpha &&
      other.radius == radius &&
      other.weight == weight &&
      other.font == font &&
      other.align == align &&
      other.width == width;

  @override
  int get hashCode => Object.hash(
    preset, sung, sungEnd, idle, idleEnd, stroke, strokeWidth, shadowColor, //
    shadow, background, backgroundAlpha, radius, weight, font, align, width,
  );
}

/// 一套现成的配色。安卓的 LyricStyle.kt 里是同样几套，改一边要一起改。
class OverlayPreset {
  const OverlayPreset(this.id, this._name, this.style);
  final String id;
  final String Function() _name;
  final OverlayStyle style;
  String get name => _name();

  static final all = [
    OverlayPreset('neko', () => tr('樱粉'), const OverlayStyle()),
    OverlayPreset(
      'violet',
      () => tr('紫蓝'),
      const OverlayStyle(
        sung: Color(0xFFB388FF),
        sungEnd: Color(0xFF82B1FF),
        idle: Color(0xFFF1EDF8),
        shadow: 4,
        background: Color(0xFF000000),
        backgroundAlpha: .4,
      ),
    ),
    OverlayPreset(
      'clear',
      () => tr('白字描边'),
      const OverlayStyle(
        sung: Color(0xFFFFFFFF),
        idle: Color(0xFFC9CED6),
        strokeWidth: 3,
        shadow: 3,
        background: Color(0xFF000000),
        backgroundAlpha: 0,
      ),
    ),
    OverlayPreset(
      'neon',
      () => tr('霓虹'),
      const OverlayStyle(
        sung: Color(0xFF39E8FF),
        sungEnd: Color(0xFFFF5FD2),
        idle: Color(0xFFE8E4FF),
        stroke: Color(0xFF1B1238),
        strokeWidth: 2,
        shadowColor: Color(0xFF7A5CFF),
        shadow: 10,
        background: Color(0xFF120A2A),
        backgroundAlpha: .55,
        radius: 20,
      ),
    ),
    OverlayPreset(
      'gold',
      () => tr('鎏金'),
      const OverlayStyle(
        sung: Color(0xFFFFE08A),
        sungEnd: Color(0xFFF0A63C),
        idle: Color(0xFFF6EBD4),
        stroke: Color(0xFF3A2208),
        strokeWidth: 1.5,
        shadow: 5,
        background: Color(0xFF1D140A),
        backgroundAlpha: .6,
        radius: 16,
      ),
    ),
    OverlayPreset(
      'mint',
      () => tr('薄荷'),
      const OverlayStyle(
        sung: Color(0xFF5EF0C0),
        sungEnd: Color(0xFF4CC3FF),
        idle: Color(0xFFE3F5F0),
        shadow: 4,
        background: Color(0xFF08201D),
        backgroundAlpha: .55,
        radius: 24,
      ),
    ),
    OverlayPreset(
      'paper',
      () => tr('浅色'),
      const OverlayStyle(
        sung: Color(0xFFD93A5B),
        idle: Color(0xFF4A4550),
        background: Color(0xFFFFFFFF),
        backgroundAlpha: .88,
        radius: 16,
      ),
    ),
  ];
}
