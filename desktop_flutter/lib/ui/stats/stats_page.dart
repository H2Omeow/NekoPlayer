import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../diagnostics/crash_log.dart';
import '../../domain/library.dart';
import '../../i18n/tr.dart';
import '../../stats/stats_center.dart';
import '../../stats/stats_data.dart';
import '../../stats/stats_report.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_layout.dart';
import '../widgets/settings_list.dart';
import 'stats_charts.dart';
import 'stats_image.dart';
import 'stats_text.dart';

/// 听歌和看视频的统计。
class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.onOpenSongs, required this.onOpenVideo});

  /// 从排行的第几首起往下放。
  final void Function(List<Track> songs, int index) onOpenSongs;
  final void Function(BuildContext context, StatItem item) onOpenVideo;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  final center = StatsCenter.current;
  StatKind kind = StatKind.music;
  StatSpan span = StatSpan.month;
  int back = 0;
  int first = 0;
  int today = StatDates.of(DateTime.now());
  StatsReport? report;
  StatsOrigin origin = (since: null, songsBefore: 0, videosBefore: 0, recording: true);
  int _token = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    final center = this.center;
    if (center == null) return;
    final token = ++_token;
    today = StatDates.of(DateTime.now());
    try {
      final result = await center.report(kind, span, back, today);
      final from = await center.origin();
      if (!mounted || token != _token) return;
      setState(() {
        report = result.report;
        first = result.first;
        origin = from;
      });
    } catch (error, stack) {
      CrashLog.error('stats', 'report failed', error: error, stack: stack);
    }
  }

  void change(VoidCallback work) {
    setState(work);
    unawaited(load());
  }

  Future<void> record(bool value) async {
    await center?.setEnabled(value);
    await load();
  }

  Future<void> clear() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('清空统计记录？')),
        content: Text(tr('这台电脑上记下的听歌和看视频时长都会删掉，不能恢复。播放历史、收藏和歌单不受影响。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('清空'))),
        ],
      ),
    );
    if (sure != true) return;
    await center?.clear();
    back = 0;
    await load();
  }

  Future<void> share() async {
    final report = this.report;
    if (report == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final style = Theme.of(context).textTheme.bodyMedium;
    try {
      final image = await statsImage(report, today, font: style?.fontFamily, fallback: style?.fontFamilyFallback);
      final location = await getSaveLocation(
        suggestedName: 'nekoplayer-${report.range.from}.png',
        acceptedTypeGroups: [
          XTypeGroup(label: tr('图片'), extensions: const ['png']),
        ],
      );
      if (location == null) return;
      final path = location.path.toLowerCase().endsWith('.png') ? location.path : '${location.path}.png';
      await File(path).writeAsBytes(image);
      messenger.showSnackBar(SnackBar(content: Text(tr('图片已保存：{path}', {'path': path}))));
    } catch (error, stack) {
      CrashLog.error('stats', 'image failed', error: error, stack: stack);
      messenger.showSnackBar(SnackBar(content: Text(tr('图片没有保存成功，换个文件夹再试一次。'))));
    }
  }

  void open(List<StatItem> items, int index) {
    if (kind == StatKind.video) return widget.onOpenVideo(context, items[index]);
    final songs = [for (final item in items) item.playable].nonNulls.toList();
    final wanted = items[index].playable;
    if (wanted != null) widget.onOpenSongs(songs, songs.indexWhere((song) => song.path == wanted.path));
  }

  @override
  Widget build(BuildContext context) => StatsView(
    report: report,
    today: today,
    kind: kind,
    span: span,
    canGoBack: first < (report?.range.from ?? 0),
    origin: origin,
    onKind: (value) => change(() => kind = value),
    onSpan: (value) => change(() {
      span = value;
      back = 0;
    }),
    onShift: (by) => change(() => back = back + by < 0 ? 0 : back + by),
    onOpen: open,
    onRecording: (value) => unawaited(record(value)),
    onClear: () => unawaited(clear()),
    onShare: () => unawaited(share()),
  );
}

