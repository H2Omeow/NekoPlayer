import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;
import 'package:url_launcher/url_launcher.dart';

import '../../cloud/cloud_files_client.dart';
import '../../cloud/cloud_transfers.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/empty_state.dart';

class CloudTransfersTab extends StatelessWidget {
  const CloudTransfersTab({
    super.key,
    required this.transfers,
    required this.onBorrow,
    required this.onUseCard,
    this.onPlay,
  });
  final CloudTransfers transfers;
  final VoidCallback onBorrow;
  final VoidCallback onUseCard;
  final void Function(String path)? onPlay;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: transfers,
    builder: (context, _) {
      final tasks = transfers.tasks;
      if (tasks.isEmpty) {
        return EmptyState(
          icon: Icons.swap_vert_rounded,
          title: tr('没有传输任务'),
          description: tr('上传和下载的进度都在这里，可以暂停，中断后能接着传。'),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tasks.any((task) => task.phase == TransferPhase.quota)) _quotaBanner(context, tasks),
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: NekoSpace.sm),
              child: _TransferCard(task: task, transfers: transfers, onPlay: onPlay),
            ),
          if (tasks.any((task) => task.phase == TransferPhase.done))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: transfers.clearDone,
                child: Text(tr('清除已完成的记录')),
              ),
            ),
        ],
      );
    },
  );

  Widget _quotaBanner(BuildContext context, List<CloudTransfer> tasks) {
    final colors = Theme.of(context).colorScheme;
    final task = tasks.firstWhere((task) => task.phase == TransferPhase.quota);
    return Container(
      margin: const EdgeInsets.only(bottom: NekoSpace.lg),
      padding: const EdgeInsets.all(NekoSpace.lg),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        border: Border.all(color: colors.error.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(NekoRadius.card),
      ),
      child: Wrap(
        spacing: NekoSpace.md,
        runSpacing: NekoSpace.md,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            task.resetAt > 0
                ? tr('{reason}，{time} 恢复。下载已暂停，不会自动预支。', {
                    'reason': task.error,
                    'time': cloudTimeLabel(task.resetAt),
                  })
                : tr('{reason}。下载已暂停，不会自动预支。', {'reason': task.error}),
            style: TextStyle(color: colors.error),
          ),
          Wrap(
            spacing: NekoSpace.sm,
            children: [
              FilledButton.tonal(onPressed: onBorrow, child: Text(tr('去预支'))),
              FilledButton.tonal(onPressed: onUseCard, child: Text(tr('用重置卡'))),
            ],
          ),
        ],
      ),
    );
  }
}

class _TransferCard extends StatelessWidget {
  const _TransferCard({required this.task, required this.transfers, this.onPlay});
  final CloudTransfer task;
  final CloudTransfers transfers;
  final void Function(String path)? onPlay;

  String _status() {
    final progress = '${formatCloudBytes(task.transferred)} / ${formatCloudBytes(task.size)}';
    return switch (task.phase) {
      TransferPhase.queued => tr('排队中 · {size}', {'size': formatCloudBytes(task.size)}),
      TransferPhase.running =>
        task.speed > 0 ? '$progress · ${formatCloudBytes(task.speed.round())}/s' : progress,
      TransferPhase.paused => tr('已暂停 · {progress}', {'progress': progress}),
      TransferPhase.quota => '${task.error} · $progress',
      TransferPhase.failed => task.error ?? tr('传输失败'),
      TransferPhase.done => task.upload
          ? tr('已上传 · {size}', {'size': formatCloudBytes(task.size)})
          : tr('已下载 · {path}', {'path': task.path}),
    };
  }

  Future<void> _open(BuildContext context, String path) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened =
        await FileSystemEntity.type(path) != FileSystemEntityType.notFound &&
        await launchUrl(Uri.file(path)).catchError((_) => false);
    if (!opened) messenger.showSnackBar(SnackBar(content: Text(tr('打不开，文件可能被移动或删除了'))));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final stopped = task.phase == TransferPhase.failed || task.phase == TransferPhase.quota;
    final downloaded = !task.upload && task.phase == TransferPhase.done;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.sm, NekoSpace.sm, NekoSpace.sm),
        child: Column(
          children: [
            Row(
              children: [
                Icon(
                  task.upload ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: NekoSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyLarge,
                      ),
                      Text(
                        _status(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: stopped ? colors.error : colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (downloaded && onPlay != null && cloudCategoryOf(task.name) == 'audio')
                  IconButton(
                    tooltip: tr('播放'),
                    onPressed: () => onPlay!(task.path),
                    icon: const Icon(Icons.play_arrow_rounded),
                  ),
                if (downloaded) ...[
                  IconButton(
                    tooltip: tr('打开文件'),
                    onPressed: () => _open(context, task.path),
                    icon: const Icon(Icons.open_in_new_rounded),
                  ),
                  IconButton(
                    tooltip: tr('打开所在文件夹'),
                    onPressed: () => _open(context, paths.dirname(task.path)),
                    icon: const Icon(Icons.folder_open_rounded),
                  ),
                ],
                if (task.active)
                  IconButton(
                    tooltip: tr('暂停'),
                    onPressed: () => transfers.pause(task),
                    icon: const Icon(Icons.pause_rounded),
                  )
                else if (task.phase != TransferPhase.done)
                  IconButton(
                    tooltip: task.phase == TransferPhase.failed ? tr('重试') : tr('继续'),
                    onPressed: () => transfers.resume(task),
                    icon: Icon(
                      task.phase == TransferPhase.failed
                          ? Icons.refresh_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                IconButton(
                  tooltip: task.phase == TransferPhase.done ? tr('移除记录') : tr('取消'),
                  onPressed: () => transfers.remove(task),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (task.phase != TransferPhase.done)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, NekoSpace.xs, NekoSpace.sm, NekoSpace.sm),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: task.progress,
                    minHeight: 4,
                    color: stopped ? colors.error : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
