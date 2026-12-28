import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/social_community.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../social_community.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_controls.dart';
import 'social_images.dart';
import 'social_widgets.dart';

/// 写一条动态。没发出去的内容一直留着，关了再打开还在。
Future<void> showPostDialog(BuildContext context, {required SocialController social, required PlayerController player}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _PostDialog(social: social, player: player),
    );

class _PostDialog extends StatefulWidget {
  const _PostDialog({required this.social, required this.player});
  final SocialController social;
  final PlayerController player;

  @override
  State<_PostDialog> createState() => _PostDialogState();
}

class _PostDialogState extends State<_PostDialog> {
  late final PostDraft draft = widget.social.community.draft;
  late final text = TextEditingController(text: draft.text);
  bool busy = false;
  String? error;

  SocialCommunity get community => widget.social.community;

  @override
  void initState() {
    super.initState();
    text.addListener(typed);
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void typed() {
    if (draft.text == text.text) return;
    setState(() => draft.text = text.text);
  }

  bool get canSend => !busy && !draft.isEmpty && draft.pictures.ready;

  Future<void> send() async {
    if (!canSend) return;
    setState(() {
      busy = true;
      error = null;
    });
    final failure = await community.publish();
    if (!mounted) {
      // 窗口已经关了，内容还留着，说一声
      if (failure != null) widget.social.onSnack?.call(tr('动态没发出去：{reason}', {'reason': failure}));
      return;
    }
    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      busy = false;
      error = failure;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([draft.pictures, widget.player]),
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final pictures = draft.pictures;
      return AlertDialog(
        title: Text(tr('发动态')),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SendOnEnter(
                controller: text,
                enter: false,
                onSend: () => unawaited(send()),
                child: TextField(
                  controller: text,
                  autofocus: true,
                  // 选完图、选完谁能看，还能接着打字和按 Ctrl+回车
                  onTapOutside: (_) {},
                  readOnly: busy,
                  minLines: 4,
                  maxLines: 10,
                  maxLength: 1000,
                  decoration: InputDecoration(
                    hintText: tr('写点什么…'),
                    helperText: tr('Ctrl+回车发布'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: NekoSpace.md),
              PictureStrip(
                pictures: pictures,
                locked: busy,
                onAdd: () => unawaited(pickInto(pictures, widget.social.onSnack)),
              ),
              if (pictures.failed) ...[
                const SizedBox(height: NekoSpace.xs),
                Text(tr('有图片没传成，重试或者去掉它才能发布。'), style: TextStyle(color: colors.error)),
              ],
              const SizedBox(height: NekoSpace.md),
              _song(context),
              const SizedBox(height: NekoSpace.lg),
              SocialChoice(
                title: tr('谁能看到'),
                options: [for (final value in postAudiences) (value, audienceLabel(value))],
                selected: community.audience,
                onSelect: busy ? null : (value) => setState(() => draft.audience = value),
              ),
              if (error != null) ...[
                const SizedBox(height: NekoSpace.md),
                Text(error!, style: TextStyle(color: colors.error)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.of(context).pop(), child: Text(tr('关闭'))),
          FilledButton(
            onPressed: canSend ? () => unawaited(send()) : null,
            child: busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tr('发布')),
          ),
        ],
      );
    },
  );

  Widget _song(BuildContext context) {
    if (draft.song case final song?) {
      return SongLine(
        song: {'nm': song.title, 'ar': song.artist},
        track: song,
        trailing: IconButton(
          tooltip: tr('不带这首歌'),
          onPressed: busy ? null : () => setState(() => draft.song = null),
          icon: const Icon(Icons.close_rounded, size: 18),
        ),
      );
    }
    final current = widget.player.current;
    final online = current?.online != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          onPressed: busy || !online ? null : () => setState(() => draft.song = current),
          icon: const Icon(Icons.music_note_rounded, size: 18),
          label: Text(tr('带上正在播放的歌')),
        ),
        if (current != null && !online)
          Padding(
            padding: const EdgeInsets.only(top: NekoSpace.xs),
            child: Text(tr('正在放的是本机的歌，别人放不了，不能带上。'), style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}
