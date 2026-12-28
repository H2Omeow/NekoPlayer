import 'dart:async';

import 'package:flutter/material.dart';

import '../../asr/lyric_maker.dart';
import '../../domain/library.dart';
import '../../domain/lyric_source.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../lyric_request.dart';
import '../neko_theme.dart';
import 'lyric_editor.dart';

/// 歌词从哪来的一句说明；普通歌曲没什么可说的。
String lyricOriginLabel(SongLyric lyric) => switch (lyric.origin) {
  LyricOrigin.normal => '',
  LyricOrigin.subtitle => tr('来自 B 站字幕'),
  LyricOrigin.aligned => tr('已按视频自动对齐'),
  LyricOrigin.unaligned => tr('没能自动对齐，可以手动调'),
  LyricOrigin.shared =>
    lyric.owned ? tr('你修正过的歌词，已共享') : tr('{name} 修正过的歌词', {'name': lyric.author}),
  LyricOrigin.synced => tr('你修正过的歌词，已同步到账号'),
  LyricOrigin.mine => tr('你修正过的歌词，只在本机'),
  LyricOrigin.generated => tr('自动生成，可能有错'),
};

String lyricOffsetLabel(Duration offset) {
  if (offset == Duration.zero) return tr('没有调整');
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative
      ? tr('提前 {seconds} 秒', {'seconds': seconds})
      : tr('延后 {seconds} 秒', {'seconds': seconds});
}

String lyricChoiceLabel(LyricChoice choice) => switch (choice) {
  LyricChoice.subtitle => tr('B 站字幕'),
  LyricChoice.matched => tr('网易云歌词'),
  LyricChoice.corrected => tr('修正过的歌词'),
  LyricChoice.generated => tr('自动生成'),
};

/// 换歌词来源；没换成就说明原因。
Future<void> chooseLyricSource(BuildContext context, PlayerController controller, LyricChoice choice) async {
  final track = controller.current;
  if (track == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    if (await controller.chooseLyrics(track, choice)) return;
    final maker = LyricMaker.instance;
    if (choice == LyricChoice.generated && maker != null) {
      if (context.mounted) await requestLyrics(context, maker, LyricJob(track, choose: true));
      return;
    }
    say(switch (choice) {
      LyricChoice.subtitle => tr('这个视频没有 B 站字幕'),
      LyricChoice.matched => tr('没有在网易云找到这首歌的歌词'),
      LyricChoice.corrected => tr('还没有人修正过这个视频的歌词'),
      LyricChoice.generated => tr('还没有生成过'),
    });
  } on TimeoutException {
    say(tr('没能取到歌词：{reason}', {'reason': tr('网络异常')}));
  } catch (failure) {
    say(tr('没能取到歌词：{reason}', {'reason': '$failure'}));
  }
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

/// 问这份歌词存到哪；取消时是 null。
Future<LyricSaveTo?> pickLyricSaveTo(BuildContext context) => showDialog<LyricSaveTo>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(tr('这份歌词存到哪？')),
    children: [
      for (final (to, icon, title, detail) in [
        (LyricSaveTo.device, Icons.computer_rounded, tr('只存本机'), tr('只在这台设备上用')),
        (LyricSaveTo.account, Icons.cloud_upload_outlined, tr('同步到本站账号'), tr('登录同一账号的设备都能用，别人看不到')),
        (LyricSaveTo.everyone, Icons.public_rounded, tr('共享给所有人'), tr('播放同一个视频的人都能用，会显示你的名字')),
      ])
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl),
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(detail),
          onTap: () => Navigator.pop(context, to),
        ),
    ],
  ),
);

/// 保存到选好的地方并说明结果；没传成功时修正也已经存在本机。
Future<void> saveLyricsTo(
  BuildContext context,
  PlayerController controller,
  Track track,
  List<LyricLine> lines,
  LyricSaveTo to,
) => runLyricChange(
  context,
  () => controller.saveLyrics(track, lines, to),
  done: switch (to) {
    LyricSaveTo.device => tr('已保存，只在本机使用'),
    LyricSaveTo.account => tr('已同步到本站账号，换设备也能用'),
    LyricSaveTo.everyone => tr('已保存并共享'),
  },
  failed: to == LyricSaveTo.account ? tr('已存在本机，但没有同步成功：') : tr('已存在本机，但没有共享成功：'),
);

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
    final sharable = controller.canShareLyrics;
    final track = controller.current;
    final maker = LyricMaker.instance;
    final job = track == null ? null : maker?.jobFor(lyricKey(track));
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
                if (sharable) ...[
                  const SizedBox(height: NekoSpace.md),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: NekoSpace.sm,
                    runSpacing: NekoSpace.xs,
                    children: [
                      Text(
                        controller.lyricLoading ? tr('正在找歌词…') : tr('歌词来源'),
                        style: theme.textTheme.labelLarge,
                      ),
                      for (final choice in LyricChoice.values)
                        if (choice != LyricChoice.generated || maker?.supported == true) ChoiceChip(
                          label: Text(lyricChoiceLabel(choice)),
                          selected: lyric.origin.choice == choice,
                          onSelected: saving || controller.lyricLoading
                              ? null
                              : (selected) {
                                  if (selected) unawaited(chooseLyricSource(context, controller, choice));
                                },
                        ),
                    ],
                  ),
                  if (maker != null && job != null) ...[
                    const SizedBox(height: NekoSpace.md),
                    LyricJobProgress(maker: maker, job: job),
                  ],
                ],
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
                        if (lyric.origin == LyricOrigin.generated && track != null)
                          TextButton(
                            onPressed: saving ? null : () => unawaited(controller.removeGeneratedLyrics(track)),
                            child: Text(tr('删掉这份')),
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
                        if (editable &&
                            track != null &&
                            (offset != Duration.zero ||
                                sharable &&
                                    (lyric.origin == LyricOrigin.mine ||
                                        lyric.origin == LyricOrigin.synced ||
                                        lyric.origin == LyricOrigin.generated)))
                          TextButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    final lines = controller.lyrics;
                                    final to = sharable ? await pickLyricSaveTo(context) : LyricSaveTo.device;
                                    if (to != null && context.mounted) {
                                      await saveLyricsTo(context, controller, track, lines, to);
                                    }
                                  },
                            child: Text(saving ? tr('正在保存…') : tr('保存…')),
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
