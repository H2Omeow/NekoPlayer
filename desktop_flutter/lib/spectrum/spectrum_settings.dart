import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../i18n/tr.dart';

enum SpectrumStyle { bars, wave, dots }

enum SpectrumTheme { cover, rose, cyber, gold, aurora, custom }

/// 封面周围那圈频谱的设置。安卓的 SpectrumSettings.kt 是同样的项目和默认值。
class SpectrumSettings {
  const SpectrumSettings({
    this.enabled = true,
    this.style = SpectrumStyle.bars,
    this.theme = SpectrumTheme.cover,
    this.color = const Color(0xFFF0546E),
    this.colorEnd = const Color(0xFF4CA3FF),
    this.height = 1,
    this.smooth = .5,
    this.bars = 72,
    this.rotate = true,
    this.beat = true,
    this.peaks = false,
    this.glow = true,
    this.online = true,
  });

  static const minHeight = .4;
  static const maxHeight = 1.8;
  static const minBars = 32;
  static const maxBars = 120;

  final bool enabled;
  final SpectrumStyle style;
  final SpectrumTheme theme;

  /// 「自定义」用的两个颜色，低音到高音。
  final Color color;
  final Color colorEnd;
  final double height;
  final double smooth;

  /// 半圈多少条，另外半圈是对称的。
  final int bars;
  final bool rotate;

  /// 鼓点来时整圈一起跳一下。
  final bool beat;
  final bool peaks;
  final bool glow;

  /// 在线歌曲也取真实的声音，只有电脑上有这一项：普通播放时要另外取一遍歌曲。
  final bool online;

  SpectrumSettings copyWith({
    bool? enabled,
    SpectrumStyle? style,
    SpectrumTheme? theme,
    Color? color,
    Color? colorEnd,
    double? height,
    double? smooth,
    int? bars,
    bool? rotate,
    bool? beat,
    bool? peaks,
    bool? glow,
    bool? online,
  }) => SpectrumSettings(
    enabled: enabled ?? this.enabled,
    style: style ?? this.style,
    theme: theme ?? this.theme,
    color: color ?? this.color,
    colorEnd: colorEnd ?? this.colorEnd,
    height: (height ?? this.height).clamp(minHeight, maxHeight),
    smooth: (smooth ?? this.smooth).clamp(0, 1),
    bars: (bars ?? this.bars).clamp(minBars, maxBars),
    rotate: rotate ?? this.rotate,
    beat: beat ?? this.beat,
    peaks: peaks ?? this.peaks,
    glow: glow ?? this.glow,
    online: online ?? this.online,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'style': style.name,
    'theme': theme.name,
    'color': color.toARGB32(),
    'colorEnd': colorEnd.toARGB32(),
    'height': height,
    'smooth': smooth,
    'bars': bars,
    'rotate': rotate,
    'beat': beat,
    'peaks': peaks,
    'glow': glow,
    'online': online,
  };

  /// 认不出的项用默认值。
  static SpectrumSettings fromJson(Object? value) {
    if (value is! Map) return const SpectrumSettings();
    double? number(String key) => switch (value[key]) {
      final num number when number.isFinite => number.toDouble(),
      _ => null,
    };
    bool? flag(String key) => value[key] is bool ? value[key] as bool : null;
    Color? color(String key) => value[key] is int ? Color((value[key] as int) & 0xFFFFFFFF | 0xFF000000) : null;
    return const SpectrumSettings().copyWith(
      enabled: flag('enabled'),
      style: SpectrumStyle.values.asNameMap()[value['style']],
      theme: SpectrumTheme.values.asNameMap()[value['theme']],
      color: color('color'),
      colorEnd: color('colorEnd'),
      height: number('height'),
      smooth: number('smooth'),
      bars: number('bars')?.round(),
      rotate: flag('rotate'),
      beat: flag('beat'),
      peaks: flag('peaks'),
      glow: flag('glow'),
      online: flag('online'),
    );
  }

