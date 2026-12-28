import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/library.dart';
import '../../domain/lyric_draft.dart';
import '../../domain/lyric_source.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../video/bili_music.dart' show isBiliSong;
import '../neko_theme.dart';
import '../widgets/paced.dart';
import 'lyric_tuning.dart';

/// 「01:23.4」，编辑时显示用。
String lyricClock(Duration value) {
  final tenths = value.isNegative ? 0 : (value.inMilliseconds / 100).round();
  return '${'${tenths ~/ 600}'.padLeft(2, '0')}:${'${tenths ~/ 10 % 60}'.padLeft(2, '0')}.${tenths % 10}';
}

/// 一句句修正歌词：边听边点时间，字也能改。
class LyricEditorDialog extends StatefulWidget {
  const LyricEditorDialog({super.key, required this.controller, required this.track});
  final PlayerController controller;
  final Track track;

  @override
  State<LyricEditorDialog> createState() => _LyricEditorDialogState();
}

class _LyricEditorDialogState extends State<LyricEditorDialog> {
  static const _rowHeight = 60.0;
  late LyricDraft draft = LyricDraft.of(widget.controller.lyrics);
  late final scroll = ScrollController(
    initialScrollOffset: ((widget.controller.lyricIndex - 2) * _rowHeight).clamp(0, double.infinity).toDouble(),
  );
  bool following = true;
  bool changed = false;
  int? selected;

  /// 粘贴后整份换掉，输入框要重新建。
  int generation = 0;

  PlayerController get controller => widget.controller;
  bool get current => controller.current?.path == widget.track.path;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void change(LyricDraft next) => setState(() {
    draft = next;
    changed = true;
  });

  Future<void> close() async {
    if (changed) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('不保存就离开？')),
          content: Text(tr('刚才的修改会丢失。')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('不保存'))),
            FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('继续修改'))),
          ],
        ),
      );
      if (leave != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> save() async {
    // 本站只收 B 站视频的歌词，别的只能存本机
    final song = widget.track.online;
    final to = song != null && isBiliSong(song) ? await pickLyricSaveTo(context) : LyricSaveTo.device;
    if (to == null || !mounted) return;
    final navigator = Navigator.of(context);
    // 没共享成功时修正也已经存在本机，窗口可以关
    await saveLyricsTo(context, controller, widget.track, draft.toLines(), to);
    if (mounted) navigator.pop();
  }

  Future<void> paste() async {
    final input = TextEditingController();
    final source = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('粘贴歌词')),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('会替换现在的歌词。带时间的 LRC 和纯文字都可以，纯文字要再一句句点时间。')),
              const SizedBox(height: NekoSpace.md),
              TextField(controller: input, autofocus: true, minLines: 8, maxLines: 12),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, input.text), child: Text(tr('替换'))),
        ],
      ),
    );
    // 关闭动画里输入框还在用它，等动画结束再释放
    Future.delayed(const Duration(milliseconds: 500), input.dispose);
    if (source == null || source.trim().isEmpty || !mounted) return;
    generation++;
    selected = null;
    change(LyricDraft.paste(source, controller.position));
  }

  @override
  Widget build(BuildContext context) => PlaybackProgress(
    controller: controller,
    step: const Duration(milliseconds: 100),
    builder: (context) {
      final theme = Theme.of(context);
      final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
      final now = controller.position;
      int? active;
      var latest = Duration.zero;
      for (final item in draft.lines) {
        if (current && item.line.time <= now && item.line.time >= latest) {
          latest = item.line.time;
          active = item.id;
        }
      }
      final saving = controller.lyricSaving;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(close());
        },
        child: Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760, maxHeight: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(NekoSpace.sm, NekoSpace.sm, NekoSpace.lg, 0),
                  child: Row(
                    children: [
                      IconButton(tooltip: tr('关闭'), onPressed: close, icon: const Icon(Icons.close_rounded)),
                      const SizedBox(width: NekoSpace.xs),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr('修正歌词'), style: theme.textTheme.titleMedium),
                            Text(widget.track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                          ],
                        ),
                      ),
                      TextButton(onPressed: paste, child: Text(tr('粘贴歌词'))),
                      const SizedBox(width: NekoSpace.sm),
                      FilledButton(
                        onPressed: saving || draft.toLines().isEmpty ? null : () => unawaited(save()),
                        child: Text(saving ? tr('正在保存…') : tr('保存')),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
                  child: Row(
                    children: [
                      Expanded(child: Text(tr('唱到哪句，就点哪句前面的时间'), style: muted)),
                      Text(tr('后面的歌词一起移动'), style: theme.textTheme.bodyMedium),
                      const SizedBox(width: NekoSpace.sm),
                      Switch(value: following, onChanged: (value) => setState(() => following = value)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    controller: scroll,
                    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: NekoSpace.sm),
                    itemCount: draft.lines.length + 1,
                    itemBuilder: (context, index) {
                      if (index == draft.lines.length) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => change(draft.insertAfter(null, now)),
                            icon: const Icon(Icons.add_rounded),
                            label: Text(tr('在最后加一句')),
                          ),
                        );
                      }
                      final item = draft.lines[index];
                      return _DraftRow(
                        key: ValueKey((generation, item.id)),
                        line: item.line,
                        active: item.id == active,
                        selected: item.id == selected,
                        onSelect: () => setState(() => selected = item.id),
                        onStamp: current
                            ? () {
                                selected = item.id;
                                change(draft.stamp(item.id, controller.position, following: following));
                              }
                            : null,
                        onMove: (by) => change(draft.move(item.id, by, following: following)),
                        onText: (text) => change(draft.edit(item.id, text: text)),
                        onTranslation: (text) => change(draft.edit(item.id, translation: text)),
                        onListen: current ? () => unawaited(controller.seek(item.line.time)) : null,
                        onInsert: () => change(draft.insertAfter(item.id, now)),
                        onRemove: () => change(draft.remove(item.id)),
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
                  child: current
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: tr('后退 5 秒'),
                              onPressed: () {
                                final target = now - const Duration(seconds: 5);
                                unawaited(controller.seek(target.isNegative ? Duration.zero : target));
                              },
                              icon: const Icon(Icons.replay_5_rounded),
                            ),
                            const SizedBox(width: NekoSpace.sm),
                            IconButton.filled(
                              tooltip: controller.playing ? tr('暂停') : tr('播放'),
                              onPressed: () => unawaited(controller.toggle()),
                              icon: Icon(controller.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                            ),
                            const SizedBox(width: NekoSpace.sm),
                            IconButton(
                              tooltip: tr('前进 5 秒'),
                              onPressed: () => unawaited(controller.seek(now + const Duration(seconds: 5))),
                              icon: const Icon(Icons.forward_5_rounded),
                            ),
                            const SizedBox(width: NekoSpace.md),
                            SizedBox(width: 72, child: Text(lyricClock(now), style: theme.textTheme.titleSmall)),
                          ],
                        )
                      : Text(tr('已经切到别的歌，时间先不能点；字还可以改。'), style: muted),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _DraftRow extends StatefulWidget {
  const _DraftRow({
    super.key,
    required this.line,
    required this.active,
    required this.selected,
    required this.onSelect,
    required this.onStamp,
    required this.onMove,
    required this.onText,
    required this.onTranslation,
    required this.onListen,
    required this.onInsert,
    required this.onRemove,
  });

  final LyricLine line;
  final bool active;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback? onStamp;
  final ValueChanged<Duration> onMove;
  final ValueChanged<String> onText;
  final ValueChanged<String> onTranslation;
  final VoidCallback? onListen;
  final VoidCallback onInsert;
  final VoidCallback onRemove;

  @override
  State<_DraftRow> createState() => _DraftRowState();
}

