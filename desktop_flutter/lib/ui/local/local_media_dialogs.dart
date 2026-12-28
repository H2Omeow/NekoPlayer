import 'package:flutter/material.dart';

import '../../cloud/cloud_files_client.dart' show formatCloudBytes;
import '../../domain/library.dart';
import '../../domain/local_media.dart';
import '../../i18n/tr.dart';
import '../../local/local_library.dart';
import '../neko_theme.dart';

/// 几分几秒，超过一小时才写小时。
String mediaClock(Duration duration) {
  String two(int value) => '$value'.padLeft(2, '0');
  final rest = '${two(duration.inMinutes % 60)}:${two(duration.inSeconds % 60)}';
  return duration.inHours > 0 ? '${duration.inHours}:$rest' : rest;
}

/// 一行写完的文件信息：格式、音质、时长、大小。
String mediaSummary(LocalMedia media) => [
  media.format,
  media.quality,
  if (media.duration > Duration.zero) mediaClock(media.duration),
  if (media.size > 0) formatCloudBytes(media.size),
].where((part) => part.isNotEmpty).join(' · ');

/// 文件信息。[path] 是这台电脑上的位置，没有文件时不写。
Future<void> showMediaInfo(BuildContext context, Track track, {String? path}) {
  final media = track.local ?? LocalMedia(name: path?.split(RegExp(r'[/\\]')).last ?? '');
  final rows = [
    (tr('文件名'), media.name),
    (tr('歌手'), track.artist),
    (tr('专辑'), media.album),
    (tr('音质'), media.quality),
    (tr('格式'), media.format),
    (tr('时长'), media.duration > Duration.zero ? mediaClock(media.duration) : ''),
    (tr('大小'), media.size > 0 ? formatCloudBytes(media.size) : ''),
    (tr('位置'), path ?? tr('不在这台电脑上')),
    (tr('云存储'), media.cloudId.isEmpty ? tr('没有上传') : tr('已上传')),
  ];
  return showDialog<void>(
    context: context,
    builder: (context) {
      final text = Theme.of(context).textTheme;
      return AlertDialog(
        title: Text(tr('文件信息')),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (label, value) in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: NekoSpace.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 96,
                          child: Text(
                            label,
                            style: text.bodyMedium?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: NekoSpace.sm),
                        Expanded(
                          child: Text(value.isEmpty ? tr('未知') : value, style: text.bodyMedium),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
        ],
      );
    },
  );
}

/// 找不到的歌怎么找回来。
enum MissingChoice { folder, wholeDisk, rescan, cloud }

/// 歌单里有歌不在这台电脑上：问要不要扫描。返回 null 是以后再说。
Future<MissingChoice?> askAboutMissing(
  BuildContext context, {
  required List<Track> tracks,
  required bool scannedBefore,
}) {
  final cloud = tracks.where((track) => track.local!.cloudId.isNotEmpty).length;
  return showDialog<MissingChoice>(
    context: context,
    builder: (context) {
      void choose(MissingChoice choice) => Navigator.pop(context, choice);
      final text = Theme.of(context).textTheme;
      return AlertDialog(
        title: Text(tr('有 {count} 首本地歌曲不在这台电脑上', {'count': tracks.length})),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('你的歌单里有别的设备上的本地歌曲。要扫描这台电脑，找找有没有同样的文件吗？')),
              const SizedBox(height: NekoSpace.sm),
              Text(tr('按文件内容核对，改过名字也认得出。找不到的歌播放时会跳过。'), style: text.bodySmall),
              const SizedBox(height: NekoSpace.md),
              for (final track in tracks.take(5))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    [track.title, track.artist].where((part) => part.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium,
                  ),
                ),
              if (tracks.length > 5) Text(tr('等 {count} 首', {'count': tracks.length}), style: text.bodySmall),
              if (cloud > 0) ...[
                const SizedBox(height: NekoSpace.md),
                OutlinedButton.icon(
                  onPressed: () => choose(MissingChoice.cloud),
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: Text(tr('从云存储下载其中 {count} 首', {'count': cloud})),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('以后再说'))),
          if (scannedBefore) ...[
            TextButton(onPressed: () => choose(MissingChoice.folder), child: Text(tr('选择文件夹'))),
            FilledButton(onPressed: () => choose(MissingChoice.rescan), child: Text(tr('重新扫描'))),
          ] else ...[
            TextButton(onPressed: () => choose(MissingChoice.wholeDisk), child: Text(tr('全盘扫描'))),
            FilledButton(onPressed: () => choose(MissingChoice.folder), child: Text(tr('选择文件夹'))),
          ],
        ],
      );
    },
  );
}

/// 管理扫描哪些地方。
Future<void> showScanSources(BuildContext context, LocalLibrary library) => showDialog<void>(
  context: context,
  builder: (context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) => AlertDialog(
      title: Text(tr('扫描位置')),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('去掉以后，里面的文件会从本地媒体里拿掉，歌单里的也要重新扫描才能放。文件本身不会动。'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: NekoSpace.sm),
            if (!library.hasSources) Text(tr('还没有选过扫描位置。')),
            if (library.wholeDisk)
              _Source(
                icon: Icons.storage_rounded,
                label: tr('全盘'),
                onRemove: library.scanning ? null : library.removeWholeDisk,
              ),
            for (final folder in library.folders)
              _Source(
                icon: Icons.folder_rounded,
                label: folder,
                onRemove: library.scanning ? null : () => library.removeFolder(folder),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
      ],
    ),
  ),
);

class _Source extends StatelessWidget {
  const _Source({required this.icon, required this.label, required this.onRemove});
  final IconData icon;
  final String label;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
    trailing: IconButton(
      tooltip: tr('去掉'),
      onPressed: onRemove,
      icon: const Icon(Icons.close_rounded, size: 20),
    ),
  );
}