  @override
  bool operator ==(Object other) => other is SpectrumSettings && jsonEncode(other.toJson()) == jsonEncode(toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// 从低音到高音的两个颜色。[cover] 是封面里取出来的，还没取到就先用玫瑰色。
(Color, Color) spectrumColors(SpectrumSettings settings, (Color, Color)? cover) => switch (settings.theme) {
  SpectrumTheme.cover => cover ?? spectrumColors(settings.copyWith(theme: SpectrumTheme.rose), null),
  SpectrumTheme.rose => (const Color(0xFFF7547E), const Color(0xFF45A8F5)),
  SpectrumTheme.cyber => (const Color(0xFFA64DFF), const Color(0xFFFF4DB8)),
  SpectrumTheme.gold => (const Color(0xFFF0A63C), const Color(0xFFFFE9A8)),
  SpectrumTheme.aurora => (const Color(0xFF2BE38E), const Color(0xFF2FA9FF)),
  SpectrumTheme.custom => (settings.color, settings.colorEnd),
};

/// 从封面的像素（RGBA）里挑两个颜色：最抢眼的一个，和跟它差得远的另一个；黑白封面用浅灰。
/// 安卓的 coverColors 是同一套算法。
(Color, Color) coverColors(List<int> rgba) {
  const buckets = 24;
  final weight = List.filled(buckets, 0.0);
  final hues = List.filled(buckets, 0.0);
  final vivid = List.filled(buckets, 0.0);
  for (var index = 0; index + 3 < rgba.length; index += 4) {
    final r = rgba[index] / 255, g = rgba[index + 1] / 255, b = rgba[index + 2] / 255;
    final high = max(r, max(g, b)), low = min(r, min(g, b));
    final span = high - low;
    if (span < .12 || high < .15) continue;
    final sixth = high == r
        ? (g - b) / span
        : high == g
        ? (b - r) / span + 2
        : (r - g) / span + 4;
    final hue = (sixth * 60 + 360) % 360;
    final saturation = span / high;
    // 又鲜艳又亮的才抢眼
    final score = saturation * saturation * high;
    final bucket = (hue / (360 / buckets)).floor() % buckets;
    weight[bucket] += score;
    hues[bucket] += hue * score;
    vivid[bucket] += saturation * score;
  }
  Color shade(int bucket) => HSVColor.fromAHSV(
    1,
    hues[bucket] / weight[bucket],
    // 太暗太淡的颜色画在封面周围看不见，提一提
    (vivid[bucket] / weight[bucket]).clamp(.45, .8),
    1,
  ).toColor();
  var first = 0;
  for (var bucket = 1; bucket < buckets; bucket++) {
    if (weight[bucket] > weight[first]) first = bucket;
  }
  if (weight[first] <= 0 || weight[first] * 200 < rgba.length / 4) return (const Color(0xFFE8E6EE), const Color(0xFFA9A6B8));
  int? second;
  for (var bucket = 0; bucket < buckets; bucket++) {
    final gap = (bucket - first).abs();
    if (min(gap, buckets - gap) < 3 || weight[bucket] < weight[first] * .12) continue;
    if (second == null || weight[bucket] > weight[second]) second = bucket;
  }
  final main = shade(first);
  if (second != null) return (main, shade(second));
  // 只有一种颜色的封面：另一头用挨着的颜色
  final hsv = HSVColor.fromColor(main);
  return (main, hsv.withHue((hsv.hue + 45) % 360).toColor());
}

String spectrumThemeName(SpectrumTheme theme) => switch (theme) {
  SpectrumTheme.cover => tr('跟随封面'),
  SpectrumTheme.rose => tr('玫瑰'),
  SpectrumTheme.cyber => tr('赛博'),
  SpectrumTheme.gold => tr('鎏金'),
  SpectrumTheme.aurora => tr('极光'),
  SpectrumTheme.custom => tr('自定义'),
};

String spectrumStyleName(SpectrumStyle style) => switch (style) {
  SpectrumStyle.bars => tr('条形'),
  SpectrumStyle.wave => tr('波浪'),
  SpectrumStyle.dots => tr('圆点'),
};

/// 频谱设置现在的样子，改了马上生效并存下来。
class SpectrumController extends ChangeNotifier {
  SpectrumController({Future<String?> Function()? read, Future<void> Function(String)? write})
    : _read = read ?? (() => SharedPreferencesAsync().getString(key)),
      _write = write ?? ((value) => SharedPreferencesAsync().setString(key, value));

  static const key = 'nekoplayer.flutter.spectrum.v1';
  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;
  SpectrumSettings settings = const SpectrumSettings();
  Timer? _saving;
  bool _disposed = false;

  Future<void> load() async {
    try {
      final raw = await _read();
      if (raw == null || _disposed) return;
      settings = SpectrumSettings.fromJson(jsonDecode(raw));
      notifyListeners();
    } catch (_) {
      // 读不出来就用默认的，不影响听歌
    }
  }

  void update(SpectrumSettings next) {
    if (_disposed || next == settings) return;
    settings = next;
    notifyListeners();
    // 拖滑块时一秒改几十次，停下来再存
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 400), _save);
  }

  void _save() {
    _saving = null;
    unawaited(_write(jsonEncode(settings.toJson())).catchError((Object _) {}));
  }

  @override
  void dispose() {
    if (_saving != null) {
      _saving!.cancel();
      _save();
    }
    _disposed = true;
    super.dispose();
  }
}
