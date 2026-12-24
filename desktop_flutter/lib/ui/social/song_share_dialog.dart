import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/library.dart';
import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';

/// 生成一首歌的分享链接。[isCurrent] 是正在放的歌，可以带上歌词和进度。
Future<void> showSongShareDialog(
  BuildContext context, {
  required SocialController social,
  required Track track,
  required bool isCurrent,
  String lyric = '',
  Duration position = Duration.zero,
  Duration duration = Duration.zero,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ShareDialog(
    social: social,
    track: track,
    lyric: isCurrent ? lyric : '',
    progress: isCurrent && duration > Duration.zero
        ? SocialProgress(positionMs: position.inMilliseconds, durationMs: duration.inMilliseconds)
        : null,
  ),
);

class _ShareDialog extends StatefulWidget {
  const _ShareDialog({required this.social, required this.track, required this.lyric, required this.progress});
  final SocialController social;
  final Track track;
  final String lyric;
  final SocialProgress? progress;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  final message = TextEditingController();
  bool showSharer = true;
  bool cover = true;
  bool album = false;
  bool withLyric = false;
  bool withProgress = false;
  bool busy = false;
  String? failure;
  SocialShare? share;

  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  Future<void> create() async {
    setState(() {
      busy = true;
      failure = null;
    });
    SocialShare? result;
    String? reason;
    try {
      result = await widget.social.createShare(
        widget.track,
        message: message.text.trim(),
        options: ShareOptions(
          showSharer: showSharer,
          cover: cover,
          album: album,
          lyric: withLyric,
          progress: withProgress,
        ),
        lyric: widget.lyric,
        progress: widget.progress,
      );
    } catch (error) {
      reason = socialFailure(error);
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      share = result;
      failure = reason;
    });
  }

  Widget option(String title, bool value, void Function(bool value) set) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    value: value,
    onChanged: busy ? null : (next) => setState(() => set(next)),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final track = widget.track;
    return AlertDialog(
      title: Text(tr('分享歌曲')),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Artwork(track: track, size: 52),
                  const SizedBox(width: NekoSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(
                          '${track.artist} · ${platformLabel(track)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: NekoSpace.md),
              if (share == null) ..._options() else ..._result(context, share!),
              if (failure != null) Text(failure!, style: TextStyle(color: colors.error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: Text(tr('关闭')),
        ),
        if (share == null)
          FilledButton(
            onPressed: busy ? null : create,
            child: busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tr('生成分享链接')),
          ),
      ],
    );
  }

  List<Widget> _options() => [
    TextField(
      controller: message,
      maxLength: 200,
      maxLines: 3,
      decoration: InputDecoration(hintText: tr('写一句留言（可选）'), border: const OutlineInputBorder()),
    ),
    option(tr('显示分享者身份'), showSharer, (value) => showSharer = value),
    option(tr('包含封面'), cover, (value) => cover = value),
    option(tr('包含专辑名'), album, (value) => album = value),
    if (widget.lyric.isNotEmpty) option(tr('包含当前歌词片段'), withLyric, (value) => withLyric = value),
    if (widget.progress != null) option(tr('包含播放进度'), withProgress, (value) => withProgress = value),
  ];

  List<Widget> _result(BuildContext context, SocialShare share) => [
    Text(tr('分享链接已生成'), style: TextStyle(color: Theme.of(context).colorScheme.primary)),
    const SizedBox(height: NekoSpace.xs),
    SelectableText(share.url, style: Theme.of(context).textTheme.bodySmall),
    const SizedBox(height: NekoSpace.sm),
    Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      children: [
        OutlinedButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: share.url));
            widget.social.onSnack?.call(tr('已复制链接'));
          },
          icon: const Icon(Icons.copy_rounded),
          label: Text(tr('复制')),
        ),
        OutlinedButton.icon(
          onPressed: () => launchUrl(Uri.parse(share.url), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new_rounded),
          label: Text(tr('打开分享页')),
        ),
        if (widget.social.active != null)
          OutlinedButton.icon(
            onPressed: () async {
              if (await widget.social.sendSong(widget.track) && context.mounted) Navigator.of(context).pop();
            },
            icon: const Icon(Icons.send_rounded),
            label: Text(tr('发到当前会话')),
          ),
      ],
    ),
  ];
}
