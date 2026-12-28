import 'package:flutter/material.dart';

import '../../cloud/cloud_files_client.dart';
import '../../cloud/cloud_public.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/empty_state.dart';
import 'cloud_thumb.dart';
import 'new_category.dart';

const cloudCategories = [('', '全部'), ('audio', '音乐'), ('video', '视频'), ('image', '图片'), ('custom', '其他')];

/// 类型：有扩展名就写扩展名，没有时写大概是什么。
String cloudFileKind(String name, String category) {
  final dot = name.lastIndexOf('.');
  final extension = dot < 0 ? '' : name.substring(dot + 1);
  if (RegExp(r'^[\p{L}\p{N}]{1,5}$', unicode: true).hasMatch(extension)) return extension.toUpperCase();
  return tr(cloudCategories.where((item) => item.$1 == category).firstOrNull?.$2 ?? '其他');
}

/// 能不能下载和转存。
enum PublicAccess { signedOut, needSkland, ready }

/// 公开文件库：不登录也能看，下载和转存要登录。
class CloudPublicTab extends StatefulWidget {
  const CloudPublicTab({
    super.key,
    required this.browser,
    required this.tags,
    required this.access,
    required this.onDownload,
    required this.onSave,
    required this.onReport,
    required this.onUnpublish,
    required this.onPublish,
    required this.onMine,
    this.onUnlock,
  });
  final PublicBrowser browser;
  final List<PublicTag> tags;
  final PublicAccess access;
  final ValueChanged<PublicFile> onDownload;
  final ValueChanged<PublicFile> onSave;
  final ValueChanged<PublicFile> onReport;
  final ValueChanged<PublicFile> onUnpublish;

  /// 从自己的文件里挑一个公开。
  final VoidCallback onPublish;

  /// 看我公开的。
  final VoidCallback onMine;

  /// 去登录或绑定；没法直接去时为空。
  final VoidCallback? onUnlock;

  @override
  State<CloudPublicTab> createState() => _CloudPublicTabState();
}

