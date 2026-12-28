import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../i18n/tr.dart';
import '../../update/update_checker.dart';
import '../../update/update_controller.dart';
import '../../update/update_task.dart';
import 'hotfix_prompts.dart';

/// 打开外部链接（与项目其他地方一样交给系统浏览器）。
typedef LinkLauncher = Future<bool> Function(Uri uri);

Future<bool> _openExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// 「更新源」各选项的名称。
String updateSourceLabel(String choice) => switch (choice) {
  updateSourceAuto => tr('自动（推荐）'),
  'github' => tr('GitHub 直连'),
  updateSourceCustom => tr('自定义镜像'),
  _ => choice,
};

String _sourceName(UpdateSource source) => updateSourceLabel(source.id);

/// 检查失败时给用户看的原因。
String updateFailureText(UpdateFailure failure, {int? statusCode}) =>
    switch (failure) {
      UpdateFailure.network => tr('连不上 GitHub 和镜像，请检查网络，或在「更新源」里换一个镜像'),
      UpdateFailure.timeout => tr('请求超时，请稍后重试'),
      UpdateFailure.rateLimited => tr('请求过于频繁，请稍后再试'),
      UpdateFailure.notFound => tr('暂未找到正式发布的版本'),
      UpdateFailure.server => tr('GitHub 或镜像返回错误（HTTP {code}）', {
        'code': '${statusCode ?? 0}',
      }),
      UpdateFailure.invalidResponse => tr('无法解析更新信息'),
    };

/// 设置页「检查更新」：有新版本弹窗，已是最新或失败时用提示条告知。
Future<void> checkForUpdatesManually(
  BuildContext context,
  UpdateController controller, {
  LinkLauncher? launcher,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final result = await controller.checkNow();
  if (!context.mounted) return;
  switch (result.status) {
    case UpdateStatus.available:
      if (await controller.prepareHotfix(result.release!)) {
        if (context.mounted) showHotfixReady(context, controller, result.release!);
        return;
      }
      if (!context.mounted) return;
      await showUpdateDialog(
        context,
        controller: controller,
        release: result.release!,
        launcher: launcher,
      );
    case UpdateStatus.upToDate:
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('${tr('已是最新版本')} · ${controller.currentVersion}'),
          ),
        );
    case UpdateStatus.failed:
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              tr('{action}失败：{reason}', {
                'action': tr('检查更新'),
                'reason': updateFailureText(
                  result.failure!,
                  statusCode: result.statusCode,
                ),
              }),
            ),
          ),
        );
  }
}