class StatsView extends StatelessWidget {
  const StatsView({
    super.key,
    required this.report,
    required this.today,
    required this.kind,
    required this.span,
    required this.canGoBack,
    required this.origin,
    required this.onKind,
    required this.onSpan,
    required this.onShift,
    required this.onOpen,
    required this.onRecording,
    required this.onClear,
    required this.onShare,
  });

  final StatsReport? report;
  final int today;
  final StatKind kind;
  final StatSpan span;
  final bool canGoBack;
  final StatsOrigin origin;
  final ValueChanged<StatKind> onKind;
  final ValueChanged<StatSpan> onSpan;

  /// 1 是往前翻一段，-1 是往后。
  final ValueChanged<int> onShift;
  final void Function(List<StatItem> items, int index) onOpen;
  final ValueChanged<bool> onRecording;
  final VoidCallback onClear;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final report = this.report;
    final music = kind == StatKind.music;
    return PanelPage(
      maxWidth: 1120,
      children: [
        PageHeader(
          title: tr('统计'),
          subtitle: tr('听歌和看视频花了多少时间，只存在这台电脑上。'),
          bottom: NekoSpace.lg,
          actions: [
            if (report != null && !report.empty)
              OutlinedButton.icon(onPressed: onShare, icon: const Icon(Icons.image_outlined, size: 18), label: Text(tr('保存成图片'))),
          ],
        ),
        _filters(context),
        const SizedBox(height: NekoSpace.lg),
        if (report == null)
          const Padding(padding: EdgeInsets.all(NekoSpace.xxl), child: Center(child: CircularProgressIndicator()))
        else if (report.empty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
            child: EmptyState(
              icon: Icons.insert_chart_outlined_rounded,
              title: music ? tr('这段时间没有听歌记录') : tr('这段时间没有看视频记录'),
              description: origin.recording ? tr('放上十几秒就会开始记，过一会儿再来看。') : tr('记录已经关掉了，在下面打开后才会开始记。'),
            ),
          )
        else
          LayoutBuilder(builder: (context, limits) => _Report(report: report, wide: limits.maxWidth >= 760, onOpen: onOpen)),
        const SizedBox(height: NekoSpace.lg),
        SettingsSection(
          title: tr('记录'),
          description: _origin(),
          children: [
            SettingsSwitchTile(
              title: tr('记录听歌和看视频'),
              subtitle: tr('只存在这台电脑上，不会上传'),
              value: origin.recording,
              onChanged: onRecording,
            ),
            SettingsTile(title: tr('清空统计记录'), destructive: true, onTap: onClear),
          ],
        ),
      ],
    );
  }

  String _origin() => [
    if (origin.since case final since?) tr('从 {date} 开始记录。', {'date': statDate(StatDates.of(since), DateFormat.yMMMMd)}),
    if (origin.songsBefore > 0) tr('更早听过的 {count} 首歌没有时间和时长，没有算进来。', {'count': origin.songsBefore}),
    if (origin.videosBefore > 0) tr('更早看过的 {count} 个视频按看到的位置估算。', {'count': origin.videosBefore}),
    tr('暂停和拖动不算时长，倍速按真实时间算。'),
  ].join();

  Widget _filters(BuildContext context) => Wrap(
    spacing: NekoSpace.sm,
    runSpacing: NekoSpace.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final value in StatKind.values)
        ChoiceChip(label: Text(value == StatKind.music ? tr('音乐') : tr('视频')), selected: value == kind, onSelected: (_) => onKind(value)),
      const SizedBox(width: NekoSpace.md),
      for (final value in StatSpan.values)
        ChoiceChip(label: Text(spanLabel(value)), selected: value == span, onSelected: (_) => onSpan(value)),
      if (report != null && span != StatSpan.all)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(tooltip: tr('往前'), onPressed: canGoBack ? () => onShift(1) : null, icon: const Icon(Icons.chevron_left_rounded)),
            Text(rangeLabel(report!.range, today), style: Theme.of(context).textTheme.titleMedium),
            IconButton(
              tooltip: tr('往后'),
              onPressed: report!.range.to < today ? () => onShift(-1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({this.title, required this.child});
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(NekoRadius.card),
    ),
    child: Padding(
      padding: const EdgeInsets.all(NekoSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[Text(title!, style: Theme.of(context).textTheme.titleMedium), const SizedBox(height: NekoSpace.sm)],
          child,
        ],
      ),
    ),
  );
}

