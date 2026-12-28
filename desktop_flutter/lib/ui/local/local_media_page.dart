import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart' hide RepeatMode;

import '../../i18n/tr.dart';
import '../../local/local_library.dart';
import '../../playback/playback_engine.dart';
import '../../player_controller.dart';
import '../library/library_actions.dart';
import '../neko_theme.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_layout.dart';
import '../widgets/settings_list.dart';
import 'local_media_dialogs.dart';

/// 这台电脑上的音乐和视频。
class LocalMediaPage extends StatefulWidget {
  const LocalMediaPage({
    super.key,
    required this.library,
    required this.actions,
    required this.onAddFolder,
    required this.onScanDisk,
    required this.onRescan,
    required this.onImport,
  });

  final LocalLibrary library;
  final LibraryActions actions;
  final VoidCallback onAddFolder;
  final VoidCallback onScanDisk;
  final VoidCallback onRescan;
  final VoidCallback onImport;

  @override
  State<LocalMediaPage> createState() => _LocalMediaPageState();
}

class _LocalMediaPageState extends State<LocalMediaPage> {
  bool video = false;
  String query = '';

  LocalLibrary get library => widget.library;
  PlayerController get player => widget.actions.player;

  List<LocalFile> get shown {
    final files = video ? library.videos : library.music;
    final wanted = query.trim().toLowerCase();
    if (wanted.isEmpty) return files;
    return [
      for (final file in files)
        if ('${file.media.title} ${file.media.artist} ${file.media.album} ${file.media.name}'
            .toLowerCase()
            .contains(wanted))
          file,
    ];
  }

  void play(List<LocalFile> files, int index, {bool skip = false}) =>
      unawaited(player.play(files.map(library.trackOf).toList(), index, skip: skip));