/// 新版本提示：版本号、发布日期、更新说明；「立即更新」后在这里显示下载、校验和安装进度。
Future<void> showUpdateDialog(
  BuildContext context, {
  required UpdateController controller,
  required ReleaseInfo release,
  LinkLauncher? launcher,
}) => showDialog<void>(
  context: context,
  builder: (_) => UpdateDialog(
    controller: controller,
    release: release,
    launcher: launcher ?? _openExternal,
  ),
);

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.controller,
    required this.release,
    required this.launcher,
  });

  final UpdateController controller;
  final ReleaseInfo release;
  final LinkLauncher launcher;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final scroll = ScrollController();

  /// 能不能在软件里装；null 表示还在识别安装方式。
  bool? supported;

  ReleaseInfo get release => widget.release;
  UpdateTask get task => widget.controller.task;

  /// 正在处理的是不是这个弹窗里的版本。
  bool get _mine => task.release?.tagName == release.tagName;
  UpdateStage get _stage => _mine ? task.stage : UpdateStage.idle;

  @override
  void initState() {
    super.initState();
    unawaited(
      task.prepare(release).then((value) {
        if (mounted) setState(() => supported = value);
      }),
    );
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  /// 用浏览器打开发布页；打不开时提示并保留弹窗。
  Future<void> _openPage() async {
    var opened = false;
    try {
      opened = await widget.launcher(releasePageUri(release));
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(tr('无法打开浏览器'))));
    }
  }

  Future<void> _chooseSource() async {
    final source = await showDialog<UpdateSource>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('换个下载源')),
        children: [
          for (final source in widget.controller.downloadSources)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(source),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_sourceName(source)),
                subtitle: source.isCustom ? Text(source.prefix) : null,
                trailing: source == release.source
                    ? Icon(
                        Icons.check,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      )
                    : null,
              ),
            ),
        ],
      ),
    );
    if (source != null && mounted) await task.start(release, via: source);
  }

  static String _megabytes(int bytes) =>
      '${(bytes / 1000000).toStringAsFixed(1)} MB';

  String _failureText(UpdateTaskFailure? failure) => switch (failure) {
    UpdateTaskFailure.mismatch => tr('下载的安装包和官方校验值不一致，已删除。请换个下载源重新下载。'),
    UpdateTaskFailure.unverified => tr('暂时无法核对安装包是否完整可信，没有自动安装。可以稍后重试，或到发布页下载。'),
    UpdateTaskFailure.storage => tr('安装包保存失败，请检查磁盘空间。'),
    UpdateTaskFailure.install => tr('安装没有完成，请重试，或到发布页下载安装包。'),
    _ => tr('各个来源都下载失败，请检查网络后重试。'),
  };

  Widget _buildStatus(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    Widget progress(String label, {double? value, String detail = ''}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
            if (detail.isNotEmpty) Text(detail, style: small),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: value),
      ],
    );
    switch (_stage) {
      case UpdateStage.downloading:
        final total = task.total;
        final source = task.source;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            progress(
              tr('正在下载…'),
              value: total > 0 && task.received > 0
                  ? (task.received / total).clamp(0, 1).toDouble()
                  : null,
              detail: [
                if (task.received > 0) _megabytes(task.received),
                if (total > 0) _megabytes(total),
              ].join(' / '),
            ),
            if (source != null) ...[
              const SizedBox(height: 6),
              Text(
                tr('下载源：{source}', {'source': _sourceName(source)}),
                style: small,
              ),
            ],
          ],
        );
      case UpdateStage.verifying:
        return progress(tr('正在校验…'));
      case UpdateStage.installing:
        return progress(tr('正在安装…'));
      case UpdateStage.ready:
        return Text(tr('安装包已下载好，安装时软件会自动重启。'), style: small);
      case UpdateStage.handedOff:
        return Text(
          task.kind == UpdatePackageKind.windowsPortable
              ? tr('新版压缩包已下载好。请退出软件，把它解压到现在的文件夹覆盖旧文件，UserData 里的设置和缓存不会动。')
              : tr('已打开安装包，请在系统里完成安装，然后重新打开软件。'),
          style: small,
        );
      case UpdateStage.failed:
        return Row(
          children: [
            Expanded(
              child: Text(
                _failureText(task.failure),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ),
            TextButton(
              onPressed: () => unawaited(_chooseSource()),
              child: Text(tr('换个下载源')),
            ),
          ],
        );
      case UpdateStage.idle:
        if (supported == false) {
          return Text(tr('无法识别当前的安装方式，请到发布页下载安装包。'), style: small);
        }
        return Row(
          children: [
            Expanded(
              child: Text(
                tr('下载源：{source}', {'source': _sourceName(release.source)}),
                style: small,
              ),
            ),
            TextButton(
              onPressed: supported == true && !task.busy
                  ? () => unawaited(_chooseSource())
                  : null,
              child: Text(tr('换个下载源')),
            ),
          ],
        );
    }
  }

  List<Widget> _buildActions(BuildContext context) {
    void close() => Navigator.of(context).pop();
    final openPage = TextButton(
      onPressed: () => unawaited(_openPage()),
      child: Text(tr('打开发布页')),
    );
    switch (_stage) {
      case UpdateStage.downloading || UpdateStage.verifying:
        return [
          TextButton(onPressed: task.cancel, child: Text(tr('取消'))),
          FilledButton.tonal(onPressed: close, child: Text(tr('后台下载'))),
        ];
      case UpdateStage.installing:
        return const [];
      case UpdateStage.ready:
        return [
          TextButton(onPressed: close, child: Text(tr('稍后'))),
          FilledButton(
            onPressed: () => unawaited(task.install()),
            child: Text(tr('安装')),
          ),
        ];
      case UpdateStage.handedOff:
        return [FilledButton(onPressed: close, child: Text(tr('关闭')))];
      case UpdateStage.failed:
        return [
          TextButton(onPressed: close, child: Text(tr('稍后'))),
          openPage,
          FilledButton(
            onPressed: () => unawaited(task.start(release)),
            child: Text(
              task.failure == UpdateTaskFailure.install
                  ? tr('重试')
                  : tr('重新下载'),
            ),
          ),
        ];
      case UpdateStage.idle:
        return [
          TextButton(
            onPressed: () {
              unawaited(widget.controller.ignore(release));
              close();
            },
            child: Text(tr('忽略此版本')),
          ),
          TextButton(onPressed: close, child: Text(tr('稍后'))),
          if (supported == false)
            FilledButton(
              onPressed: () => unawaited(_openPage()),
              child: Text(tr('打开发布页')),
            )
          else
            FilledButton(
              onPressed: supported == true && !task.busy
                  ? () => unawaited(task.start(release))
                  : null,
              child: Text(tr('立即更新')),
            ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: task,
    builder: (context, _) => PopScope(
      // 正在安装时不让关，其余时候收起弹窗就是转到后台继续下载
      canPop: _stage != UpdateStage.installing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _mine) task.moveToBackground();
      },
      child: _buildDialog(context),
    ),
  );

  Widget _buildDialog(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final published = release.publishedAt?.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final meta = [
      '${tr('当前版本')} ${widget.controller.currentVersion}',
      if (published != null)
        tr('发布于 {date}', {
          'date':
              '${published.year}-${two(published.month)}-${two(published.day)}',
        }),
    ].join(' · ');
    return AlertDialog(
      title: Text(tr('发现新版本 {version}', {'version': release.version})),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              meta,
              style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Scrollbar(
                    controller: scroll,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: scroll,
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                        width: double.infinity,
                        child: release.body.trim().isEmpty
                            ? Text(
                                tr('此版本没有更新说明。'),
                                style: text.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              )
                            : ReleaseNotesView(release.body),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildStatus(context),
          ],
        ),
      ),
      actions: _buildActions(context),
    );
  }
}