class _CloudPublicTabState extends State<CloudPublicTab> {
  late final _search = TextEditingController(text: widget.browser.query.text);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.browser,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        const SizedBox(height: NekoSpace.lg),
        _filters(),
        const SizedBox(height: NekoSpace.md),
        _list(context),
      ],
    ),
  );

  Widget _header(BuildContext context) {
    if (widget.access == PublicAccess.ready) {
      return Wrap(
        spacing: NekoSpace.sm,
        runSpacing: NekoSpace.sm,
        children: [
          FilledButton.icon(
            onPressed: widget.onPublish,
            icon: const Icon(Icons.public_rounded),
            label: Text(tr('公开我的文件')),
          ),
          TextButton(onPressed: widget.onMine, child: Text(tr('我公开的'))),
        ],
      );
    }
    final signedOut = widget.access == PublicAccess.signedOut;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.lock_open_rounded),
        title: Text(signedOut ? tr('登录后可以下载、转存，也能公开自己的文件。') : tr('绑定森空岛账号后可以下载、转存，也能公开自己的文件。')),
        subtitle: signedOut && widget.onUnlock == null
            ? Text(tr('请先在“设置 → 账号与同步”中登录 NekoPlayer 账号。'))
            : null,
        trailing: widget.onUnlock == null
            ? null
            : FilledButton(onPressed: widget.onUnlock, child: Text(signedOut ? tr('登录') : tr('去绑定'))),
      ),
    );
  }

  Widget _filters() {
    final browser = widget.browser;
    final selected = browser.query.tag;
    final group = widget.tags
        .where((tag) => tag.id == selected || tag.children.any((child) => child.id == selected))
        .firstOrNull;
    Widget chip(String label, bool on, String id) =>
        ChoiceChip(label: Text(label), selected: on, onSelected: (_) => browser.change(tag: id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: NekoSpace.sm,
          runSpacing: NekoSpace.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 240,
              child: TextField(
                controller: _search,
                onChanged: (value) => browser.change(text: value.trim()),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: tr('搜索文件名'),
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            if (widget.tags.isNotEmpty) chip(tr('全部'), group == null, ''),
            for (final tag in widget.tags) chip(tr(tag.name), tag == group, tag.id),
            PopupMenuButton<bool>(
              tooltip: tr('排序'),
              initialValue: browser.query.hot,
              onSelected: (hot) => browser.change(hot: hot),
              icon: const Icon(Icons.sort_rounded),
              itemBuilder: (context) => [
                PopupMenuItem(value: false, child: Text(tr('最新公开'))),
                PopupMenuItem(value: true, child: Text(tr('下载最多'))),
              ],
            ),
          ],
        ),
        if (group != null && group.children.isNotEmpty) ...[
          const SizedBox(height: NekoSpace.sm),
          Wrap(
            spacing: NekoSpace.sm,
            runSpacing: NekoSpace.sm,
            children: [
              chip(tr('全部{name}', {'name': tr(group.name)}), selected == group.id, group.id),
              for (final tag in group.children) chip(tr(tag.name), tag.id == selected, tag.id),
            ],
          ),
        ],
      ],
    );
  }

  Widget _list(BuildContext context) {
    final browser = widget.browser;
    final error = browser.error;
    if (browser.items.isEmpty) {
      if (error != null) {
        return EmptyState(
          icon: Icons.cloud_off_outlined,
          title: tr('加载失败'),
          description: error,
          action: FilledButton(onPressed: browser.refresh, child: Text(tr('重试'))),
        );
      }
      if (browser.loading || !browser.loaded) {
        return const Padding(
          padding: EdgeInsets.all(NekoSpace.xl),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (browser.query.tag.isNotEmpty || browser.query.text.isNotEmpty) {
        return Padding(
          padding: const EdgeInsets.all(NekoSpace.xxl),
          child: Center(child: Text(tr('没有符合条件的文件'))),
        );
      }
      return EmptyState(
        icon: Icons.public_rounded,
        title: tr('还没有人公开文件'),
        description: tr('把你的文件公开出来，大家都能下载。'),
      );
    }
    return Column(
      children: [
        // 换条件重新加载时先留着原来的，只在上面走一条进度
        SizedBox(height: 2, child: browser.loading ? const LinearProgressIndicator() : null),
        Card(
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, box) => Column(
              children: [for (final file in browser.items) _row(context, file, box.maxWidth < 560)],
            ),
          ),
        ),
        if (error != null || browser.hasMore)
          Padding(
            padding: const EdgeInsets.only(top: NekoSpace.md),
            child: TextButton(
              onPressed: browser.loading ? null : (error != null && !browser.hasMore ? browser.refresh : browser.more),
              child: Text(error != null ? tr('加载失败，点这里重试') : tr('加载更多')),
            ),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, PublicFile file, bool narrow) {
    final canSave = !file.mine && !file.saved;
    return ListTile(
      key: ValueKey(file.id),
      contentPadding: const EdgeInsetsDirectional.only(start: NekoSpace.lg, end: NekoSpace.sm),
      leading: FileThumb(name: file.name, category: file.category, thumb: file.thumb),
      title: Text(file.name, maxLines: narrow ? 2 : 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          '${tr('{name} 分享', {'name': file.owner})} · ${file.tagLabel}',
          [
            cloudFileKind(file.name, file.category),
            formatCloudBytes(file.size),
            tr('{count} 人下载过', {'count': file.downloads}),
            // 窄窗口放不下日期，会单独掉一行
            if (!narrow) cloudDateLabel(file.publishedAt),
          ].join(' · '),
        ].join(narrow ? '\n' : ' · '),
        maxLines: narrow ? 3 : 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!canSave)
            Text(
              file.mine ? tr('我的') : tr('已转存'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary),
            )
          else if (!narrow)
            IconButton(
              tooltip: tr('转存到我的云存储'),
              onPressed: () => widget.onSave(file),
              icon: const Icon(Icons.library_add_outlined),
            ),
          IconButton(
            tooltip: tr('下载'),
            onPressed: () => widget.onDownload(file),
            icon: const Icon(Icons.download_rounded),
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: tr('更多'),
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              if (narrow && canSave)
                PopupMenuItem(value: () => widget.onSave(file), child: Text(tr('转存到我的云存储'))),
              if (file.mine)
                PopupMenuItem(value: () => widget.onUnpublish(file), child: Text(tr('取消公开')))
              else
                PopupMenuItem(value: () => widget.onReport(file), child: Text(tr('举报'))),
            ],
          ),
        ],
      ),
    );
  }
}

String publicBannedText(MyPublic mine) => mine.banReason.isEmpty
    ? tr('你暂时不能公开文件')
    : tr('你暂时不能公开文件：{reason}', {'reason': mine.banReason});