  void playAll(List<LocalFile> files, {bool shuffle = false}) {
    if (shuffle) {
      player.setRepeatMode(RepeatMode.shuffle);
    } else if (player.repeat == RepeatMode.shuffle) {
      player.setRepeatMode(RepeatMode.loop);
    }
    play(files, shuffle ? Random().nextInt(files.length) : 0, skip: true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([library, player, player.engine.status]),
    builder: (context, _) {
      final gutter = pageGutter(context);
      final empty = library.music.isEmpty && library.videos.isEmpty;
      final files = shown;
      final missing = player.missing;
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageHeader(
                    title: tr('本地媒体'),
                    subtitle: empty
                        ? null
                        : tr('{music} 首音乐 · {video} 个视频', {
                            'music': library.music.length,
                            'video': library.videos.length,
                          }),
                    actions: _headerActions(files, empty: empty),
                    bottom: NekoSpace.lg,
                  ),
                  if (library.progress case final progress?) ...[
                    _Progress(progress: progress, onCancel: library.cancel),
                    const SizedBox(height: NekoSpace.lg),
                  ] else if (missing.isNotEmpty && widget.actions.local != null) ...[
                    InlineNotice(
                      tr('歌单里有 {count} 首本地歌曲不在这台电脑上，播放时会跳过。', {'count': missing.length}),
                      action: TextButton(
                        onPressed: () => widget.actions.local!.onFindMissing(missing),
                        child: Text(tr('找回来')),
                      ),
                    ),
                    const SizedBox(height: NekoSpace.lg),
                  ],
                  if (!empty) _filters(),
                ],
              ),
            ),
          ),
          if (empty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: library.scanning ? const SizedBox() : _empty(),
            )
          else if (files.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: query.trim().isEmpty
                    ? (video ? Icons.movie_outlined : Icons.music_note_outlined)
                    : Icons.search_off_rounded,
                title: query.trim().isNotEmpty
                    ? tr('没有匹配的文件')
                    : video
                    ? tr('没有找到视频')
                    : tr('没有找到音乐'),
                description: query.trim().isNotEmpty ? tr('换个关键词试试。') : tr('可以再选一个文件夹扫描。'),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                gutter - NekoSpace.sm,
                NekoSpace.sm,
                gutter - NekoSpace.sm,
                NekoSpace.xxl,
              ),
              sliver: SliverList.builder(
                itemCount: files.length,
                itemBuilder: (context, index) => _row(context, files, index),
              ),
            ),
        ],
      );
    },
  );

  List<Widget> _headerActions(List<LocalFile> files, {required bool empty}) => [
    if (!empty && !video) ...[
      FilledButton.icon(
        onPressed: files.isEmpty ? null : () => playAll(files),
        icon: const Icon(Icons.play_arrow_rounded),
        label: Text(tr('播放')),
      ),
      OutlinedButton.icon(
        onPressed: files.isEmpty ? null : () => playAll(files, shuffle: true),
        icon: const Icon(Icons.shuffle_rounded, size: 18),
        label: Text(tr('随机播放')),
      ),
    ],
    if (library.hasSources)
      OutlinedButton.icon(
        onPressed: library.scanning ? null : widget.onRescan,
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: Text(tr('重新扫描')),
      ),
    PopupMenuButton<VoidCallback>(
      tooltip: tr('扫描和导入'),
      icon: const Icon(Icons.add_rounded),
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        for (final (label, icon, action, enabled) in [
          (tr('选择文件夹'), Icons.create_new_folder_outlined, widget.onAddFolder, !library.scanning),
          (tr('全盘扫描'), Icons.storage_rounded, widget.onScanDisk, !library.scanning),
          (tr('导入音乐'), Icons.audio_file_outlined, widget.onImport, true),
          (
            tr('扫描位置'),
            Icons.folder_copy_outlined,
            () => unawaited(showScanSources(this.context, library)),
            library.hasSources,
          ),
        ])
          PopupMenuItem(
            value: action,
            enabled: enabled,
            height: 40,
            child: Row(
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: NekoSpace.md),
                Text(label),
              ],
            ),
          ),
      ],
    ),
  ];

  Widget _filters() => Wrap(
    spacing: NekoSpace.md,
    runSpacing: NekoSpace.md,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: false, icon: const Icon(Icons.music_note_rounded, size: 18), label: Text(tr('音乐'))),
          ButtonSegment(value: true, icon: const Icon(Icons.movie_outlined, size: 18), label: Text(tr('视频'))),
        ],
        selected: {video},
        onSelectionChanged: (value) => setState(() => video = value.single),
      ),
      SizedBox(
        width: 260,
        child: TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            hintText: tr('在列表中查找'),
          ),
        ),
      ),
    ],
  );

  Widget _row(BuildContext context, List<LocalFile> files, int index) {
    final file = files[index];
    final track = library.trackOf(file);
    return widget.actions.row(
      context,
      track,
      index: index,
      albumColumn: !video,
      subtitle: [
        track.artist,
        file.media.format,
        file.media.quality,
      ].where((part) => part.isNotEmpty).join(' · '),
      trailing: Padding(
        padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
        child: Text(
          file.media.duration > Duration.zero ? mediaClock(file.media.duration) : '',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      videoPage: video,
      onTap: video ? () => widget.actions.local?.onWatch(track) : () => play(files, index),
    );
  }

  Widget _empty() => EmptyState(
    icon: Icons.folder_open_rounded,
    title: tr('还没有本地媒体'),
    description: tr('扫描这台电脑上的音乐和视频。文件留在原来的位置，不会自动上传。'),
    action: Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      alignment: WrapAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: widget.onAddFolder,
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: Text(tr('选择文件夹')),
        ),
        OutlinedButton.icon(
          onPressed: widget.onScanDisk,
          icon: const Icon(Icons.storage_rounded, size: 18),
          label: Text(tr('全盘扫描')),
        ),
      ],
    ),
  );
}

class _Progress extends StatelessWidget {
  const _Progress({required this.progress, required this.onCancel});
  final ScanProgress progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final total = progress.total;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.sm, NekoSpace.sm, NekoSpace.sm),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    total == null
                        ? tr('正在找音乐和视频，已找到 {count} 个', {'count': progress.found})
                        : tr('正在读取文件信息 {done}/{total}', {'done': progress.done, 'total': total}),
                  ),
                  const SizedBox(height: NekoSpace.sm),
                  LinearProgressIndicator(
                    value: total == null || total == 0 ? null : progress.done / total,
                  ),
                ],
              ),
            ),
            const SizedBox(width: NekoSpace.md),
            TextButton(onPressed: onCancel, child: Text(tr('取消'))),
          ],
        ),
      ),
    );
  }
}
