import 'dart:async';

import 'package:flutter/material.dart';

import '../../festival/festival_clock.dart';
import '../../festival/new_year.dart';

/// 每到整秒重画一次的那一小块。页面被盖住、窗口收起来时停下。
class FestivalTicker extends StatefulWidget {
  const FestivalTicker({super.key, required this.clock, required this.builder, this.everySecond = false});

  final FestivalClock clock;

  /// 过了零点以后也每秒重画；不然只在每天零点换一次。
  final bool everySecond;
  final Widget Function(BuildContext context, NewYearMoment? moment) builder;

  @override
  State<FestivalTicker> createState() => _FestivalTickerState();
}

class _FestivalTickerState extends State<FestivalTicker> {
  late final AppLifecycleListener window;
  Timer? timer;
  bool uncovered = true;
  bool windowShown = true;

  @override
  void initState() {
    super.initState();
    window = AppLifecycleListener(
      onShow: () {
        windowShown = true;
        refresh();
      },
      onHide: () {
        windowShown = false;
        timer?.cancel();
      },
    );
    widget.clock.addListener(refresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    uncovered = TickerMode.valuesOf(context).enabled;
    schedule();
  }

  @override
  void didUpdateWidget(FestivalTicker old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(refresh);
      widget.clock.addListener(refresh);
    }
    schedule();
  }

  void refresh() {
    if (!mounted) return;
    setState(() {});
    schedule();
  }

  void schedule() {
    timer?.cancel();
    if (!uncovered || !windowShown) return;
    final local = widget.clock.local;
    final wait = widget.everySecond
        ? Duration(microseconds: Duration.microsecondsPerSecond - local.microsecondsSinceEpoch % Duration.microsecondsPerSecond)
        : NewYear.untilTick(local);
    // 晚几毫秒：定时器可能提前一点点醒，那时还差着一秒没到
    timer = Timer(wait + const Duration(milliseconds: 5), refresh);
  }

  @override
  void dispose() {
    timer?.cancel();
    window.dispose();
    widget.clock.removeListener(refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.clock.moment);
}

/// 每个数字占一样宽的格子，跳动时不左右晃。自己选的字体不一定有等宽数字，所以量一遍。
class SteadyDigits extends StatefulWidget {
  const SteadyDigits(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<SteadyDigits> createState() => _SteadyDigitsState();
}

class _SteadyDigitsState extends State<SteadyDigits> {
  (TextStyle, TextScaler)? measured;
  double cell = 0;

  double widest(TextScaler scaler) {
    final key = (widget.style, scaler);
    if (key != measured) {
      measured = key;
      cell = 0;
      for (var digit = 0; digit < 10; digit++) {
        final painter = TextPainter(
          text: TextSpan(text: '$digit', style: widget.style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        if (painter.width > cell) cell = painter.width;
        painter.dispose();
      }
    }
    return cell;
  }

  @override
  Widget build(BuildContext context) {
    final width = widest(MediaQuery.textScalerOf(context)).ceilToDouble();
    return Semantics(
      label: widget.text,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final letter in widget.text.split(''))
            if (letter.compareTo('0') >= 0 && letter.compareTo('9') <= 0)
              SizedBox(
                width: width,
                child: Text(letter, style: widget.style, textAlign: TextAlign.center, softWrap: false),
              )
            else
              Text(letter, style: widget.style, softWrap: false),
        ],
      ),
    );
  }
}