/// 我公开的，放在“分享”页最上面。
class CloudMyPublic extends StatelessWidget {
  const CloudMyPublic({
    super.key,
    required this.mine,
    required this.onPublish,
    required this.onTag,
    required this.onUnpublish,
  });
  final MyPublic mine;
  final VoidCallback onPublish;
  final ValueChanged<MyPublicFile> onTag;
  final ValueChanged<PublicFile> onUnpublish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(tr('我公开的'), style: theme.textTheme.titleMedium)),
            if (!mine.banned) TextButton(onPressed: onPublish, child: Text(tr('公开我的文件'))),
          ],
        ),
        const SizedBox(height: NekoSpace.sm),
        if (mine.banned)
          Padding(
            padding: const EdgeInsets.only(bottom: NekoSpace.sm),
            child: Text(publicBannedText(mine), style: TextStyle(color: theme.colorScheme.error)),
          ),
        if (mine.items.isEmpty)
          Text(
            tr('公开的文件会列在这里，随时可以取消。'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [for (final item in mine.items) _row(theme, item)]),
          ),
      ],
    );
  }

  Widget _row(ThemeData theme, MyPublicFile item) => ListTile(
    contentPadding: const EdgeInsetsDirectional.only(start: NekoSpace.lg, end: NekoSpace.sm),
    leading: FileThumb(name: item.file.name, category: item.file.category, thumb: item.file.thumb),
    title: Text(item.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: item.down
        ? Text(
            item.reason.isEmpty
                ? tr('被管理员下架了，原文件还在你的云存储里。')
                : tr('被管理员下架了：{reason}。原文件还在你的云存储里。', {'reason': item.reason}),
            style: TextStyle(color: theme.colorScheme.error),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  item.file.tagLabel,
                  tr('{count} 人下载过', {'count': item.file.downloads}),
                  tr('{count} 人转存', {'count': item.saves}),
                ].join(' · '),
              ),
              if (item.newTag case final note?) NewCategoryNote(note),
            ],
          ),
    trailing: item.down
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: tr('换标签'),
                onPressed: () => onTag(item),
                icon: const Icon(Icons.sell_outlined),
              ),
              IconButton(
                tooltip: tr('取消公开'),
                onPressed: () => onUnpublish(item.file),
                icon: const Icon(Icons.public_off_rounded),
              ),
            ],
          ),
  );
}

/// 从自己的文件里挑一个公开，返回选中的；转存来的和已经公开的不列。
class PickPublicDialog extends StatelessWidget {
  const PickPublicDialog({super.key, required this.files, required this.onUpload});
  final List<CloudFile> files;
  final VoidCallback onUpload;

  @override
  Widget build(BuildContext context) {
    final choices = [
      for (final file in files)
        if (file.publicId.isEmpty && file.savedFrom.isEmpty) file,
    ];
    return AlertDialog(
      title: Text(tr('选一个文件公开')),
      content: SizedBox(
        width: 460,
        height: choices.isEmpty ? 48 : 360,
        child: choices.isEmpty
            ? Text(tr('没有可以公开的文件，先上传一个吧。'))
            : ListView.builder(
                itemCount: choices.length,
                itemBuilder: (context, index) {
                  final file = choices[index];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
                    leading: FileThumb(name: file.name, category: file.category, thumb: file.thumb),
                    title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${formatCloudBytes(file.size)} · ${cloudDateLabel(file.createdAt)}'),
                    onTap: () => Navigator.pop(context, file),
                  );
                },
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        if (choices.isEmpty)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              onUpload();
            },
            child: Text(tr('上传文件')),
          ),
      ],
    );
  }
}

/// 选好标签才能公开，返回 [CategoryChoice]；[current] 是已经公开的文件现在的标签，这时只是换标签。
/// [note] 是它之前新建、还没有结果的分类。
class PublishDialog extends StatefulWidget {
  const PublishDialog({super.key, required this.name, required this.mine, this.current = '', this.note});
  final String name;
  final MyPublic mine;
  final String current;
  final NewCategory? note;

  @override
  State<PublishDialog> createState() => _PublishDialogState();
}

class _PublishDialogState extends State<PublishDialog> {
  late CategoryChoice _tag = CategoryChoice(widget.current);
  late PublicTag? _group = widget.mine.tags
      .where((tag) => tag.id == widget.current || tag.children.any((child) => child.id == widget.current))
      .firstOrNull;

