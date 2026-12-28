import 'dart:async';

import 'package:flutter/material.dart';

import '../asr/asr_models.dart';
import '../extensions/app_extension.dart';
import '../i18n/tr.dart';
import 'lyric_request.dart';
import 'neko_theme.dart';
import 'settings/settings_page.dart' show chooseOption;
import 'widgets/page_layout.dart';
import 'widgets/settings_list.dart';

/// 给用户看的名字和介绍。安卓端是同样的话。
typedef AsrModelInfo = ({String title, String summary, List<(String, String)> facts});

AsrModelInfo asrModelInfo(AsrModel model) => switch (model) {
  AsrModel.sense => (
    title: tr('标准版'),
    summary: tr('又小又快，适合看视频'),
    facts: [
      (tr('模型'), 'SenseVoice'),
      (tr('说话'), tr('准')),
      (tr('唱歌'), tr('错字较多')),
      (tr('语言'), tr('普通话、粤语、英语、日语、韩语')),
      (tr('用时'), tr('3 分钟的歌约 10 秒')),
      (tr('内存'), tr('运行时约 {size} GB', {'size': '0.5'})),
      (tr('适合'), tr('所有设备')),
    ],
  ),
  AsrModel.nano => (
    title: tr('高精度版'),
    summary: tr('唱歌听得最准'),
    facts: [
      (tr('模型'), 'Fun-ASR-Nano'),
      (tr('说话'), tr('准')),
      (tr('唱歌'), tr('错字少')),
      (tr('语言'), tr('中文（含方言）、英语、日语')),
      (tr('用时'), tr('3 分钟的歌约 1 分钟')),
      (tr('内存'), tr('运行时约 {size} GB', {'size': '1.8'})),
      (tr('适合'), tr('电脑，或运行内存 {size} GB 以上的手机', {'size': 8})),
    ],
  ),
  AsrModel.qwen => (
    title: tr('千问版'),
    summary: tr('会的语言最多，嘈杂的声音听得更清'),
    facts: [
      (tr('模型'), 'Qwen3-ASR 0.6B'),
      (tr('说话'), tr('准')),
      (tr('唱歌'), tr('错字少')),
      (tr('语言'), tr('30 种语言，含粤语、韩语')),
      (tr('用时'), tr('3 分钟的歌约 1 分钟')),
      (tr('内存'), tr('运行时约 {size} GB', {'size': '2.9'})),
      (tr('适合'), tr('电脑，或运行内存 {size} GB 以上的手机', {'size': 12})),
    ],
  ),
};

/// 「扩展功能」页：几个识别模型各自下载、删除，再选字幕和歌词用哪个。
class ExtensionsPage extends StatelessWidget {
  const ExtensionsPage({super.key, required this.models});

  final AsrModels models;

  Future<void> _choose(BuildContext context, {required bool video}) async {
    final chosen = await chooseOption(
      context,
      video ? tr('视频字幕用') : tr('歌词用'),
      [for (final model in models.ready) (model, asrModelInfo(model).title)],
      models.use(video: video),
    );
    if (chosen != null) await models.choose(chosen, video: video);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: models,
    builder: (context, _) => DetailPage(
      title: tr('扩展功能'),
      children: [
        SettingsSection(
          title: tr('生成字幕和歌词'),
          description: tr('视频没有字幕、歌曲没有歌词时，在本机听声音生成，不上传声音。模型不用了可以删掉腾出空间，已经生成的字幕和歌词会留着。'),
          children: [for (final model in models.extensions.keys) _ModelRow(models, model)],
        ),
        if (models.ready.isNotEmpty && models.extensions.length > 1)
          SettingsSection(
            title: tr('用哪个模型'),
            description: models.ready.length > 1 ? null : tr('下载了别的模型以后，可以在这里换。'),
            children: [
              for (final video in [true, false])
                SettingsTile(
                  title: video ? tr('视频字幕用') : tr('歌词用'),
                  value: asrModelInfo(models.use(video: video)).title,
                  onTap: models.ready.length > 1 ? () => unawaited(_choose(context, video: video)) : null,
                ),
            ],
          ),
      ],
    ),
  );
}

