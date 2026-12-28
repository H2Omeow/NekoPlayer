import 'package:flutter/material.dart';

import '../cloud/cit_source.dart';
import '../domain/music_plugin.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import '../search_controller.dart' as online;
import 'neko_theme.dart';
import 'widgets/empty_state.dart';

String pluginSourceLabel(MusicPluginSource source) => source.name.replaceAll('-xm', '');

/// 现在选的来源，点开分三组选。
class MusicSourceButton extends StatelessWidget {
  const MusicSourceButton({
    super.key,
    required this.controller,
    required this.plugins,
    required this.onChanged,
    this.cit,
    this.onManage,
  });
  final online.SearchController controller;
  final List<MusicPluginSource> plugins;
  final VoidCallback onChanged;
  final CitSource? cit;
  final VoidCallback? onManage;

  String get current => controller.pluginSource != null
      ? pluginSourceLabel(controller.pluginSource!)
      : controller.cit
      ? 'Cit · ${CitSource.labelOf(controller.provider)}'
      : controller.provider.label;

  Future<void> _open(BuildContext context) async {
    cit?.refresh();
    Widget panel(BuildContext context) => MusicSourcePanel(
      controller: controller,
      plugins: plugins,
      cit: cit,
      onManage: onManage == null
          ? null
          : () {
              Navigator.pop(context);
              onManage!();
            },
      onPick: (pick) {
        Navigator.pop(context);
        pick();
        onChanged();
      },
    );
    if (MediaQuery.sizeOf(context).width < 600) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (context) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(NekoSpace.lg, 0, NekoSpace.lg, NekoSpace.lg),
          child: panel(context),
        ),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('选择源')),
          scrollable: true,
          content: SizedBox(width: 440, child: panel(context)),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭')))],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(NekoRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: () => _open(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: NekoSpace.sm),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.library_music_outlined, size: 18, color: colors.onSurfaceVariant),
              const SizedBox(width: NekoSpace.sm),
              Text(tr('选择源'), style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
              const SizedBox(width: NekoSpace.sm),
              Flexible(
                child: Text(
                  current,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: NekoSpace.xs),
              Icon(Icons.expand_more_rounded, size: 20, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class MusicSourcePanel extends StatelessWidget {
  const MusicSourcePanel({
    super.key,
    required this.controller,
    required this.plugins,
    required this.onPick,
    this.cit,
    this.onManage,
  });
  final online.SearchController controller;
  final List<MusicPluginSource> plugins;
  final void Function(VoidCallback pick) onPick;
  final CitSource? cit;
  final VoidCallback? onManage;

  bool _selected(MusicProvider provider, {bool cit = false}) =>
      controller.pluginSource == null && controller.cit == cit && controller.provider == provider;

  Widget _group(BuildContext context, String title, String hint, List<Widget> chips) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: NekoSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: text.titleSmall),
              if (hint.isNotEmpty) Text(hint, style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: NekoSpace.sm),
          Wrap(spacing: NekoSpace.sm, runSpacing: NekoSpace.sm, children: chips),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback? pick) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: pick == null ? null : (_) => onPick(pick),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _group(context, tr('官方'), '', [
        for (final provider in const [MusicProvider.netease, MusicProvider.kugou])
          _chip(provider.label, _selected(provider), () => controller.selectProvider(provider)),
      ]),
      _group(context, tr('旧音源'), tr('可能不稳定'), [
        _chip(
          MusicProvider.gatewayBilibili.label,
          _selected(MusicProvider.gatewayBilibili),
          () => controller.selectProvider(MusicProvider.gatewayBilibili),
        ),
        for (final source in plugins)
          _chip(
            pluginSourceLabel(source),
            controller.pluginSource?.id == source.id,
            () => controller.selectPlugin(source),
          ),
        if (onManage != null)
          ActionChip(
            avatar: const Icon(Icons.extension_outlined, size: 18),
            label: Text(tr('音源管理')),
            onPressed: onManage,
          ),
      ]),
      if (cit case final cit?)
        ListenableBuilder(
          listenable: cit,
          builder: (context, _) {
            final closed = cit.access == CitAccess.closed;
            final usage = cit.usage;
            return _group(
              context,
              'Cit',
              closed
                  ? tr('暂未开放')
                  : [
                      tr('赞赏可用'),
                      if (usage != null) tr('最近一分钟 {used} / {limit} 次', {'used': usage.used, 'limit': usage.limit}),
                    ].join(' · '),
              [
                for (final provider in CitSource.searchable)
                  _chip(
                    CitSource.labelOf(provider),
                    _selected(provider, cit: true),
                    closed ? null : () => controller.selectProvider(provider, cit: true),
                  ),
              ],
            );
          },
        ),
    ],
  );
}

/// 选着 Cit 时挂在搜索框下面：全站次数用了多少，超了还要等几秒。
class CitUsageBar extends StatelessWidget {
  const CitUsageBar({super.key, required this.cit});
  final CitSource cit;

  @override
  Widget build(BuildContext context) {
    final usage = cit.usage;
    final wait = cit.waitSeconds;
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    if (usage == null) return const SizedBox.shrink();
    final small = text.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(top: NekoSpace.md),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              wait > 0
                  ? tr('次数用完了，{count} 秒后再试', {'count': wait})
                  : tr('全站最近一分钟取了 {used} / {limit} 次', {'used': usage.used, 'limit': usage.limit}),
              style: wait > 0 ? small?.copyWith(color: colors.error) : small,
            ),
            const SizedBox(height: NekoSpace.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: usage.limit > 0 ? (usage.used / usage.limit).clamp(0, 1).toDouble() : 1,
                minHeight: 4,
                color: wait > 0 ? colors.error : colors.primary,
                backgroundColor: colors.surfaceContainerHighest,
              ),
            ),
            if (cit.note case final note?) ...[
              const SizedBox(height: NekoSpace.sm),
              Text(tr('上一首走的是官方：{reason}', {'reason': note}), style: small),
            ],
          ],
        ),
      ),
    );
  }
}

/// 现在用不了 Cit 时代替搜索结果；能用、还没问到时是 null。
Widget? citNotice(CitSource cit, {VoidCallback? onLogin, VoidCallback? onSponsor}) => switch (cit.access) {
  CitAccess.ok || CitAccess.unknown => null,
  CitAccess.closed => EmptyState(
    icon: Icons.lock_clock_outlined,
    title: tr('Cit 音源暂未开放'),
    description: tr('先用别的来源吧。'),
  ),
  CitAccess.login => EmptyState(
    icon: Icons.person_outline_rounded,
    title: tr('登录后才能用 Cit'),
    description: tr('Cit 音源只给赞赏过的账号用。'),
    action: onLogin == null ? null : FilledButton(onPressed: onLogin, child: Text(tr('去登录'))),
  ),
  CitAccess.sponsor => EmptyState(
    icon: Icons.volunteer_activism_outlined,
    title: tr('赞赏后才能用 Cit'),
    description: tr('这个账号还没有赞赏，或者已经到期。'),
    action: onSponsor == null ? null : FilledButton(onPressed: onSponsor, child: Text(tr('去赞赏'))),
  ),
  CitAccess.down => EmptyState(
    icon: Icons.cloud_off_outlined,
    title: tr('暂时确认不了赞赏'),
    description: tr('服务器连不上，请稍后再试。'),
    action: FilledButton(onPressed: cit.refresh, child: Text(tr('重试'))),
  ),
};
