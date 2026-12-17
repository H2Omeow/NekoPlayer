import 'package:flutter/material.dart';

import '../../cloud/cloud_files_client.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/settings_list.dart';
import 'meme_text.dart';

/// 已用 / 上限 + 进度条。
class CloudMeterBar extends StatelessWidget {
  const CloudMeterBar({super.key, required this.label, required this.meter, this.note = ''});
  final String label;
  final CloudMeter meter;
  final String note;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final full = meter.limit > 0 && meter.used >= meter.limit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: text.bodyMedium)),
            MemeText(
              '${formatCloudBytes(meter.used)} / ${meter.limit > 0 ? formatCloudLimit(meter.limit) : tr('不限')}',
              style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: meter.limit > 0 ? (meter.used / meter.limit).clamp(0.0, 1.0) : 0,
            minHeight: 6,
            color: full ? colors.error : null,
          ),
        ),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(note, style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
        ],
      ],
    );
  }
}

String _resetNote(CloudMeter meter) => meter.resetAt > 0
    ? tr('{time} 恢复', {'time': cloudTimeLabel(meter.resetAt)})
    : tr('开始下载后计时');

class CloudQuotaTab extends StatelessWidget {
  const CloudQuotaTab({
    super.key,
    required this.state,
    required this.busy,
    required this.onBorrow,
    required this.onUseCard,
    required this.onCheckIn,
    required this.onSponsor,
  });

