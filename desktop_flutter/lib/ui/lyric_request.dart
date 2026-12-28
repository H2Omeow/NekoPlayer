import 'dart:async';

import 'package:flutter/material.dart';

import '../asr/lyric_maker.dart';
import '../extensions/app_extension.dart';
import '../extensions/system_room.dart';
import '../i18n/tr.dart';
import 'neko_theme.dart';

/// 说个大概：按十兆取整，上了 GB 就留一位小数。
String extensionSize(AppExtension extension) => _about(extension.total);

String _about(int bytes) => bytes >= 1000000000
    ? tr('约 {size} GB', {'size': (bytes / 1000000000).toStringAsFixed(1)})
    : tr('约 {size} MB', {'size': (bytes / 10000000).round() * 10});

/// 点了「生成」：没下扩展先问一声，下好后自动接着做。
Future<void> requestLyrics(BuildContext context, LyricMaker maker, LyricJob job) async {
  final extension = maker.extension;
  await extension.load();
  if (!context.mounted) return;
  if (!extension.installed) {
    if (!extension.busy && !await askToDownload(context, extension, video: job.video)) return;
    maker.request(job);
    unawaited(extension.download());
    return;
  }
  final need = maker.modelFor(job).memory * 1000000, free = freeMemory();
  final text = tr('生成时要用{size}内存，现在剩得不多，可能会卡。可以先关掉一些软件。', {'size': _about(need)});
  if (free != null && free < need + 150000000 && !await _confirm(context, tr('可用内存不多'), text, tr('仍然生成'))) {
    return;
  }
  maker.request(job);
}

/// 空间不够时先说一声，返回要不要接着下。
Future<bool> confirmRoom(BuildContext context, List<AppExtension> extensions) async {
  var need = 0;
  for (final extension in extensions) {
    await extension.load();
    if (extension.spec == null) return false;
    need += extension.spec!.room - extension.received;
  }
  final folder = extensions.first.directory.parent;
  if (!await folder.exists()) await folder.create(recursive: true);
  final free = await freeDisk(folder);
  if (free == null || free >= need) return true;
  final text = tr('下载和解压要空出{size}，现在可能不够。', {'size': _about(need)});
  return context.mounted && await _confirm(context, tr('剩余空间不多'), text, tr('仍然下载'));
}

Future<bool> askToDownload(BuildContext context, AppExtension extension, {required bool video}) async {
  final size = extensionSize(extension);
  final agreed = await _confirm(
    context,
    video ? tr('生成字幕要先下载扩展') : tr('生成歌词要先下载扩展'),
    [
      size,
      if (!video) tr('唱歌比说话难认，错字会比较多，可以自己改'),
      tr('下好后自动开始生成，声音不会上传。不想要了可以在设置的「扩展功能」里删掉。'),
    ].join('\n'),
    extension.stage == ExtensionStage.paused ? tr('继续') : tr('下载'),
  );
  return agreed && context.mounted && await confirmRoom(context, [extension]);
}

Future<bool> _confirm(BuildContext context, String title, String text, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// 这个任务做到哪了。
String lyricJobLabel(LyricMaker maker, LyricJob job) {
  final extension = maker.extension;
  String percent(double value) => '${(value * 100).floor()}%';
  if (!extension.installed) {
    return switch (extension.stage) {
      ExtensionStage.downloading => tr('正在下载扩展 {percent}', {'percent': percent(extension.progress)}),
      ExtensionStage.verifying => tr('正在核对扩展…'),
      _ => tr('扩展还没下完'),
    };
  }
  if (!job.running) return tr('排队中');
  return switch (job.progress) {
    null => tr('正在准备…'),
    final progress => tr('正在生成 {percent}', {'percent': percent(progress)}),
  };
}

/// 做完以后告诉用户的话。
String lyricsMadeMessage(LyricsMade made) {
  final title = made.job.track.title;
  return switch (made.outcome) {
    LyricOutcome.done => made.job.video ? tr('「{title}」的字幕生成好了', {'title': title}) : tr('「{title}」的歌词生成好了', {'title': title}),
    LyricOutcome.silent => tr('没听到人声，可能是纯音乐'),
    // 本机的文件和网络没有关系
    LyricOutcome.noSound => made.job.track.online == null ? tr('这个文件里的声音打不开') : tr('没取到完整的声音，检查网络后再试'),
    LyricOutcome.broken => tr('没能生成，这台电脑可能用不了这个功能'),
    LyricOutcome.noExtension => tr('扩展没有下载成功，可以在设置的「扩展功能」里重试'),
  };
}

/// 歌词页里的进度：几成、在做什么、取消。
class LyricJobProgress extends StatelessWidget {
  const LyricJobProgress({super.key, required this.maker, required this.job});

  final LyricMaker maker;
  final LyricJob job;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: maker,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 220,
          child: LinearProgressIndicator(value: maker.extension.installed ? job.progress : maker.extension.progress),
        ),
        const SizedBox(height: NekoSpace.sm),
        Text(lyricJobLabel(maker, job), style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: NekoSpace.xs),
        TextButton(onPressed: () => maker.cancel(job.key), child: Text(tr('取消'))),
      ],
    ),
  );
}