class _Report extends StatelessWidget {
  const _Report({required this.report, required this.wide, required this.onOpen});
  final StatsReport report;
  final bool wide;
  final void Function(List<StatItem> items, int index) onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final soft = text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final music = report.kind == StatKind.music;
    final lines = summary(report);
    final total = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(music ? tr('一共听了') : tr('一共看了'), style: soft),
        Text(statTime(report.totals.seconds), style: text.displaySmall?.copyWith(fontWeight: FontWeight.w600)),
        if (changeText(report) case final change?) Text(change, style: soft),
      ],
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(line, style: text.bodyLarge)),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: NekoSpace.lg,
      children: [
        _Panel(
          child: wide
              ? Row(children: [Expanded(child: total), Expanded(child: words)])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: NekoSpace.md, children: [total, words]),
        ),
        _tiles(context),
        _panes(
          _Panel(
            title: switch (report.step) {
              BarStep.day => tr('每天'),
              BarStep.month => tr('每月'),
              BarStep.year => tr('每年'),
            },
            child: BarChart(
              values: [for (final bar in report.bars) bar.seconds],
              tick: (index) => barTick(report, index),
              label: (index) => barLabel(report.bars[index].date, report.step),
              description: tr('时长的柱状图，一共 {time}', {'time': statTime(report.totals.seconds)}),
            ),
          ),
          _Panel(
            title: tr('一天里的什么时候'),
            child: BarChart(
              values: report.hours,
              tick: (index) => index % 6 == 0 ? '$index:00' : '',
              label: hourLabel,
              description: tr('各个钟点的时长，最多的是{time}', {'time': hourLabel(report.peakHour ?? 0)}),
            ),
          ),
        ),
        _panes(_Ranking(report: report, onOpen: onOpen), _sources(context)),
      ],
    );
  }

  /// 宽的时候左右两栏，窄的时候上下排。
  Widget _panes(Widget first, Widget second) => wide
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: NekoSpace.lg,
          children: [Expanded(child: first), Expanded(child: second)],
        )
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: NekoSpace.lg, children: [first, second]);

  Widget _tiles(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final soft = text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final now = report.totals, old = report.previous;
    final music = report.kind == StatKind.music;
    String? gap(int value, int? before) => before == null || before == value ? null : value > before ? '+${value - before}' : '−${before - value}';
    final rate = report.finishRate;
    final tiles = [
      (music ? tr('歌曲') : tr('视频'), '${now.items}', gap(now.items, old?.items)),
      (music ? tr('歌手') : tr('UP 主'), '${now.artists}', gap(now.artists, old?.artists)),
      (music ? tr('听歌的天数') : tr('看视频的天数'), '${now.activeDays}', gap(now.activeDays, old?.activeDays)),
      (tr('最长连续天数'), '${report.streak}', null),
      (music ? tr('听完率') : tr('看完率'), rate == null ? '–' : percent(rate), null),
      (music ? tr('平均每天听') : tr('平均每天看'), statTime(now.seconds ~/ (now.activeDays == 0 ? 1 : now.activeDays)), null),
    ];
    final columns = wide ? 3 : 2;
    return Column(
      spacing: NekoSpace.sm,
      children: [
        for (var start = 0; start < tiles.length; start += columns)
          Row(
            spacing: NekoSpace.sm,
            children: [
              for (final (name, value, change) in tiles.skip(start).take(columns))
                Expanded(
                  child: _Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: soft, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          spacing: NekoSpace.xs,
                          children: [
                            Flexible(child: Text(value, style: text.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis)),
                            if (change != null) Text(change, style: soft),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _sources(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return _Panel(
      title: tr('来源'),
      child: Column(
        spacing: NekoSpace.md,
        children: [
          for (final (:source, :seconds) in report.sources.take(8))
            Column(
              spacing: NekoSpace.xs,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(sourceName(source), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text(
                      '${percent(seconds / report.totals.seconds)} · ${statTime(seconds)}',
                      style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
                ShareBar(seconds / report.totals.seconds),
              ],
            ),
        ],
      ),
    );
  }
}

enum _RankTab { items, artists, albums }

class _Ranking extends StatefulWidget {
  const _Ranking({required this.report, required this.onOpen});
  final StatsReport report;
  final void Function(List<StatItem> items, int index) onOpen;

  @override
  State<_Ranking> createState() => _RankingState();
}

class _RankingState extends State<_Ranking> {
  _RankTab tab = _RankTab.items;
  bool all = false;

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final music = report.kind == StatKind.music;
    final tabs = [_RankTab.items, _RankTab.artists, if (music && report.topAlbums.isNotEmpty) _RankTab.albums];
    final shown = tabs.contains(tab) ? tab : _RankTab.items;
    final rows = switch (shown) {
      _RankTab.items => report.topItems,
      _RankTab.artists => report.topArtists,
      _RankTab.albums => report.topAlbums,
    };
    final playable = [
      for (final row in rows)
        if (row.item case final item? when item.source != 'mv') item,
    ];
    return _Panel(
      title: music ? tr('听得最多') : tr('看得最多'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: NekoSpace.sm,
            children: [
              for (final value in tabs)
                ChoiceChip(
                  label: Text(switch (value) {
                    _RankTab.items => music ? tr('歌曲') : tr('视频'),
                    _RankTab.artists => music ? tr('歌手') : tr('UP 主'),
                    _RankTab.albums => tr('专辑'),
                  }),
                  selected: value == shown,
                  onSelected: (_) => setState(() => tab = value),
                ),
            ],
          ),
          const SizedBox(height: NekoSpace.sm),
          for (final (index, row) in rows.take(all ? rows.length : 5).indexed)
            _row(context, index + 1, row, rows.first.seconds, shown == _RankTab.artists, playable),
          if (shown == _RankTab.albums)
            Text(
              tr('有些歌查不到专辑，没有算进来。'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          if (rows.length > 5)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => setState(() => all = !all), child: Text(all ? tr('收起') : tr('看更多'))),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, int place, StatRank rank, int most, bool round, List<StatItem> playable) {
    final text = Theme.of(context).textTheme;
    final soft = text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final at = rank.item == null ? -1 : playable.indexOf(rank.item!);
    final detail = [
      if (rank.detail.isNotEmpty) rank.detail,
      if (rank.plays > 0) tr('{count} 遍', {'count': rank.plays}),
    ].join(' · ');
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: at < 0 ? null : () => widget.onOpen(playable, at),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
          child: Row(
            children: [
              SizedBox(width: 26, child: Text('$place', style: soft)),
              Artwork(size: 44, url: rank.cover, label: rank.name, radius: round ? 22 : null),
              const SizedBox(width: NekoSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: NekoSpace.xs,
                  children: [
                    Row(
                      spacing: NekoSpace.sm,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(rank.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              Text(detail, style: soft, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                        Text(statTime(rank.seconds), style: text.bodySmall),
                      ],
                    ),
                    ShareBar(rank.seconds / (most == 0 ? 1 : most)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
