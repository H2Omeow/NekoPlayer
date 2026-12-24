import 'package:flutter/material.dart';

import '../../festival/festival_clock.dart';
import '../../festival/festival_zones.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import 'festival_ticker.dart';

/// 如「网络时间 · UTC+8」。
String timeSourceLabel(FestivalClock clock) =>
    '${clock.fromDevice ? tr('本机时间') : tr('网络时间')} · ${FestivalZone.label(clock.offsetOf(clock.zone))}';

Future<void> showTimeSourceDialog(BuildContext context, FestivalClock clock) => showDialog<void>(
  context: context,
  builder: (context) => _TimeSourceDialog(clock: clock),
);

class _TimeSourceDialog extends StatefulWidget {
  const _TimeSourceDialog({required this.clock});
  final FestivalClock clock;

  @override
  State<_TimeSourceDialog> createState() => _TimeSourceDialogState();
}

class _TimeSourceDialogState extends State<_TimeSourceDialog> {
  final chosen = GlobalKey();

  FestivalClock get clock => widget.clock;

  @override
  void initState() {
    super.initState();
    // 之前选的城市可能在很下面
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = chosen.currentContext;
      if (row != null) Scrollable.ensureVisible(row, alignment: .4);
    });
  }

  String two(int value) => '$value'.padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: clock,
      builder: (context, _) => AlertDialog(
        title: Text(tr('倒计时按哪里的时间')),
        contentPadding: const EdgeInsets.only(top: NekoSpace.lg),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: NekoSpace.sm,
                        runSpacing: NekoSpace.sm,
                        children: [
                          for (final (source, label) in [
                            (FestivalSource.network, tr('网络时间')),
                            (FestivalSource.device, tr('本机时间')),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: clock.source == source,
                              onSelected: (_) => clock.choose(source: source),
                            ),
                        ],
                      ),
                    ),
                    FestivalTicker(
                      clock: clock,
                      everySecond: true,
                      builder: (context, _) {
                        final now = clock.local;
                        return SteadyDigits(
                          '${two(now.hour)}:${two(now.minute)}:${two(now.second)}',
                          style: text.titleLarge!.copyWith(color: colors.primary),
                        );
                      },
                    ),
                  ],
                ),
              ),
              if (clock.source == FestivalSource.network && clock.fromDevice)
                Padding(
                  padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.sm, NekoSpace.xl, 0),
                  child: Text(tr('还没连上网络时间，先按本机时间走。'), style: text.bodySmall),
                ),
              const SizedBox(height: NekoSpace.md),
              const Divider(),
              Flexible(
                child: SingleChildScrollView(
                  child: RadioGroup<String>(
                    groupValue: clock.zone,
                    onChanged: (zone) => clock.choose(zone: zone),
                    child: Column(
                      children: [
                        _zone(FestivalZone.auto, tr('自动'), tr('跟随本机；本机时间不准时看网络位置')),
                        _zone(FestivalZone.device, tr('跟随本机'), null),
                        for (final (minutes, cities) in FestivalZone.all) _zone('$minutes', cities, null),
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(),
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl, vertical: NekoSpace.lg),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('完成'))),
        ],
      ),
    );
  }

  Widget _zone(String zone, String title, String? subtitle) => RadioListTile<String>(
    key: zone == clock.zone ? chosen : null,
    value: zone,
    contentPadding: const EdgeInsets.only(left: NekoSpace.lg, right: NekoSpace.xl),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    secondary: Text(
      FestivalZone.label(clock.offsetOf(zone)),
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
