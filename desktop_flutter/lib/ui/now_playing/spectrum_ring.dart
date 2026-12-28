import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../appearance_controller.dart';
import '../../data/app_http.dart';
import '../../domain/library.dart';
import '../../playback/playback_engine.dart';
import '../../spectrum/spectrum_analyzer.dart';
import '../../spectrum/spectrum_feed.dart';
import '../../spectrum/spectrum_motion.dart';
import '../../spectrum/spectrum_settings.dart';
import '../widgets/artwork.dart';

/// 现在要不要显示频谱：设置里开着，而且没有要求减少动效、没有开性能模式。
bool spectrumVisible(BuildContext context) {
  final appearance = AppearanceScope.maybeOf(context);
  return appearance != null &&
      appearance.spectrum.settings.enabled &&
      !appearance.performanceUiEnabled &&
      !MediaQuery.disableAnimationsOf(context);
}

/// 封面和外面那圈频谱，一共占 [size] 见方。[cover] 按给的大小画一张圆的封面。
///
/// 看不见（页面盖住、窗口最小化）就完全停下；暂停后落下来也停。
class SpectrumRing extends StatefulWidget {
  const SpectrumRing({
    super.key,
    required this.engine,
    required this.settings,
    required this.size,
    required this.cover,
    this.track,
    this.demo = false,
  });
  final PlaybackEngine engine;
  final SpectrumSettings settings;
  final double size;
  final Widget Function(double size) cover;
  final Track? track;

  /// 没在放歌时也动给人看，设置里的预览用。
  final bool demo;

  static const coverPart = .72;

  @override
  State<SpectrumRing> createState() => _SpectrumRingState();
}

class _SpectrumRingState extends State<SpectrumRing> with SingleTickerProviderStateMixin {
  late SpectrumFeed _feed = SpectrumFeed(widget.engine);
  final _motion = SpectrumMotion();
  final _bands = Float64List(spectrumBands);
  final _frame = _Frame();
  late final Ticker _ticker = createTicker(_tick);
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(onStateChange: (_) => _sync());
  Duration _last = Duration.zero;
  bool _shown = true;
  (Color, Color)? _coverColors;
  String? _coverOf;

  @override
  void initState() {
    super.initState();
    widget.engine.status.addListener(_sync);
    _lifecycle; // 从现在开始听
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    _readCover();
    _sync();
  }

  @override
  void didUpdateWidget(SpectrumRing old) {
    super.didUpdateWidget(old);
    if (!identical(old.engine, widget.engine)) {
      old.engine.status.removeListener(_sync);
      widget.engine.status.addListener(_sync);
      _feed.close();
      _feed = SpectrumFeed(widget.engine);
    }
    _readCover();
    _sync();
  }

  bool get _onScreen => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => _shown,
    _ => false,
  };

  bool get _moving => widget.engine.playing || widget.demo;

  void _sync() {
    if (!mounted) return;
    _feed.online = widget.settings.online;
    if (!_onScreen) {
      _feed.close();
      _ticker.stop();
      _motion.reset();
      return;
    }
    _feed.open();
    if (!_ticker.isActive && (_moving || !_motion.resting)) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final seconds = _last == Duration.zero ? 1 / 60 : (elapsed - _last).inMicroseconds / 1000000;
    _last = elapsed;
    var sound = _feed.read(_bands);
    if (widget.demo && !widget.engine.playing) sound = SpectrumSound.soft;
    if (sound == SpectrumSound.soft) SpectrumMotion.soft(elapsed.inMicroseconds / 1000000, _bands);
    _motion.step(sound == SpectrumSound.silent ? null : _bands, seconds, widget.settings.smooth);
    if (_moving) _motion.rotation = (_motion.rotation + seconds * .15) % (2 * pi);
    _frame.next();
    if (!_moving && _motion.resting) _ticker.stop();
  }

  /// 从封面里取颜色。用的就是封面那张已经下载好的图，不再下一遍。
  void _readCover() {
    if (widget.settings.theme != SpectrumTheme.cover) return;
    final uri = Artwork.safeUri(widget.track?.online?.artwork);
    if (_coverOf == '$uri') return;
    _coverOf = '$uri';
    if (uri == null) {
      _coverColors = null;
      return;
    }
    final wanted = _coverOf;
    final stream = ResizeImage(NetworkImage(sizedArtwork(uri, 600)), width: 600).resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      stream.removeListener(listener);
      unawaited(
        info.image.toByteData().then((data) {
          final total = info.image.width * info.image.height;
          info.dispose();
          if (data == null || !mounted || _coverOf != wanted) return;
          final step = max(1, total ~/ 1600);
          final pixels = [
            for (var pixel = 0; pixel < total; pixel += step)
              for (var part = 0; part < 4; part++) data.getUint8(pixel * 4 + part),
          ];
          setState(() => _coverColors = coverColors(pixels));
        }).catchError((Object _) {}),
      );
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }

  @override
  void dispose() {
    widget.engine.status.removeListener(_sync);
    _lifecycle.dispose();
    _ticker.dispose();
    _feed.close();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.size * SpectrumRing.coverPart;
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: SpectrumPainter(
                    motion: _motion,
                    settings: widget.settings,
                    colors: spectrumColors(widget.settings, _coverColors),
                    repaint: _frame,
                  ),
                ),
              ),
            ),
          ),
          widget.cover(cover),
        ],
      ),
    );
  }
}

class _Frame extends ChangeNotifier {
  void next() => notifyListeners();
}

