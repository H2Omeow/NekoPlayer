import 'dart:async';

import 'package:flutter/material.dart';

import '../../festival/festival_clock.dart';
import '../../festival/midnight_plan.dart';
import '../../festival/new_year.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import 'festival_host.dart';
import 'midnight_song_dialog.dart';

/// 倒计时下面当天的活动：零点前是踩点跨年，之后是看视频、拆红包、抽签。
class FestivalExtras extends StatefulWidget {
  const FestivalExtras({super.key, required this.clock});
  final FestivalClock clock;

  @override
  State<FestivalExtras> createState() => _FestivalExtrasState();
}

class _FestivalExtrasState extends State<FestivalExtras> {
  FestivalHostState? host;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    host = FestivalScope.maybeOf(context);
    host?.homeShown(this, visible: TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    host?.homeShown(this, visible: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = this.host;
    final show = host?.show;
    if (host == null || show == null) return const SizedBox();
    return ListenableBuilder(
      listenable: Listenable.merge([widget.clock, show, host.envelope, host.fortunes]),
      builder: (context, _) {
        final moment = widget.clock.moment;
        final child = moment == null
            ? null
            : moment.arrived
            ? _after(host, moment)
            : _before(host, moment);
        return child == null
            ? const SizedBox()
            : Padding(
                padding: const EdgeInsets.only(top: NekoSpace.md),
                child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: child),
              );
      },
    );
  }

  Widget? _after(FestivalHostState host, NewYearMoment moment) {
    final video = widget.clock.video;
    final drawn = host.fortunes.of(widget.clock.local);
    // 卡片底色是渐变的，默认的描边看不清
    final outlined = OutlinedButton.styleFrom(
      side: BorderSide(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .35)),
    );
    return Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      children: [
        if (video != null)
          FilledButton.icon(
            onPressed: host.watchVideo,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(host.watchLabel(video)),
          ),
        if (host.envelope.isWaiting(moment.year))
          OutlinedButton.icon(
            style: outlined,
            onPressed: () => unawaited(host.openEnvelope(moment.year)),
            icon: const Icon(Icons.redeem_rounded, size: 18),
            label: Text(tr('拆红包')),
          ),
        OutlinedButton.icon(
          style: outlined,
          onPressed: () => unawaited(host.drawFortune()),
          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
          label: Text(drawn == null ? tr('抽一签') : tr('今日歌签：{level}', {'level': drawn.level})),
        ),
      ],
    );
  }

  Widget? _before(FestivalHostState host, NewYearMoment moment) {
    final show = host.show!;
    final plan = show.plan;
    final video = widget.clock.video;
    final start = show.startTime;
    void choose() => unawaited(host.choosePlan());
    final cancel = IconButton(
      tooltip: tr('取消'),
      onPressed: () => show.choose(null),
      icon: const Icon(Icons.close_rounded, size: 18),
    );
    if (plan?.track case final track? when start != null) {
      return _PlanRow(
        leading: Artwork(size: 40, track: track),
        title: track.title,
        subtitle: midnightStartLabel(start, plan!.line),
        link: tr('换一首'),
        onLink: choose,
        onTap: choose,
        trailing: cancel,
      );
    }
    final on = plan != null && plan.video && start != null;
    if (video != null && (on || moment.day == 31)) {
      void toggle(bool value) => show.choose(value ? MidnightPlan(year: moment.year) : null);
      return _PlanRow(
        leading: const Artwork(size: 40, icon: Icons.smart_display_rounded),
        title: tr('零点看{name}', {'name': midnightVideoName(video)}),
        subtitle: on ? midnightStartLabel(start, midnightVideoLine(video)) : null,
        link: tr('换成别的歌'),
        onLink: choose,
        onTap: () => toggle(!on),
        trailing: Switch(value: on, onChanged: toggle),
      );
    }
    return FilledButton.tonalIcon(
      onPressed: choose,
      icon: const Icon(Icons.timer_outlined, size: 18),
      label: Text(tr('踩点跨年')),
    );
  }
}

/// 零点要放的那一首：放什么、几点开始（[subtitle]，没设好就没有），可以换和取消。
class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.link,
    required this.onLink,
    required this.onTap,
    required this.trailing,
  });
  final Widget leading;
  final String title;
  final String? subtitle;
  final String link;
  final VoidCallback onLink;
  final VoidCallback onTap;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: Material(
        color: colors.surface.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(NekoRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(NekoSpace.sm),
            child: LayoutBuilder(
              builder: (context, box) {
                final button = TextButton(
                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md)),
                  onPressed: onLink,
                  child: Text(link),
                );
                final wide = box.maxWidth >= 440;
                return Row(
                  children: [
                    leading,
                    const SizedBox(width: NekoSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                          if (subtitle case final subtitle?) ...[
                            Text(subtitle, style: text.bodySmall),
                            Text(tr('到时候让软件开着就行'), style: text.bodySmall),
                          ],
                          // 往左让出按钮自己的边距，文字和上面对齐
                          if (!wide) Transform.translate(offset: const Offset(-NekoSpace.md, 0), child: button),
                        ],
                      ),
                    ),
                    if (wide) button,
                    const SizedBox(width: NekoSpace.xs),
                    trailing,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
