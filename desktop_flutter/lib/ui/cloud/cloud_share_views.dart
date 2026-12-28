import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../cloud/cloud_files_client.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/empty_state.dart';

typedef CloudShareChoice = ({bool direct, int days, int maxDownloads});

/// 选链接种类、有效期和下载次数。
class CloudShareDialog extends StatefulWidget {
  const CloudShareDialog({super.key, required this.file});
  final CloudFile file;

  @override
  State<CloudShareDialog> createState() => _CloudShareDialogState();
}

class _CloudShareDialogState extends State<CloudShareDialog> {
  bool direct = false;
  int days = 7;
  int maxDownloads = 0;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget label(String value) => Padding(
      padding: const EdgeInsets.only(top: NekoSpace.lg, bottom: NekoSpace.sm),
      child: Text(value, style: text.labelLarge),
    );
    return AlertDialog(
      title: Text(tr('分享文件')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.file.name} · ${formatCloudBytes(widget.file.size)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium,
              ),
              const SizedBox(height: NekoSpace.md),
              _ModeTile(
                selected: !direct,
                icon: Icons.web_rounded,
                title: tr('网页链接'),
                subtitle: tr('对方打开网页，登录后点下载，用对方自己的下载额度。'),
                onTap: () => setState(() => direct = false),
              ),
              const SizedBox(height: NekoSpace.sm),
              _ModeTile(
                selected: direct,
                icon: Icons.link_rounded,
                title: tr('直接文件链接'),
                subtitle: tr('点开就下载，不用登录，也能放进下载工具。每次下载扣你的额度，额度不够时对方下不了。'),
                onTap: () => setState(() => direct = true),
              ),
              label(tr('有效期')),
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                children: [
                  for (final value in const [1, 7, 30, 0])
                    ChoiceChip(
                      label: Text(value == 0 ? tr('永不') : tr('{days} 天', {'days': value})),
                      selected: days == value,
                      onSelected: (_) => setState(() => days = value),
                    ),
                ],
              ),
              label(tr('下载次数')),
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                children: [
                  for (final value in const [0, 1, 5, 20, 100])
                    ChoiceChip(
                      label: Text(value == 0 ? tr('不限') : tr('{count} 次', {'count': value})),
                      selected: maxDownloads == value,
                      onSelected: (_) => setState(() => maxDownloads = value),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(
          onPressed: () => Navigator.pop<CloudShareChoice>(context, (
            direct: direct,
            days: days,
            maxDownloads: maxDownloads,
          )),
          child: Text(tr('生成链接')),
        ),
      ],
    );
  }
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.primaryContainer : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(NekoRadius.card),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: selected ? const Icon(Icons.check_rounded) : null,
          onTap: onTap,
        ),
      ),
    );
  }
}

/// 我发出去的、还有效的分享。
class CloudSharesTab extends StatelessWidget {
  const CloudSharesTab({
    super.key,
    required this.shares,
    required this.onRevoke,
    this.onSend,
  });

  /// 还没加载完时为空。
  final List<CloudShare>? shares;
  final ValueChanged<CloudShare> onRevoke;
  final ValueChanged<CloudShare>? onSend;

  @override
  Widget build(BuildContext context) {
    final rows = shares;
    if (rows == null) {
      return const Padding(
        padding: EdgeInsets.all(NekoSpace.xl),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (rows.isEmpty) {
      return EmptyState(
        icon: Icons.link_off_rounded,
        title: tr('没有有效的分享'),
        description: tr('在「文件」里点分享，生成的链接会列在这里，随时可以取消。'),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final share in rows)
            ListTile(
              contentPadding: const EdgeInsetsDirectional.only(
                start: NekoSpace.lg,
                end: NekoSpace.sm,
              ),
              leading: Icon(share.direct ? Icons.link_rounded : Icons.web_rounded),
              title: Text(share.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  share.direct ? tr('直接文件链接') : tr('网页链接'),
                  share.maxDownloads > 0
                      ? tr('已下载 {count} / {limit} 次', {
                          'count': share.downloads,
                          'limit': share.maxDownloads,
                        })
                      : tr('已下载 {count} 次', {'count': share.downloads}),
                  share.expiresAt == 0 ? tr('永不过期') : tr('{date} 到期', {'date': cloudDateLabel(share.expiresAt)}),
                ].join(' · '),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onSend != null)
                    IconButton(
                      tooltip: tr('发送给好友'),
                      onPressed: () => onSend!(share),
                      icon: const Icon(Icons.send_outlined),
                    ),
                  IconButton(
                    tooltip: tr('复制链接'),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await Clipboard.setData(ClipboardData(text: share.url));
                      messenger.showSnackBar(SnackBar(content: Text(tr('链接已复制'))));
                    },
                    icon: const Icon(Icons.copy_rounded),
                  ),
                  IconButton(
                    tooltip: tr('取消分享'),
                    onPressed: () => onRevoke(share),
                    icon: const Icon(Icons.link_off_rounded),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
