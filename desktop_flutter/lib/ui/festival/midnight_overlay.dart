import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../festival/festival_clock.dart';
import '../../festival/new_year.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../video/video_fullscreen.dart';
import 'festival_ticker.dart';

const _night = Color(0xEB140808);
const _gold = Color(0xFFFFC24B);
const _paper = Color(0xFFFBEDE6);

/// 最后十秒和零点那一刻，盖在整个窗口上。点空白处、按 Esc 随时关掉，没人动就自己收起。
class MidnightOverlay extends StatefulWidget {
  const MidnightOverlay({
    super.key,
    required this.clock,
    required this.onClose,
    this.watchLabel,
    this.onWatch,
    this.overVideo = false,
    this.picture,
    this.fireworks = true,
  });

  final FestivalClock clock;
  final VoidCallback onClose;

  /// 零点以后的按钮；没有推荐的视频就不出现。
  final String? watchLabel;
  final VoidCallback? onWatch;

  /// 正在放踩点的视频：背景透明，点按都留给下面的视频。
  final bool overVideo;

  /// 视频画面在窗口里的位置，数字和祝福都画在它里面；找不到时用整个窗口。
  final Rect? Function()? picture;
  final bool fireworks;

  @override
  State<MidnightOverlay> createState() => _MidnightOverlayState();
}

class _MidnightOverlayState extends State<MidnightOverlay> {
  /// 零点以后停留多久。
  static const _stay = Duration(seconds: 15);
  static const _stayOverVideo = Duration(seconds: 8);

  Timer? leaving;

  /// 量过才画，免得先在别处闪一下。
  bool measured = false;
  Rect? picture;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(onKey);
    videoFullscreen.addListener(measure);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(onKey);
    videoFullscreen.removeListener(measure);
    leaving?.cancel();
    super.dispose();
  }

  /// 画面会跟着窗口大小、滚动和全屏挪动，等这一帧排好再量。
  void measure() {
    if (!widget.overVideo) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = widget.picture?.call();
      if (measured && now == picture) return;
      setState(() {
        measured = true;
        picture = now;
      });
    });
  }

  // 不拿键盘焦点，只认 Esc，别的键照常给下面的页面
  KeyEventResult onKey(KeyEvent event) {
    if (widget.overVideo || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (event is KeyDownEvent) widget.onClose();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final content = RepaintBoundary(
      child: FestivalTicker(clock: widget.clock, builder: (context, moment) => scene(context, moment)),
    );
    return widget.overVideo
        ? IgnorePointer(child: content)
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onClose,
            child: ColoredBox(color: _night, child: content),
          );
  }

  Widget scene(BuildContext context, NewYearMoment? moment) {
    if (moment == null) return const SizedBox();
    if (moment.arrived) {
      leaving ??= Timer(widget.overVideo ? _stayOverVideo : _stay, widget.onClose);
    }
    final window = MediaQuery.sizeOf(context);
    if (!widget.overVideo) return show(context, moment, window);
    measure();
    if (!measured) return const SizedBox();
    final area = picture ?? Offset.zero & window;
    return Stack(
      children: [
        Positioned.fromRect(
          rect: area,
          child: ClipRect(child: show(context, moment, area.size)),
        ),
      ],
    );
  }

  Widget show(BuildContext context, NewYearMoment moment, Size size) {
    final over = widget.overVideo;
    final shadows = over ? const [Shadow(blurRadius: 12, color: Colors.black87)] : null;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (moment.arrived && widget.fireworks) const Fireworks(),
          Center(
            child: Padding(
              padding: EdgeInsets.all(over ? NekoSpace.sm : NekoSpace.xl),
              child: moment.arrived
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FittedBox(
                          child: Text(
                            tr('{year}，新年快乐', {'year': moment.year}),
                            style: Theme.of(context).textTheme.displayMedium?.copyWith(
                              fontSize: over
                                  ? (size.height * .13).clamp(26, 96)
                                  : (size.shortestSide * .07).clamp(46, 96),
                              color: _gold,
                              fontWeight: FontWeight.w700,
                              shadows: shadows,
                            ),
                          ),
                        ),
                        if (widget.watchLabel case final label? when !over) ...[
                          const SizedBox(height: NekoSpace.xxl),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _night.withValues(alpha: 1)),
                            onPressed: widget.onWatch,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(label),
                          ),
                        ],
                      ],
                    )
                  : FittedBox(
                      child: Text(
                        '${moment.secondsLeft}',
                        style: TextStyle(
                          fontSize: over ? (size.height * .45).clamp(72, 320) : 320,
                          height: 1.1,
                          color: over ? _paper : _gold,
                          fontWeight: FontWeight.w700,
                          shadows: shadows,
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 放一次就完的烟花。
class Fireworks extends StatefulWidget {
  const Fireworks({super.key});

  static const length = Duration(milliseconds: 7000);

  @override
  State<Fireworks> createState() => _FireworksState();
}

class _FireworksState extends State<Fireworks> with SingleTickerProviderStateMixin {
  late final run = AnimationController(vsync: this, duration: Fireworks.length)..forward();

  @override
  void dispose() {
    run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(child: CustomPaint(painter: FireworksPainter(run))),
  );
}

/// 每朵 16 个火花、一共 5 朵；只画短线，不用模糊，大窗口里也不吃力。
class FireworksPainter extends CustomPainter {
  FireworksPainter(this.run) : super(repaint: run);
  final Animation<double> run;

  static const sparks = 16;
  static const _life = 2.4;
  static const List<({double at, double x, double y, double reach, Color color})> bursts = [
    (at: 0, x: .5, y: .28, reach: .30, color: Color(0xFFFFC24B)),
    (at: 1.1, x: .22, y: .34, reach: .24, color: Color(0xFFFF6B57)),
    (at: 1.9, x: .78, y: .30, reach: .26, color: Color(0xFFFFE2B0)),
    (at: 3.1, x: .36, y: .22, reach: .22, color: Color(0xFFFF8A73)),
    (at: 4.4, x: .64, y: .26, reach: .32, color: Color(0xFFFFC24B)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final now = run.value * Fireworks.length.inMilliseconds / 1000;
    final unit = size.shortestSide;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final (index, burst) in bursts.indexed) {
      final age = (now - burst.at) / _life;
      if (age <= 0 || age >= 1) continue;
      final center = Offset(burst.x * size.width, burst.y * size.height);
      paint
        ..color = burst.color.withValues(alpha: math.min(1, (1 - age) * 1.6))
        ..strokeWidth = math.max(2, unit * .005 * (1 - age * .5));
      for (var spark = 0; spark < sparks; spark++) {
        final angle = (spark + index * .37) * 2 * math.pi / sparks;
        // 长短错开，不然像个轮子
        final reach = burst.reach * unit * (spark.isEven ? 1 : .72);
        Offset at(double age) =>
            center +
            Offset(math.cos(angle), math.sin(angle)) * reach * (1 - math.pow(1 - age, 3).toDouble()) +
            Offset(0, unit * .16 * age * age);
        canvas.drawLine(at(math.max(0, age - .05)), at(age), paint);
      }
    }
  }

  @override
  bool shouldRepaint(FireworksPainter old) => old.run != run;
}
