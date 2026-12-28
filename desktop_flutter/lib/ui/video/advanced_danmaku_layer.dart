import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../video/advanced_danmaku.dart';
import '../../video/bili_client.dart';
import '../../video/video_settings.dart';

/// 解析好的一条高级弹幕，播放和编辑预览共用。
class AdvancedEntry {
  const AdvancedEntry({required this.startMs, required this.body, required this.color, required this.fontSize});

  final int startMs;
  final AdvancedDanmaku body;
  final int color;
  final int fontSize;
}

List<AdvancedEntry> prepareAdvanced(List<BiliDanmaku> items, DanmakuSettings settings) {
  if (!settings.enabled || !settings.showAdvanced) return const [];
  final out = <AdvancedEntry>[];
  for (final item in items) {
    if (item.mode != AdvancedDanmaku.mode) continue;
    final body = AdvancedDanmaku.parse(item.content);
    if (body == null) continue;
    final text = body.text.toLowerCase();
    if (settings.blockWords.any((word) => word.isNotEmpty && text.contains(word.toLowerCase()))) continue;
    out.add(AdvancedEntry(startMs: item.progressMs, body: body, color: item.color, fontSize: item.fontSize));
  }
  return out..sort((a, b) => a.startMs.compareTo(b.startMs));
}

/// 画高级弹幕。每条第一次出现时画成一张图，之后每帧只挪动这张图。
class AdvancedLayer {
  AdvancedLayer({required this.entries, required this.size, required this.pixelRatio, required this.style})
    : _stage = DanmakuStage(size);

  /// 同一时刻最多画这么多条，防止有人用几千条拼画把电脑拖慢。
  static const maxAtOnce = 150;

  /// 按出现时间排好。
  final List<AdvancedEntry> entries;
  final Size size;
  final double pixelRatio;

  /// 只带字体。
  final TextStyle style;
  final DanmakuStage _stage;
  final _images = Map<AdvancedEntry, ({ui.Image image, Size size})>.identity();

  static const _inset = 4.0;

  void dispose() {
    for (final item in _images.values) {
      item.image.dispose();
    }
    _images.clear();
  }

  void paint(Canvas canvas, int nowMs, double opacity) {
    if (entries.isEmpty) return;
    var low = 0, high = entries.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      entries[middle].startMs < nowMs - AdvancedDanmaku.maxLifeMs ? low = middle + 1 : high = middle;
    }
    final visible = Set<AdvancedEntry>.identity();
    for (var i = low; i < entries.length && visible.length < maxAtOnce; i++) {
      final age = nowMs - entries[i].startMs;
      if (age < 0) break;
      if (age > entries[i].body.lifeMs) continue;
      visible.add(entries[i]);
      paintEntry(canvas, entries[i], age, opacity);
    }
    _images.removeWhere((entry, item) {
      if (visible.contains(entry)) return false;
      item.image.dispose();
      return true;
    });
  }

  void paintEntry(Canvas canvas, AdvancedEntry entry, int age, double opacity) {
    final body = entry.body;
    final alpha = body.alphaAt(age) * opacity;
    if (alpha <= .004) return;
    final sprite = _images[entry] ??= _rasterize(entry);
    final at = _stage.place(body.positionAt(age));
    canvas
      ..save()
      ..translate(at.dx, at.dy);
    if (body.rotateZ != 0) canvas.rotate(body.rotateZ * math.pi / 180);
    // 绕竖轴转只影响宽度；转过 90 度就是背面的反字
    if (body.rotateY != 0) canvas.scale(math.cos(body.rotateY * math.pi / 180), 1);
    canvas
      ..drawImageRect(
        sprite.image,
        Rect.fromLTWH(0, 0, sprite.image.width.toDouble(), sprite.image.height.toDouble()),
        const Offset(-_inset, -_inset) & sprite.size,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0)),
      )
      ..restore();
  }

  ({ui.Image image, Size size}) _rasterize(AdvancedEntry entry) {
    final body = entry.body;
    final base = style.copyWith(
      fontSize: entry.fontSize.clamp(8, 128) * _stage.scale,
      fontWeight: FontWeight.w700,
      height: 1.2,
      // 别人电脑上的字体这里不一定有，没有就用界面的字体
      fontFamily: body.font.isEmpty ? style.fontFamily : body.font,
      fontFamilyFallback: [?style.fontFamily, ...?style.fontFamilyFallback],
    );
    TextPainter painter(TextStyle style) => TextPainter(
      text: TextSpan(text: body.text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final fill = painter(base.copyWith(color: Color(0xFF000000 | entry.color)));
    final rgb = entry.color;
    final dark = (rgb >> 16 & 0xFF) + (rgb >> 8 & 0xFF) + (rgb & 0xFF) < 230;
    final stroke = body.outline
        ? painter(
            base.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeJoin = StrokeJoin.round
                ..strokeWidth = math.max(1.5, 2.4 * _stage.scale)
                // 黑字配白边，别的配黑边
                ..color = dark ? const Color(0xB3FFFFFF) : const Color(0xB3000000),
            ),
          )
        : null;
    final size = Size(fill.width + _inset * 2, fill.height + _inset * 2);
    // 几百个字的一条也不能做出一张显卡放不下的图
    final ratio = math.min(pixelRatio, 4096 / math.max(1, size.longestSide));
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    stroke?.paint(canvas, const Offset(_inset, _inset));
    fill.paint(canvas, const Offset(_inset, _inset));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      math.max(1, (size.width * ratio).ceil()),
      math.max(1, (size.height * ratio).ceil()),
    );
    picture.dispose();
    fill.dispose();
    stroke?.dispose();
    return (image: image, size: size);
  }
}

/// 大会员渐变色的三个颜色，从左到右。
const vipGradient = [Color(0xFFFF8FB4), Color(0xFFFFC46B), Color(0xFF7ADBFF)];