/// 设置页「更新源」：选自动、单个源，或填写自定义镜像。
Future<void> pickUpdateSource(
  BuildContext context,
  UpdateController controller,
) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(tr('更新源')),
      children: [
        RadioGroup<String>(
          groupValue: controller.sourceChoice,
          onChanged: (value) => Navigator.pop(context, value),
          child: Column(
            children: [
              for (final choice in updateSourceChoices)
                RadioListTile<String>(
                  value: choice,
                  title: Text(updateSourceLabel(choice)),
                  subtitle: switch (choice) {
                    updateSourceAuto => Text(tr('依次尝试 GitHub 和内置镜像')),
                    updateSourceCustom
                        when controller.customMirror.isNotEmpty =>
                      Text(controller.customMirror),
                    _ => null,
                  },
                ),
            ],
          ),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice != updateSourceCustom) {
    await controller.setSource(choice);
    return;
  }
  final mirror = await showDialog<String>(
    context: context,
    builder: (_) => _MirrorDialog(initial: controller.customMirror),
  );
  if (mirror != null) {
    await controller.setSource(updateSourceCustom, customMirror: mirror);
  }
}

/// 填写自定义镜像前缀；返回规整后的前缀（以 `/` 结尾），取消时返回 null。
class _MirrorDialog extends StatefulWidget {
  const _MirrorDialog({required this.initial});

  final String initial;