class _ModelRow extends StatefulWidget {
  const _ModelRow(this.models, this.model);
  final AsrModels models;
  final AsrModel model;

  @override
  State<_ModelRow> createState() => _ModelRowState();
}

class _ModelRowState extends State<_ModelRow> {
  AppExtension get extension => widget.models.extensions[widget.model]!;
  AsrModelInfo get info => asrModelInfo(widget.model);
  bool get _big => widget.model != AsrModel.sense;

  @override
  void initState() {
    super.initState();
    unawaited(extension.load());
  }

  Future<void> _download() async {
    if (await confirmRoom(context, [extension, if (_big && !widget.models.base.installed) widget.models.base])) {
      widget.models.download(widget.model);
    }
  }

  Future<void> _remove() async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('删除「{name}」？', {'name': info.title})),
        content: Text(
          [
            tr('以后要用时得重新下载。已经生成的字幕和歌词会留着。'),
            if (!_big && widget.models.ready.length > 1) tr('别的模型要靠它确定每句的时间，删掉后它们也用不了。'),
          ].join('\n'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('删除'))),
        ],
      ),
    );
    if (agreed == true) unawaited(extension.remove());
  }

  String _status() {
    String megabytes(int bytes) => (bytes / 1000000).round().toString();
    final part = {'done': megabytes(extension.received), 'total': megabytes(extension.total)};
    return switch (extension.stage) {
      ExtensionStage.unsupported => tr('这台电脑用不了：没有适合它的识别程序'),
      ExtensionStage.absent => extensionSize(extension),
      ExtensionStage.downloading => tr('正在下载 {done} / {total} MB', part),
      ExtensionStage.paused => tr('已暂停 {done} / {total} MB', part),
      ExtensionStage.verifying => tr('正在核对…'),
      ExtensionStage.installed => tr('已下载 · {size}', {'size': extensionSize(extension)}),
      ExtensionStage.failed => switch (extension.failure) {
        ExtensionFailure.storage => tr('写不进磁盘，看看空间够不够'),
        ExtensionFailure.mismatch => tr('下载的文件不对，已经删掉，请重试'),
        _ => tr('没有下载成功，检查网络后再试'),
      },
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: extension,
    builder: (context, _) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final stage = extension.stage;
      final faded = theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
      return Padding(
        padding: const EdgeInsets.all(NekoSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(info.title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: NekoSpace.xs),
                  Text(info.summary, style: faded),
                  const SizedBox(height: NekoSpace.md),
                  for (final (label, value) in info.facts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: NekoSpace.xs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 72, child: Text(label, style: faded)),
                          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
                        ],
                      ),
                    ),
                  if (_big && !widget.models.base.installed) ...[
                    const SizedBox(height: NekoSpace.xs),
                    Text(tr('需要同时下载标准版，用来确定每句的时间。'), style: faded),
                  ],
                  const SizedBox(height: NekoSpace.sm),
                  Text(
                    _status(),
                    style: theme.textTheme.bodyMedium?.copyWith(color: stage == ExtensionStage.failed ? colors.error : null),
                  ),
                  if (extension.busy || stage == ExtensionStage.paused) ...[
                    const SizedBox(height: NekoSpace.sm),
                    LinearProgressIndicator(value: stage == ExtensionStage.verifying ? null : extension.progress),
                  ],
                  if (extension.supported) ...[
                    const SizedBox(height: NekoSpace.md),
                    Wrap(
                      spacing: NekoSpace.sm,
                      runSpacing: NekoSpace.sm,
                      children: [
                        switch (stage) {
                          ExtensionStage.absent => FilledButton(onPressed: _download, child: Text(tr('下载'))),
                          ExtensionStage.paused => FilledButton(onPressed: _download, child: Text(tr('继续'))),
                          ExtensionStage.failed => FilledButton(onPressed: _download, child: Text(tr('重试'))),
                          ExtensionStage.downloading ||
                          ExtensionStage.verifying => FilledButton.tonal(onPressed: extension.pause, child: Text(tr('暂停'))),
                          _ => const SizedBox.shrink(),
                        },
                        if (stage == ExtensionStage.installed || extension.received > 0)
                          TextButton(onPressed: _remove, child: Text(tr('删除'))),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
