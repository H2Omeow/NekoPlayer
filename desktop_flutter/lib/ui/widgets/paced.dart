import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../player_controller.dart';

/// 进度条和时间一秒更新几次就够了。Windows 上每画一帧都要重画并拷贝整个窗口，
/// 播放内核每秒却报十几二十次进度，全跟着画的话高分辨率下会很卡。
const progressStep = Duration(milliseconds: 250);

/// 该重画了：走够一步，或者显示的秒数变了（跳转也算）。
bool _due(Duration position, Duration shown, Duration step) =>
    (position - shown).abs() >= step || position.inSeconds != shown.inSeconds;

/// 跟着 [source] 走，但按 [step] 的步子；跳转立刻跟上。
class PacedPosition extends ValueNotifier<Duration> {
  PacedPosition(this.source, {this.step = progressStep}) : super(source.value) {
    source.addListener(_follow);
  }

  final ValueListenable<Duration> source;
  final Duration step;
  bool _active = true;

  /// 看不见的时候停下；重新打开时马上对齐。
  set active(bool active) {
    _active = active;
    if (active) value = source.value;
  }

  void _follow() {
    if (_active && _due(source.value, value, step)) value = source.value;
  }

  @override
  void dispose() {
    source.removeListener(_follow);
    super.dispose();
  }
}

/// 缓冲到哪了。每收到一小段数据就报一次，暂停时也不停；这里走够 [step] 才报，
/// 画出来看不出差别，不用为它每秒重画几十次。
class PacedBuffer extends ValueNotifier<Duration> {
  PacedBuffer(this.source, Duration total) : step = _stepFor(total), super(source.value) {
    source.addListener(_follow);
  }

  static Duration _stepFor(Duration total) {
    final part = total ~/ 200;
    return part > progressStep ? part : progressStep;
  }

  final ValueListenable<Duration> source;
  final Duration step;

  void _follow() {
    if (source.value == Duration.zero || (source.value - value).abs() >= step) value = source.value;
  }

  @override
  void dispose() {
    source.removeListener(_follow);
    super.dispose();
  }
}

/// [PacedPosition] 的组件写法，给视频的进度条用。
class PacedBuilder extends StatefulWidget {
  const PacedBuilder({super.key, required this.position, required this.builder});

  final ValueListenable<Duration> position;
  final Widget Function(BuildContext context, Duration position) builder;

  @override
  State<PacedBuilder> createState() => _PacedBuilderState();
}

class _PacedBuilderState extends State<PacedBuilder> {
  late PacedPosition shown = PacedPosition(widget.position);

  @override
  void didUpdateWidget(PacedBuilder old) {
    super.didUpdateWidget(old);
    if (old.position == widget.position) return;
    shown.dispose();
    shown = PacedPosition(widget.position);
  }

  @override
  void dispose() {
    shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder(valueListenable: shown, builder: (context, position, _) => widget.builder(context, position));
}

/// 界面里跟着音乐进度走的那一小块。换歌、暂停、改设置立刻重画，进度按 [step] 的步子重画。
class PlaybackProgress extends StatefulWidget {
  const PlaybackProgress({super.key, required this.controller, required this.builder, this.step = progressStep});

  final PlayerController controller;
  final Duration step;
  final WidgetBuilder builder;

  @override
  State<PlaybackProgress> createState() => _PlaybackProgressState();
}

class _PlaybackProgressState extends State<PlaybackProgress> {
  late Duration shown = widget.controller.position;

  @override
  void initState() {
    super.initState();
    _listen(widget.controller);
  }

  @override
  void didUpdateWidget(PlaybackProgress old) {
    super.didUpdateWidget(old);
    shown = widget.controller.position;
    if (old.controller == widget.controller) return;
    _forget(old.controller);
    _listen(widget.controller);
  }

  void _listen(PlayerController controller) {
    controller.addListener(_refresh);
    controller.engine.status.addListener(_refresh);
    controller.engine.addListener(_moved);
  }

  void _forget(PlayerController controller) {
    controller.removeListener(_refresh);
    controller.engine.status.removeListener(_refresh);
    controller.engine.removeListener(_moved);
  }

  void _refresh() => setState(() => shown = widget.controller.position);

  void _moved() {
    if (_due(widget.controller.position, shown, widget.step)) _refresh();
  }

  @override
  void dispose() {
    _forget(widget.controller);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
