import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../playback/buffer_speed.dart';
import '../../player_controller.dart';
import '../neko_theme.dart';
import '../settings/settings_page.dart';

/// 缓冲到了什么程度：刚开始的一小会儿不提示，卡久了才建议降低音质或画质。
enum StallStage { none, waiting, long }

/// 连续缓冲多久算 [StallStage.waiting]、[StallStage.long]。
const stallShowAfter = Duration(milliseconds: 400);
const stallSuggestAfter = Duration(seconds: 2);

class StallBuilder extends StatefulWidget {
  const StallBuilder({super.key, required this.stalled, required this.builder});

  final bool stalled;
  final Widget Function(BuildContext context, StallStage stage) builder;

  @override
  State<StallBuilder> createState() => _StallBuilderState();
}

class _StallBuilderState extends State<StallBuilder> {
  StallStage stage = StallStage.none;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    if (widget.stalled) _wait();
  }

  @override
  void didUpdateWidget(StallBuilder old) {
    super.didUpdateWidget(old);
    if (widget.stalled == old.stalled) return;
    timer?.cancel();
    stage = StallStage.none;
    if (widget.stalled) _wait();
  }

  void _wait() {
    timer = Timer(stallShowAfter, () {
      setState(() => stage = StallStage.waiting);
      timer = Timer(stallSuggestAfter - stallShowAfter, () => setState(() => stage = StallStage.long));
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, stage);
}

/// 不知道速度时（专业音效由 FFmpeg 取流）只说正在缓冲。
String bufferingLabel(int? speed) =>
    speed == null ? tr('正在缓冲…') : tr('正在缓冲 {speed}', {'speed': bufferSpeedLabel(speed)});

/// 放歌卡在缓冲时的一行提示；没卡住时显示 [idle]。
class MusicBufferingHint extends StatelessWidget {
  const MusicBufferingHint({super.key, required this.controller, this.idle = const SizedBox.shrink()});

  final PlayerController controller;
  final Widget idle;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.engine.status,
    builder: (context, _) => StallBuilder(
      stalled: controller.engine.playing && controller.engine.buffering,
      builder: (context, stage) {
        if (stage == StallStage.none) return idle;
        final theme = Theme.of(context);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ListenableBuilder(
                listenable: controller.engine,
                builder: (context, _) => Text(
                  bufferingLabel(controller.engine.bufferSpeed),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
            if (stage == StallStage.long && controller.canLowerQuality)
              Padding(
                padding: const EdgeInsets.only(left: NekoSpace.sm),
                child: InkWell(
                  onTap: () => unawaited(_choose(context)),
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xs),
                    child: Text(
                      tr('降低音质'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Future<void> _choose(BuildContext context) async {
    final value = await chooseOption(context, tr('在线播放音质'), qualities, controller.preferredQuality);
    if (value != null) await controller.switchQualityNow(value);
  }
}
