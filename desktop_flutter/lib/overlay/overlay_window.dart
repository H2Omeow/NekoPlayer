import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../diagnostics/crash_log.dart';
import 'overlay_painter.dart';

/// 把画好的桌面歌词交给系统那边的窗口。
///
/// 字在这里画成图，原生窗口只负责贴图和逐字变色时的拼接，所以 Windows 和 Linux 上看起来一样，
/// 也和设置页的预览一样。一句歌词只画一次；进度条每秒补一小条；逐字变色只告诉窗口边界走到哪了。
class OverlayWindow {
  OverlayWindow({required this.channel, required this.painter, required this.position});

  final MethodChannel channel;

  /// 现在该画什么；[width] 是最多能用多宽。
  final OverlayPainter Function(double width) painter;

  /// 正在唱到哪里，越准越好。
  final Duration Function() position;

  static const _frame = Duration(milliseconds: 33);

  bool _visible = false;
  bool _disposed = false;
  bool _busy = false;
  bool _dirty = false;
  bool _filling = false;
  double? _scale;
  double _available = 1920;
  Object? _drawn;
  int? _second;
  int? _fill;
  OverlayPainter? _shown;
  Timer? _timer;

  /// 显示或收起。收起后什么都不画。
  void show(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _forget();
    if (visible) {
      refresh();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// 窗口到了另一台缩放不同的显示器上。
  void rescaled(Object? metrics) {
    if (_measure(metrics)) {
      _forget();
      refresh();
    }
  }

  bool _measure(Object? metrics) {
    if (metrics is! Map) return false;
    final scale = metrics['scale'];
    final width = metrics['width'];
    final before = (_scale, _available);
    if (scale is num && scale.isFinite && scale > 0) _scale = scale.toDouble().clamp(.5, 6);
    if (width is num && width.isFinite && width > 0) _available = width.toDouble();
    return before != (_scale, _available);
  }

  void _forget() {
    _drawn = null;
    _second = null;
    _fill = null;
    _shown = null;
  }

  /// 内容、样子或进度变了。没有变化时什么也不做，可以随便叫。
  void refresh() {
    if (!_visible || _disposed) return;
    _dirty = true;
    if (!_busy) unawaited(_send());
  }

  Future<void> _send() async {
    _busy = true;
    try {
      while (_dirty && _visible && !_disposed) {
        _dirty = false;
        if (_scale == null) {
          _measure(await channel.invokeMethod<Object?>('overlayMetrics'));
          _scale ??= 1;
        }
        final scale = _scale!;
        final next = painter(_available / scale);
        final key = (next.content.key, next.style, next.fontSize, next.width, next.fontFamily, next.minimumBackground, scale);
        if (key != _drawn) {
          await _whole(next, scale);
          _drawn = key;
          _second = next.content.position.inSeconds;
          _shown = next;
        } else if (next.content.showProgress && _second != next.content.position.inSeconds) {
          _second = next.content.position.inSeconds;
          await _strip(next, scale);
        }
        _tick(next);
      }
    } catch (failure) {
      // 下次有变化时再试；歌词窗口出问题不影响播放
      _forget();
      CrashLog.warn('overlay', '桌面歌词没画出来：$failure');
    } finally {
      _busy = false;
    }
  }

  void _tick(OverlayPainter now) {
    final moving = _visible && !_disposed && now.timed && now.content.playing;
    if (moving == (_timer != null)) return;
    _timer?.cancel();
    _timer = moving ? Timer.periodic(_frame, (_) => unawaited(_sweep())) : null;
  }

  Future<void> _sweep() async {
    final shown = _shown;
    if (_filling || shown == null || !shown.timed) return;
    final fill = (shown.fillAt(position()) * _scale!).round();
    if (fill == _fill) return;
    _fill = fill;
    _filling = true;
    try {
      await channel.invokeMethod<void>('overlayFill', {'fill': fill});
    } catch (_) {
      // 下一次再走
    } finally {
      _filling = false;
    }
  }

  static Future<Uint8List> _pixels(OverlayPainter painter, double scale, int top, int width, int height, {required bool sung}) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..translate(0, -top.toDouble())
      ..scale(scale);
    painter.paint(canvas, sung: sung);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  Future<void> _whole(OverlayPainter next, double scale) async {
    final width = max(1, (next.width * scale).round());
    final height = max(1, (next.height * scale).round());
    final pixels = await _pixels(next, scale, 0, width, height, sung: false);
    final sungTop = (next.lineRow.top * scale).round();
    final sungHeight = min(height - sungTop, (next.lineRow.height * scale).ceil());
    final sung = next.timed ? await _pixels(next, scale, sungTop, width, sungHeight, sung: true) : null;
    if (!_visible || _disposed) return;
    _fill = next.timed ? (next.fillAt(position()) * scale).round() : 0;
    _measure(
      await channel.invokeMethod<Object?>('overlayFrame', {
        'width': width,
        'height': height,
        'pixels': pixels,
        if (sung != null) ...{'sung': sung, 'sungTop': sungTop, 'sungHeight': sungHeight},
        'fill': _fill,
        'buttons': Int32List.fromList([
          for (final box in next.buttons)
            for (final edge in [box.left, box.top, box.right, box.bottom]) (edge * scale).round(),
        ]),
      }),
    );
  }

  Future<void> _strip(OverlayPainter next, double scale) async {
    final width = max(1, (next.width * scale).round());
    final height = max(1, (next.height * scale).round());
    final top = (next.progressRow.top * scale).floor();
    final part = min(height - top, (next.progressRow.height * scale).ceil());
    final pixels = await _pixels(next, scale, top, width, part, sung: false);
    if (!_visible || _disposed) return;
    await channel.invokeMethod<void>('overlayPatch', {'top': top, 'height': part, 'pixels': pixels});
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
