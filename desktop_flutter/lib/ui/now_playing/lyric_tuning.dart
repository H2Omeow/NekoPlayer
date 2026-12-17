import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/lyric_source.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../neko_theme.dart';
import 'lyric_editor.dart';

/// 歌词从哪来的一句说明；普通歌曲没什么可说的。
String lyricOriginLabel(SongLyric lyric) => switch (lyric.origin) {
  LyricOrigin.normal => '',
  LyricOrigin.aligned => tr('已按视频自动对齐'),
  LyricOrigin.unaligned => tr('没能自动对齐，可以手动调'),
  LyricOrigin.shared =>
    lyric.owned ? tr('你修正过的歌词，已共享') : tr('{name} 修正过的歌词', {'name': lyric.author}),
  LyricOrigin.mine => tr('你修正过的歌词，只在本机'),
};

String lyricOffsetLabel(Duration offset) {
  if (offset == Duration.zero) return tr('没有调整');
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative
      ? tr('提前 {seconds} 秒', {'seconds': seconds})
      : tr('延后 {seconds} 秒', {'seconds': seconds});
}

/// 打开修正歌词的窗口。切歌后还是改原来那首。
Future<void> editLyrics(BuildContext context, PlayerController controller) async {
  final track = controller.current;
  if (track == null) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => LyricEditorDialog(controller: controller, track: track),
  );
}

/// 保存或撤回后说一声结果；[failed] 是失败时放在原因前面的话。
Future<void> runLyricChange(
  BuildContext context,
  Future<void> Function() change, {
  required String done,
  required String failed,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    await change();
    say(done);
  } catch (failure) {
    say('$failed$failure');
  }
}

/// 歌词下面的一行：左边说明来历，右边进入调整。
class LyricFooter extends StatelessWidget {
  const LyricFooter({super.key, required this.controller, required this.onTune});
  final PlayerController controller;
  final VoidCallback onTune;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = [
      lyricOriginLabel(controller.lyricSource),
      if (controller.lyricOffset != Duration.zero) lyricOffsetLabel(controller.lyricOffset),
    ].where((part) => part.isNotEmpty).join(' · ');
    return Row(
      children: [
        Expanded(
          child: Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        TextButton.icon(onPressed: onTune, icon: const Icon(Icons.tune_rounded, size: 18), label: Text(tr('调歌词'))),
      ],
    );
  }
}

/// 调歌词时间：整首提前或延后，或者点正在唱的那句。
class LyricTuningPanel extends StatelessWidget {
  const LyricTuningPanel({super.key, required this.controller, required this.onDone});
  final PlayerController controller;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lyric = controller.lyricSource;
    final offset = controller.lyricOffset;
    final saving = controller.lyricSaving;
    final editable = controller.canEditLyrics;
    final track = controller.current;
    Widget step(String label, int milliseconds) => Tooltip(
      message: lyricOffsetLabel(Duration(milliseconds: milliseconds)),
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          minimumSize: const Size(52, 40),
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
        ),
        onPressed: () => controller.setLyricOffset(offset + Duration(milliseconds: milliseconds)),
        child: Text(label),
      ),
    );
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Material(
          color: theme.colorScheme.surfaceContainerHigh.withValues(alpha: .92),
          borderRadius: BorderRadius.circular(NekoRadius.card),
          child: Padding(
            padding: const EdgeInsets.all(NekoSpace.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(tr('点一下正在唱的那句，歌词就会对到现在'), style: theme.textTheme.bodySmall)),
                    TextButton(onPressed: onDone, child: Text(tr('完成'))),
                  ],
                ),
                const SizedBox(height: NekoSpace.xs),
                Row(
                  children: [
                    step('−0.5', -500),
                    const SizedBox(width: NekoSpace.xs),
                    step('−0.1', -100),
                    Expanded(
                      child: Text(
                        lyricOffsetLabel(offset),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    step('+0.1', 100),
                    const SizedBox(width: NekoSpace.xs),
                    step('+0.5', 500),
                  ],
                ),
                if (editable || offset != Duration.zero)
                  Padding(
                    padding: const EdgeInsets.only(top: NekoSpace.sm),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        if (offset != Duration.zero)
                          TextButton(
                            onPressed: saving ? null : () => controller.setLyricOffset(Duration.zero),
                            child: Text(tr('恢复')),
                          ),
                        if (editable)
                          TextButton(
                            onPressed: saving ? null : () => unawaited(editLyrics(context, controller)),
                            child: Text(tr('修改歌词')),
                          ),
                        if (editable && lyric.owned && track != null)
                          TextButton(
                            onPressed: saving
                                ? null
                                : () => unawaited(
                                    runLyricChange(
                                      context,
                                      () => controller.withdrawLyrics(track),
                                      done: tr('已撤回你的修正'),
                                      failed: tr('没能撤回：'),
                                    ),
                                  ),
                            child: Text(tr('撤回我的修正')),
                          ),
                        if (editable && track != null && (offset != Duration.zero || lyric.origin == LyricOrigin.mine))
                          TextButton(
                            onPressed: saving
                                ? null
                                : () => unawaited(
                                    runLyricChange(
                                      context,
                                      () => controller.saveLyrics(track, controller.lyrics),
                                      done: tr('已保存并共享'),
                                      failed: tr('已存在本机，但没有共享成功：'),
                                    ),
                                  ),
                            child: Text(saving ? tr('正在保存…') : tr('保存并共享')),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
