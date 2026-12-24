import 'package:flutter/material.dart';

import '../../festival/festival_clock.dart';
import '../../festival/new_year.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import 'festival_extras.dart';
import 'festival_ticker.dart';
import 'lantern.dart';
import 'time_source_dialog.dart';

/// 主页上的跨年倒计时，点开可以选时间来源和时区；下面是当天的活动。
class CountdownCard extends StatelessWidget {
  const CountdownCard({super.key, required this.clock});

  final FestivalClock clock;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 720;
    final gap = compact ? NekoSpace.lg : NekoSpace.xl;
    return RepaintBoundary(
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(NekoRadius.artwork),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [colors.surfaceContainerLow, colors.primaryContainer]),
          ),
          child: InkWell(
            onTap: () => showTimeSourceDialog(context, clock),
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  right: gap,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: NekoSpace.md,
                    children: [
                      Lantern(size: compact ? 20 : 26, cord: compact ? 10 : 16),
                      if (!compact) const Lantern(size: 34, cord: 30),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(gap),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(right: compact ? 40 : 100),
                        child: RepaintBoundary(child: FestivalTicker(clock: clock, builder: _numbers)),
                      ),
                      if (compact) ...[
                        FestivalExtras(clock: clock),
                        const SizedBox(height: NekoSpace.sm),
                        _SourceLabel(clock: clock),
                      ] else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(child: FestivalExtras(clock: clock)),
                            const SizedBox(width: NekoSpace.lg),
                            _SourceLabel(clock: clock),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _numbers(BuildContext context, NewYearMoment? moment) {
    if (moment == null) return const SizedBox();
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final digits = text.displaySmall!.copyWith(
      fontSize: moment.lastMinute ? 56 : 40,
      height: 1.15,
      color: colors.primary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!moment.arrived) Text(moment.title, style: text.titleMedium),
        // 高度固定：最后一分钟数字变大时，下面的内容不会跟着跳
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(68),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: moment.arrived
                ? Text(moment.title, style: digits.copyWith(fontSize: 34))
                : SteadyDigits(
                    moment.lastMinute
                        ? '${moment.secondsLeft}'
                        : moment.days > 0
                        ? tr('{count} 天 {time}', {'count': moment.days, 'time': moment.clock})
                        : moment.clock,
                    style: digits,
                  ),
          ),
        ),
        Text(moment.line, style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
      ],
    );
  }
}

/// 倒计时现在按哪个时间走。
class _SourceLabel extends StatelessWidget {
  const _SourceLabel({required this.clock});
  final FestivalClock clock;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: clock,
    builder: (context, _) {
      final color = Theme.of(context).colorScheme.onSurfaceVariant;
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: NekoSpace.xs,
        children: [
          Icon(Icons.schedule_rounded, size: 14, color: color),
          Text(timeSourceLabel(clock), style: Theme.of(context).textTheme.bodySmall),
        ],
      );
    },
  );
}