  final CloudState state;
  final bool busy;
  final VoidCallback onBorrow;
  final ValueChanged<String> onUseCard;
  final VoidCallback onCheckIn;
  final VoidCallback onSponsor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final tier = state.tier;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(NekoSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr(tier.label), style: text.titleLarge),
                          Text(
                            tier.free
                                ? tr('现在还能下载 {size}', {'size': formatCloudBytes(state.available)})
                                : tr('现在还能下载 {size} · {date} 到期', {
                                    'size': formatCloudBytes(state.available),
                                    'date': cloudDateLabel(tier.expiresAt),
                                  }),
                            style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      onPressed: onSponsor,
                      child: Text(tier.free ? tr('提升额度') : tr('续期')),
                    ),
                  ],
                ),
                if (state.sitePaused) ...[
                  const SizedBox(height: NekoSpace.md),
                  Text(
                    tr('本站这个月的流量已用完，免费用户下月恢复。'),
                    style: text.bodyMedium?.copyWith(color: colors.error),
                  ),
                ],
                const SizedBox(height: NekoSpace.lg),
                CloudMeterBar(
                  label: tr('5 小时下载额度'),
                  meter: state.five,
                  note: _resetNote(state.five),
                ),
                if (state.extra.limit > 0) ...[
                  const SizedBox(height: NekoSpace.md),
                  CloudMeterBar(
                    label: tr('预支的额度'),
                    meter: state.extra,
                    note: tr('没用完的部分会在 5 小时额度恢复时清空'),
                  ),
                ],
                const SizedBox(height: NekoSpace.md),
                CloudMeterBar(
                  label: tr('每周下载额度'),
                  meter: state.week,
                  note: _resetNote(state.week),
                ),
                const SizedBox(height: NekoSpace.md),
                CloudMeterBar(
                  label: tr('存储空间'),
                  meter: state.storage,
                  note: state.fileLimit > 0
                      ? tr('{count} / {limit} 个文件', {'count': state.files, 'limit': state.fileLimit})
                      : tr('{count} 个文件，数量不限', {'count': state.files}),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: NekoSpace.xl),
        SettingsSection(
          title: tr('额度不够时'),
          children: [
            _row(
              context,
              icon: Icons.fast_forward_outlined,
              title: tr('预支 5 小时额度'),
              subtitle: state.borrowMax > 0
                  ? tr('从每周额度里提前拿，最多还能预支 {count} 份', {'count': state.borrowMax})
                  : tr('本周额度不够预支了'),
              action: FilledButton.tonal(
                onPressed: busy || state.borrowMax < 1 ? null : onBorrow,
                child: Text(tr('预支')),
              ),
            ),
            _row(
              context,
              icon: Icons.bolt_outlined,
              title: tr('5 小时重置卡 × {count}', {'count': state.fiveCards}),
              subtitle: tr('立刻恢复全部 5 小时额度，可以攒着用'),
              action: FilledButton.tonal(
                onPressed: busy || state.fiveCards < 1 ? null : () => onUseCard('five'),
                child: Text(tr('使用')),
              ),
            ),
            _row(
              context,
              icon: Icons.calendar_view_week_outlined,
              title: tr('每周重置卡 × {count}', {'count': state.weekCards}),
              subtitle: tr('立刻恢复全部每周额度，最多留 1 张'),
              action: FilledButton.tonal(
                onPressed: busy || state.weekCards < 1 ? null : () => onUseCard('week'),
                child: Text(tr('使用')),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: tr('每日任务'),
          description: tr('两项都完成送 1 张 5 小时重置卡，累计 {need} 天再送 1 张每周重置卡。', {
            'need': state.taskNeed,
          }),
          children: [
            _row(
              context,
              icon: state.checkedIn ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              title: tr('签到'),
              subtitle: tr('已累计 {days} / {need} 天', {
                'days': state.taskDays,
                'need': state.taskNeed,
              }),
              action: FilledButton.tonal(
                onPressed: busy || state.checkedIn ? null : onCheckIn,
                child: Text(state.checkedIn ? tr('已签到') : tr('签到')),
              ),
            ),
            _row(
              context,
              icon: state.transferred ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              title: tr('上传或下载 1 个文件'),
              subtitle: state.transferred ? tr('今天已完成') : tr('今天还没完成'),
            ),
          ],
        ),
        Text(
          tr('上传不占下载额度。自己下载或打开网页链接下载，用下载者的额度；直接文件链接用分享者的额度。免费用户超过 180 天没登录会清理上传的文件，清理前 7 天会在消息里提醒，歌单、收藏和播放记录不受影响。'),
          style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant, height: 1.6),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) => SettingsTile(
    icon: icon,
    title: title,
    subtitle: subtitle,
    trailing: action ?? const SizedBox.shrink(),
  );
}

/// 选预支几份，并写清楚代价。确认时返回份数。
class CloudBorrowDialog extends StatefulWidget {
  const CloudBorrowDialog({super.key, required this.state});
  final CloudState state;

  @override
  State<CloudBorrowDialog> createState() => _CloudBorrowDialogState();
}

class _CloudBorrowDialogState extends State<CloudBorrowDialog> {
  int count = 1;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final text = Theme.of(context).textTheme;
    final now = DateTime.now().millisecondsSinceEpoch;
    const hour = 3600000;
    final five = (state.five.resetAt > 0 ? state.five.resetAt : now + 5 * hour) +
        count * state.borrowHours * hour;
    final week = (state.week.resetAt > 0 ? state.week.resetAt : now + 168 * hour) +
        count * state.borrowDays * 24 * hour;
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.bodyMedium)),
          Text(value, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
    return AlertDialog(
      title: Text(tr('预支 5 小时额度')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.filledTonal(
                  tooltip: tr('减少'),
                  onPressed: count > 1 ? () => setState(() => count--) : null,
                  icon: const Icon(Icons.remove_rounded),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl),
                  child: Text(tr('{count} 份', {'count': count}), style: text.headlineSmall),
                ),
                IconButton.filledTonal(
                  tooltip: tr('增加'),
                  onPressed: count < state.borrowMax ? () => setState(() => count++) : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
            const SizedBox(height: NekoSpace.lg),
            line(tr('马上多出'), formatCloudLimit(count * state.borrowBytes)),
            line(tr('每周额度扣掉'), formatCloudLimit(count * state.borrowBytes)),
            line(tr('5 小时额度推迟到'), cloudTimeLabel(five)),
            line(tr('每周额度推迟到'), cloudTimeLabel(week)),
            const SizedBox(height: NekoSpace.sm),
            Text(
              tr('每份让 5 小时额度晚 {hours} 小时恢复、每周额度晚 {days} 天恢复。预支后不能撤销。', {
                'hours': state.borrowHours,
                'days': state.borrowDays,
              }),
              style: text.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(onPressed: () => Navigator.pop(context, count), child: Text(tr('确认预支'))),
      ],
    );
  }
}
