import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_story.dart';
import '../neko_theme.dart';
import 'video_session.dart';

/// 互动视频叠在画面上的东西：选项、倒计时、变量，以及结局时的两个按钮。
class StoryOverlay extends StatelessWidget {
  const StoryOverlay({super.key, required this.session});

  final VideoSession session;

  @override
  Widget build(BuildContext context) {
    final run = session.story!;
    final question = run.node.question;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (run.shownValues.isNotEmpty)
          Positioned(
            top: NekoSpace.md,
            right: NekoSpace.md,
            child: IgnorePointer(
              child: Wrap(
                spacing: NekoSpace.sm,
                children: [for (final item in run.shownValues) _ValueChip(name: item.name, value: item.value)],
              ),
            ),
          ),
        if (session.storyEnded)
          _Ending(session: session)
        else if (session.choosing && question != null)
          question.positioned
              ? _PositionedChoices(session: session, node: run.node)
              : _ChoiceRow(session: session, question: question),
      ],
    );
  }
}

class _ValueChip extends StatelessWidget {
  const _ValueChip({required this.name, required this.value});

  final String name;
  final num value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 5),
    decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(999)),
    child: Text(
      '$name ${value == value.roundToDouble() ? value.round() : value.toStringAsFixed(1)}',
      style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13, color: Colors.white),
    ),
  );
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({required this.session, required this.choice});

  final VideoSession session;
  final StoryChoice choice;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 120, maxWidth: 320, minHeight: 40),
    child: Material(
      color: const Color(0xD91A191B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        side: const BorderSide(color: Color(0x80FFFFFF)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
        onTap: () => unawaited(session.choose(choice)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: 10),
          child: Text(
            choice.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Colors.white),
          ),
        ),
      ),
    ),
  );
}

/// 限时选择的进度条；时间到了由会话去选默认项，这里只管显示。
class _Countdown extends StatelessWidget {
  const _Countdown({required this.milliseconds});

  final int milliseconds;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 1, end: 0),
    duration: Duration(milliseconds: milliseconds),
    builder: (context, value, _) => ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 3,
        backgroundColor: const Color(0x40FFFFFF),
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

/// 没有坐标的选项：画面下方一排，放不下就换行。
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({required this.session, required this.question});

  final VideoSession session;
  final StoryQuestion question;

  @override
  Widget build(BuildContext context) => Positioned(
    left: NekoSpace.lg,
    right: NekoSpace.lg,
    // 让出控制条
    bottom: 76,
    top: NekoSpace.lg,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (question.title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: NekoSpace.md),
                child: Text(
                  question.title,
                  textAlign: TextAlign.center,
                  style: Theme.of(
                    context,
                  ).textTheme.titleMedium?.copyWith(color: Colors.white, shadows: const [Shadow(blurRadius: 6)]),
                ),
              ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: NekoSpace.md,
              runSpacing: NekoSpace.sm,
              children: [for (final choice in session.story!.choices) _ChoiceButton(session: session, choice: choice)],
            ),
            if (question.countdownMs > 0)
              Padding(
                padding: const EdgeInsets.only(top: NekoSpace.md),
                child: SizedBox(width: 240, child: _Countdown(milliseconds: question.countdownMs)),
              ),
          ],
        ),
      ),
    ),
  );
}

/// 带坐标的选项：按画面实际占的那块换算位置（画面四周可能有黑边）。
class _PositionedChoices extends StatelessWidget {
  const _PositionedChoices({required this.session, required this.node});

  final VideoSession session;
  final StoryNode node;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final source = Size(
        node.width > 0 ? node.width.toDouble() : 1920,
        node.height > 0 ? node.height.toDouble() : 1080,
      );
      final fitted = applyBoxFit(BoxFit.contain, source, box.biggest).destination;
      final origin = Offset((box.maxWidth - fitted.width) / 2, (box.maxHeight - fitted.height) / 2);
      return Stack(
        children: [
          for (final choice in session.story!.choices)
            CustomSingleChildLayout(
              delegate: _ChoicePlacement(
                point:
                    origin + Offset(choice.x / source.width * fitted.width, choice.y / source.height * fitted.height),
                align: choice.align,
              ),
              child: _ChoiceButton(session: session, choice: choice),
            ),
          if (node.question!.countdownMs > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 76,
              child: Center(
                child: SizedBox(width: 240, child: _Countdown(milliseconds: node.question!.countdownMs)),
              ),
            ),
        ],
      );
    },
  );
}

/// 按坐标点摆一个按钮，超出画面时往里收。
class _ChoicePlacement extends SingleChildLayoutDelegate {
  const _ChoicePlacement({required this.point, required this.align});

  final Offset point;
  final int align;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final at = switch (align) {
      1 => Offset(point.dx - child.width / 2, point.dy - child.height),
      2 => Offset(point.dx, point.dy - child.height / 2),
      3 => Offset(point.dx - child.width / 2, point.dy),
      4 => Offset(point.dx - child.width, point.dy - child.height / 2),
      _ => Offset(point.dx - child.width / 2, point.dy - child.height / 2),
    };
    double fit(double value, double room) => room <= 0 ? 0 : value.clamp(0, room).toDouble();
    return Offset(fit(at.dx, size.width - child.width), fit(at.dy, size.height - child.height));
  }

  @override
  bool shouldRelayout(_ChoicePlacement old) => old.point != point || old.align != align;
}

class _Ending extends StatelessWidget {
  const _Ending({required this.session});

  final VideoSession session;

  @override
  Widget build(BuildContext context) {
    final white = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      backgroundColor: const Color(0xB31A191B),
      side: const BorderSide(color: Color(0x80FFFFFF)),
    );
    return ColoredBox(
      color: const Color(0x66000000),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('这条剧情到这里就结束了'), style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white)),
            const SizedBox(height: NekoSpace.lg),
            Wrap(
              spacing: NekoSpace.md,
              runSpacing: NekoSpace.sm,
              alignment: WrapAlignment.center,
              children: [
                if (session.story!.canGoBack)
                  OutlinedButton.icon(
                    style: white,
                    onPressed: () => unawaited(session.storyBack()),
                    icon: const Icon(Icons.undo, size: 18),
                    label: Text(tr('回到上一个选择')),
                  ),
                OutlinedButton.icon(
                  style: white,
                  onPressed: () => unawaited(session.storyRestart()),
                  icon: const Icon(Icons.replay, size: 18),
                  label: Text(tr('从头开始')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