/// 画一圈频谱：低音在下面，往两边对称地到最高音。
class SpectrumPainter extends CustomPainter {
  SpectrumPainter({required this.motion, required this.settings, required this.colors, super.repaint});
  final SpectrumMotion motion;
  final SpectrumSettings settings;
  final (Color, Color) colors;

  /// 从低音 0 到高音 1 之间某处的条有多长，占 [room] 的多少。
  double _length(Float64List values, double t) {
    final beat = settings.beat ? motion.pulse * .3 * (1 - .7 * t) : 0;
    return ((SpectrumMotion.at(values, t) + beat) * settings.height).clamp(0, 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final center = size.center(Offset.zero);
    final beat = settings.beat ? motion.pulse : 0.0;
    final base = side * (SpectrumRing.coverPart / 2 + .016 + .008 * beat);
    final room = side / 2 - base;
    final turn = pi / 2 + (settings.rotate ? motion.rotation : 0);
    if (settings.glow) _glow(canvas, center, base, room, beat);
    switch (settings.style) {
      case SpectrumStyle.bars:
        _bars(canvas, center, base, room, turn, dots: false);
      case SpectrumStyle.dots:
        _bars(canvas, center, base, room, turn, dots: true);
      case SpectrumStyle.wave:
        _wave(canvas, center, base, room, turn);
    }
  }

  void _glow(Canvas canvas, Offset center, double base, double room, double beat) {
    var energy = 0.0;
    for (var band = 0; band < spectrumBands; band += 4) {
      energy += motion.levels[band];
    }
    final strength = (energy / 16 * .5 + beat * .25).clamp(0.0, .4);
    if (strength < .01) return;
    final radius = base + room;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [colors.$1.withValues(alpha: strength), colors.$2.withValues(alpha: strength * .4), colors.$2.withValues(alpha: 0)],
          [base / radius * .96, base / radius + (1 - base / radius) * .4, 1],
        ),
    );
  }

  void _bars(Canvas canvas, Offset center, double base, double room, double turn, {required bool dots}) {
    final count = settings.bars;
    final pitch = pi * base / count;
    final thickness = min(pitch * .56, room * .14);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = thickness;
    final gap = thickness * 1.7;
    for (var index = 0; index < count; index++) {
      final t = index / (count - 1);
      final strength = _length(motion.levels, t);
      final length = max(thickness * .1, (room - thickness) * strength);
      final color = Color.lerp(Color.lerp(colors.$1, colors.$2, t), Colors.white, strength * .28)!;
      paint.color = color.withValues(alpha: .62 + .38 * strength);
      final peak = settings.peaks ? base + (room - thickness) * _length(motion.peaks, t) : 0.0;
      for (final side in const [1, -1]) {
        final angle = turn + side * (index + .5) * pi / count;
        final direction = Offset(cos(angle), sin(angle));
        if (dots) {
          for (var out = 0.0; out <= length; out += gap) {
            paint.color = color.withValues(alpha: (.95 - .55 * out / room).clamp(0, 1));
            canvas.drawLine(center + direction * (base + out), center + direction * (base + out + .01), paint);
          }
        } else {
          canvas.drawLine(center + direction * base, center + direction * (base + length), paint);
        }
        if (settings.peaks && peak > base + length + thickness * 1.2) {
          paint.color = color.withValues(alpha: .8);
          canvas.drawLine(center + direction * peak, center + direction * (peak + .01), paint);
          paint.color = color.withValues(alpha: .62 + .38 * strength);
        }
      }
    }
  }

  void _wave(Canvas canvas, Offset center, double base, double room, double turn) {
    final count = settings.bars;
    final ring = ui.Gradient.sweep(
      center, [colors.$1, colors.$2, colors.$1], const [0, .5, 1], TileMode.clamp, 0, 2 * pi, //
      (Matrix4.translationValues(center.dx, center.dy, 0)
            ..rotateZ(turn)
            ..translateByDouble(-center.dx, -center.dy, 0, 1))
          .storage,
    );
    final outline = _loop(center, base, room, turn, count, motion.levels);
    canvas
      ..drawPath(
        Path.combine(PathOperation.difference, outline, Path()..addOval(Rect.fromCircle(center: center, radius: base * .98))),
        Paint()
          ..shader = ring
          ..color = const Color(0x59000000),
      )
      ..drawPath(
        outline,
        Paint()
          ..shader = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(1.5, room * .05),
      );
    if (settings.peaks) {
      canvas.drawPath(
        _loop(center, base + room * .04, room * .96, turn, count, motion.peaks),
        Paint()
          ..shader = ring
          ..color = const Color(0x8C000000)
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(1, room * .02),
      );
    }
  }

  /// 一圈圆滑的线：相邻两点的中点连起来，点本身当控制点。
  Path _loop(Offset center, double base, double room, double turn, int count, Float64List values) {
    Offset point(int index) {
      final around = index % (count * 2);
      final step = around < count ? around : count * 2 - 1 - around;
      final angle = turn + (around + .5) * pi / count;
      return center + Offset(cos(angle), sin(angle)) * (base + room * .97 * _length(values, step / (count - 1)));
    }

    final start = (point(0) + point(count * 2 - 1)) / 2;
    final path = Path()..moveTo(start.dx, start.dy);
    for (var index = 0; index < count * 2; index++) {
      final now = point(index);
      final middle = (now + point(index + 1)) / 2;
      path.quadraticBezierTo(now.dx, now.dy, middle.dx, middle.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(SpectrumPainter old) => old.settings != settings || old.colors != colors || old.motion != motion;
}