  @override
  State<_MirrorDialog> createState() => _MirrorDialogState();
}

class _MirrorDialogState extends State<_MirrorDialog> {
  late final input = TextEditingController(text: widget.initial);
  String? errorText;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void _submit() {
    final normalized = normalizeMirrorPrefix(input.text);
    if (normalized == null) {
      setState(() => errorText = tr('镜像地址需以 http:// 或 https:// 开头'));
      return;
    }
    Navigator.of(context).pop(normalized);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('镜像地址')),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: input,
        autofocus: true,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          hintText: 'https://example.com/',
          errorText: errorText,
        ),
        onChanged: (_) {
          if (errorText != null) setState(() => errorText = null);
        },
        onSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _submit, child: Text(tr('保存'))),
    ],
  );
}

// ==================== 更新说明（简单的 Markdown 渲染） ====================

/// 行内片段：粗体 `**…**`、行内代码 `` `…` ``，链接 `[文字](地址)` 只保留文字。
typedef InlineSegment = ({String text, bool bold, bool code});

final _inlinePattern = RegExp(
  r'\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\([^)\s]*\)',
);

List<InlineSegment> parseInlineMarkdown(String line) {
  final segments = <InlineSegment>[];
  var cursor = 0;
  for (final match in _inlinePattern.allMatches(line)) {
    if (match.start > cursor) {
      segments.add((
        text: line.substring(cursor, match.start),
        bold: false,
        code: false,
      ));
    }
    if (match.group(1) != null) {
      segments.add((
        text: match.group(1)!.replaceAll('`', ''),
        bold: true,
        code: false,
      ));
    } else if (match.group(2) != null) {
      segments.add((text: match.group(2)!, bold: false, code: true));
    } else {
      segments.add((text: match.group(3)!, bold: false, code: false));
    }
    cursor = match.end;
  }
  if (cursor < line.length) {
    segments.add((text: line.substring(cursor), bold: false, code: false));
  }
  return segments;
}

/// 把 Release 的 Markdown 说明按行简单渲染：标题加粗、列表加圆点，其余原样显示。
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView(this.markdown, {super.key});

  final String markdown;

  static final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
  static final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final _numbered = RegExp(r'^(\s*)(\d+)[.)]\s+(.*)$');

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final body = text.bodyMedium;
    TextSpan spans(String line, TextStyle? style) => TextSpan(
      style: style,
      children: [
        for (final segment in parseInlineMarkdown(line))
          TextSpan(
            text: segment.text,
            style: segment.bold
                ? const TextStyle(fontWeight: FontWeight.w600)
                : segment.code
                ? const TextStyle(fontFamily: 'monospace')
                : null,
          ),
      ],
    );

    Widget item(String marker, String content, int indent) => Padding(
      padding: EdgeInsets.only(left: 8.0 + indent * 8, top: 2, bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 20, child: Text(marker, style: body)),
          Expanded(child: Text.rich(spans(content, body))),
        ],
      ),
    );

    final children = <Widget>[];
    var lastBlank = true;
    for (final raw in markdown.replaceAll('\r\n', '\n').split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        if (!lastBlank) children.add(const SizedBox(height: 6));
        lastBlank = true;
        continue;
      }
      lastBlank = false;
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        final level = heading.group(1)!.length;
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: Text.rich(
              spans(
                heading.group(2)!,
                (level <= 2 ? text.titleSmall : text.labelLarge)?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        );
        continue;
      }
      final bullet = _bullet.firstMatch(line);
      if (bullet != null) {
        children.add(item('•', bullet.group(2)!, bullet.group(1)!.length ~/ 2));
        continue;
      }
      final numbered = _numbered.firstMatch(line);
      if (numbered != null) {
        children.add(
          item(
            '${numbered.group(2)}.',
            numbered.group(3)!,
            numbered.group(1)!.length ~/ 2,
          ),
        );
        continue;
      }
      children.add(Text.rich(spans(line.trim(), body)));
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}
