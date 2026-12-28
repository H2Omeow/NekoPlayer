import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;

import '../../appearance_controller.dart';
import '../../data/account_store.dart';
import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_download.dart';
import '../../video/bili_subtitles.dart';
import '../../video/subtitle_srt.dart';
import '../neko_theme.dart';
import '../widgets/settings_list.dart';
import 'video_feedback.dart';
import 'video_hub.dart';
import 'video_session.dart';

/// 选好要下什么、存到哪里，然后加入下载。
Future<void> downloadBiliVideo(
  BuildContext context,
  VideoHub hub, {
  required BiliVideo video,
  required int cid,
  required String title,
  required int durationSec,
  required List<int> qualities,
  required String Function(int qn) labelOf,
  required int quality,
}) async {
  final initial = await BiliDownloadChoice.loadDefault();
  if (!context.mounted) return;
  final picked = await showDialog<({BiliDownloadChoice choice, int quality})>(
    context: context,
    builder: (_) => VideoDownloadDialog(
      title: title,
      initial: initial,
      qualities: qualities,
      labelOf: labelOf,
      quality: quality,
    ),
  );
  if (picked == null || !context.mounted) return;
  final directory =
      AppearanceScope.maybeOf(context)?.downloadDirectory ??
      await getDirectoryPath(confirmButtonText: tr('下载到此文件夹'));
  if (directory == null || !context.mounted) return;
  if (!await Directory(directory).exists()) {
    if (context.mounted) showVideoToast(context, tr('下载目录不存在。'));
    return;
  }
  hub.downloads.add(
    BiliDownloadTask(
      id: '${DateTime.now().microsecondsSinceEpoch}-${AccountStore.randomHex(4)}',
      video: video,
      cid: cid,
      title: title,
      durationSec: durationSec,
      quality: picked.quality,
      choice: picked.choice,
      directory: directory,
    ),
  );
  if (context.mounted) showVideoToast(context, tr('开始下载，进度在「下载管理」里看'));
}

/// 设置里的「下载视频时一起下载字幕」，改的是下载窗口里的默认选择。
class SubtitleDownloadTile extends StatefulWidget {
  const SubtitleDownloadTile({super.key});

  static String get title => tr('下载视频时一起下载字幕');
  static String get subtitle => tr('有字幕就存成 SRT 文件，没有就跳过');

  @override
  State<SubtitleDownloadTile> createState() => _SubtitleDownloadTileState();
}

class _SubtitleDownloadTileState extends State<SubtitleDownloadTile> {
  bool value = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final saved = await BiliDownloadChoice.loadDefault();
    if (mounted) setState(() => value = saved.subtitles);
  }

  Future<void> _change(bool next) async {
    setState(() => value = next);
    await (await BiliDownloadChoice.loadDefault()).copyWith(subtitles: next).saveAsDefault();
  }

  @override
  Widget build(BuildContext context) => SettingsSwitchTile(
    icon: Icons.closed_caption_outlined,
    title: SubtitleDownloadTile.title,
    subtitle: SubtitleDownloadTile.subtitle,
    value: value,
    onChanged: (next) => unawaited(_change(next)),
  );
}

/// 把 [session] 正显示的字幕存成文件；没在显示时存最合适的那份。
Future<void> saveVideoSubtitle(BuildContext context, VideoSession session) async {
  final video = session.detail?.video ?? session.video;
  final track =
      session.subtitle ?? pickSubtitle([...session.subtitles, ...session.extraSubtitles], session.settings.subtitleLanguage);
  if (video == null || track == null) return;
  final part = session.part;
  final title = session.parts.length > 1 && part != null ? '${video.title} - P${part.page} ${part.title}' : video.title;
  final String text;
  try {
    text = subtitleSrt(track.cues ?? await biliSubtitleCues(session.client, track));
  } catch (_) {
    if (context.mounted) showVideoToast(context, tr('没取到字幕，检查网络后再试'));
    return;
  }
  if (!context.mounted) return;
  final location = await getSaveLocation(
    initialDirectory: AppearanceScope.maybeOf(context)?.downloadDirectory,
    suggestedName: '${videoFileName(title, video.bvid)}.${subtitleSuffix(track)}',
    acceptedTypeGroups: [
      const XTypeGroup(label: 'SRT', extensions: ['srt']),
    ],
  );
  if (location == null) return;
  try {
    await File(location.path).writeAsString(text);
    if (context.mounted) showVideoToast(context, tr('字幕已保存：{name}', {'name': paths.basename(location.path)}));
  } on FileSystemException {
    if (context.mounted) showVideoToast(context, tr('写不进文件，请检查磁盘空间和文件夹权限。'));
  }
}

class VideoDownloadDialog extends StatefulWidget {
  const VideoDownloadDialog({
    super.key,
    required this.title,
    required this.initial,
    required this.qualities,
    required this.labelOf,
    required this.quality,
  });

  final String title;
  final BiliDownloadChoice initial;

  /// 这个账号能看的清晰度，从高到低。
  final List<int> qualities;
  final String Function(int qn) labelOf;
  final int quality;

  @override
  State<VideoDownloadDialog> createState() => _VideoDownloadDialogState();
}

class _VideoDownloadDialogState extends State<VideoDownloadDialog> {
  late BiliDownloadChoice choice = widget.initial;
  late int quality = widget.quality;
  bool remember = false;

  void submit() {
    if (remember) unawaited(choice.saveAsDefault());
    Navigator.pop(context, (choice: choice, quality: quality));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget option(String label, String? hint, bool value, ValueChanged<bool>? onChanged) => CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      title: Text(label, style: theme.textTheme.bodyLarge),
      subtitle: hint == null ? null : Text(hint),
      value: value,
      onChanged: onChanged == null ? null : (next) => setState(() => onChanged(next ?? false)),
    );
    final both = choice.video && choice.audio;
    return AlertDialog(
      title: Text(tr('下载')),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: NekoSpace.sm),
            option(tr('视频'), null, choice.video, (value) => choice = choice.copyWith(video: value)),
            option(tr('音频'), null, choice.audio, (value) => choice = choice.copyWith(audio: value)),
            option(
              tr('字幕'),
              tr('有字幕就存成 SRT 文件，没有就跳过'),
              choice.subtitles,
              (value) => choice = choice.copyWith(subtitles: value),
            ),
            option(
              tr('弹幕'),
              tr('存成 ASS 文件，多数播放器会当字幕自动加载'),
              choice.danmaku,
              (value) => choice = choice.copyWith(danmaku: value),
            ),
            const Divider(),
            option(
              tr('合并成一个视频文件'),
              both ? null : tr('视频和音频都选了才能合并'),
              choice.merging,
              both ? (value) => choice = choice.copyWith(merge: value) : null,
            ),
            if (choice.video && widget.qualities.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
                child: DropdownMenu<int>(
                  label: Text(tr('清晰度')),
                  width: 400,
                  initialSelection: quality,
                  onSelected: (value) => quality = value ?? quality,
                  dropdownMenuEntries: [
                    for (final value in widget.qualities) DropdownMenuEntry(value: value, label: widget.labelOf(value)),
                  ],
                ),
              ),
            const Divider(),
            option(tr('记为默认选择'), tr('不勾选就只用这一次'), remember, (value) => remember = value),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(onPressed: choice.empty ? null : submit, child: Text(tr('下载'))),
      ],
    );
  }
}