  bool get _chosen => _tag.fresh
      ? _tag.newName.isNotEmpty && (widget.mine.newTag?.left ?? 0) > 0
      : _tag.id.isNotEmpty && (_tag.id != widget.current || widget.note != null);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mine = widget.mine;
    final fresh = widget.current.isEmpty;
    final full = fresh && mine.left == 0;
    return AlertDialog(
      title: Text(fresh ? tr('公开到文件库') : tr('换标签')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
              if (widget.note case final note?) NewCategoryNote(note),
              if (fresh) ...[
                const SizedBox(height: NekoSpace.sm),
                Text(tr('所有人都能看到你的名字和这个文件，下载用对方自己的额度。随时可以取消，取消后别人转存的也会一起消失。')),
                if (mine.rewardDownloads > 0)
                  Text(
                    mine.rewardKind == 'week'
                        ? tr('有 {count} 个人下载过，就送你一张每周重置卡。', {'count': mine.rewardDownloads})
                        : tr('有 {count} 个人下载过，就送你一张 5 小时重置卡。', {'count': mine.rewardDownloads}),
                  ),
              ],
              // 分类很多，一次全列出来太长：先选大类，再选它下面的小类
              const SizedBox(height: NekoSpace.md),
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                children: [
                  for (final group in mine.tags)
                    ChoiceChip(
                      label: Text(tr(group.name)),
                      selected: !_tag.fresh && _group == group,
                      onSelected: (_) => setState(() {
                        if (_tag.fresh || _group != group) {
                          _tag = CategoryChoice(group.children.isEmpty ? group.id : '');
                        }
                        _group = group;
                      }),
                    ),
                ],
              ),
              if (_group case final group? when !_tag.fresh && group.children.isNotEmpty) ...[
                const SizedBox(height: NekoSpace.md),
                Text(tr(group.name), style: theme.textTheme.labelLarge),
                const SizedBox(height: NekoSpace.sm),
                Wrap(
                  spacing: NekoSpace.sm,
                  runSpacing: NekoSpace.sm,
                  children: [
                    for (final tag in group.children)
                      ChoiceChip(
                        label: Text(tr(tag.name)),
                        selected: _tag.id == tag.id,
                        onSelected: (_) => setState(() => _tag = CategoryChoice(tag.id)),
                      ),
                  ],
                ),
              ],
              if (mine.newTag case final quota?) ...[
                const SizedBox(height: NekoSpace.md),
                ChoiceChip(
                  label: Text(tr('新建分类')),
                  selected: _tag.fresh,
                  onSelected: (_) => _tag.fresh ? null : setState(() => _tag = const CategoryChoice.create('')),
                ),
                if (_tag.fresh)
                  NewCategoryFields(
                    choice: _tag,
                    onChanged: (choice) => setState(() => _tag = choice),
                    quota: quota,
                    hint: tr('审核前先放在「其他」，通过后自动归过去。'),
                    groups: [
                      for (final group in mine.tags)
                        if (group.children.isNotEmpty) group,
                    ],
                  ),
              ],
              if (fresh && mine.left >= 0) ...[
                const SizedBox(height: NekoSpace.md),
                Text(
                  full ? tr('今天公开的文件已经到上限了，明天再来') : tr('今天还能公开 {count} 个', {'count': mine.left}),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: full ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(
          onPressed: _chosen && !full ? () => Navigator.pop(context, _tag) : null,
          child: Text(fresh ? tr('公开') : tr('保存')),
        ),
      ],
    );
  }
}

const _reportReasons = [
  ('malware', '病毒或恶意软件'),
  ('copyright', '侵权'),
  ('illegal', '违法违规'),
  ('tag', '标签不对'),
  ('other', '其他'),
];

class ReportPublicDialog extends StatefulWidget {
  const ReportPublicDialog({super.key, required this.file});
  final PublicFile file;

  @override
  State<ReportPublicDialog> createState() => _ReportPublicDialogState();
}

class _ReportPublicDialogState extends State<ReportPublicDialog> {
  final _note = TextEditingController();
  String _reason = '';

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('举报这个文件')),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: NekoSpace.md),
            Wrap(
              spacing: NekoSpace.sm,
              runSpacing: NekoSpace.sm,
              children: [
                for (final (id, label) in _reportReasons)
                  ChoiceChip(
                    label: Text(tr(label)),
                    selected: _reason == id,
                    onSelected: (_) => setState(() => _reason = id),
                  ),
              ],
            ),
            const SizedBox(height: NekoSpace.md),
            TextField(
              controller: _note,
              maxLength: 200,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(hintText: tr('补充说明，可以不填')),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(
        onPressed: _reason.isEmpty
            ? null
            : () => Navigator.pop<({String reason, String note})>(context, (reason: _reason, note: _note.text.trim())),
        child: Text(tr('举报')),
      ),
    ],
  );
}