class _DraftRowState extends State<_DraftRow> {
  late final text = TextEditingController(text: widget.line.text);
  late final translation = TextEditingController(text: widget.line.translation);

  @override
  void dispose() {
    text.dispose();
    translation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget field(TextEditingController input, String hint, TextStyle? style, ValueChanged<String> onChanged) => TextField(
      controller: input,
      style: style,
      onTap: widget.onSelect,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: NekoSpace.xs),
      ),
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.all(NekoSpace.xs),
      decoration: BoxDecoration(
        color: widget.selected
            ? colors.surfaceContainerHighest
            : widget.active
            ? colors.surfaceContainerHigh
            : null,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Tooltip(
                message: tr('这句从现在开始'),
                child: TextButton(
                  onPressed: widget.onStamp,
                  child: Text(
                    lyricClock(widget.line.time),
                    style: TextStyle(color: widget.active ? colors.primary : colors.onSurface),
                  ),
                ),
              ),
              const SizedBox(width: NekoSpace.sm),
              Expanded(
                child: Column(
                  children: [
                    field(text, tr('歌词'), theme.textTheme.bodyLarge, widget.onText),
                    if (widget.selected || widget.line.translation.isNotEmpty)
                      field(
                        translation,
                        tr('翻译（可不填）'),
                        theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        widget.onTranslation,
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (widget.selected)
            Row(
              children: [
                TextButton(onPressed: () => widget.onMove(const Duration(milliseconds: -100)), child: const Text('−0.1')),
                TextButton(onPressed: () => widget.onMove(const Duration(milliseconds: 100)), child: const Text('+0.1')),
                TextButton(onPressed: widget.onListen, child: Text(tr('从这句听'))),
                const Spacer(),
                IconButton(tooltip: tr('在后面加一句'), onPressed: widget.onInsert, icon: const Icon(Icons.add_rounded)),
                IconButton(tooltip: tr('删除这句'), onPressed: widget.onRemove, icon: const Icon(Icons.delete_outline_rounded)),
              ],
            ),
        ],
      ),
    );
  }
}
