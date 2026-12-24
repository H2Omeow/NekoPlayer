import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/library.dart';
import '../../domain/online_music.dart';
import '../../i18n/tr.dart';
import '../../playlist_publisher.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_widgets.dart';

/// 把自己的歌单公开给别人看，或者取消公开。
Future<void> showPublishPlaylistDialog(
  BuildContext context, {
  required SocialController social,
  required LocalPlaylist playlist,
}) => showDialog<void>(
  context: context,
  builder: (_) => _PublishDialog(social: social, playlist: playlist),
);

class _PublishDialog extends StatefulWidget {
  const _PublishDialog({required this.social, required this.playlist});
  final SocialController social;
  final LocalPlaylist playlist;

  @override
  State<_PublishDialog> createState() => _PublishDialogState();
}

class _PublishDialogState extends State<_PublishDialog> {
  final description = TextEditingController();
  bool ready = false;
  bool busy = false;
  String? error;

  SocialController get social => widget.social;
  PlaylistPublisher get playlists => social.playlists;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    description.dispose();
    super.dispose();
  }

  /// 先问清楚现在公开着没有、给谁看，再让人改。
  Future<void> load() => run(() async {
    if (playlists.published == null) await playlists.reload();
    if (social.preferences == null) await social.loadPreferences();
    if (social.preferences == null) throw MusicSearchException(social.preferencesError ?? tr('操作未完成，请稍后重试。'));
    description.text = playlists.published?[widget.playlist.id]?.description ?? '';
    ready = true;
  });

  Future<bool> run(Future<void> Function() work) async {
    setState(() {
      busy = true;
      error = null;
    });
    String? failure;
    try {
      await work();
    } catch (error) {
      failure = socialFailure(error);
    }
    if (mounted) {
      setState(() {
        busy = false;
        error = failure;
      });
    }
    return failure == null;
  }

  Future<void> finish(Future<void> Function() work, String done) async {
    if (!await run(work) || !mounted) return;
    Navigator.of(context).pop();
    social.onSnack?.call(done);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([social, playlists]),
    builder: (context, _) {
      final published = playlists.published?.containsKey(widget.playlist.id) ?? false;
      final songs = playlists.songsOf(widget.playlist).length;
      final left = widget.playlist.paths.length - songs;
      final text = Theme.of(context).textTheme;
      return AlertDialog(
        title: Text(published ? tr('已公开的歌单') : tr('公开歌单')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                published
                    ? tr('「{name}」正在公开，你在歌单里做的改动会自动更新过去。', {'name': widget.playlist.name})
                    : tr('公开后，「{name}」会出现在你的主页和动态里，看得到的人可以播放，也可以存成自己的歌单。', {
                        'name': widget.playlist.name,
                      }),
              ),
              if (left > 0) ...[
                const SizedBox(height: NekoSpace.sm),
                Text(
                  tr('只包含其中 {songs} 首在线歌曲，另外 {left} 首不会公开。', {'songs': '$songs', 'left': '$left'}),
                  style: text.bodySmall,
                ),
              ],
              if (ready) ...[
                const SizedBox(height: NekoSpace.lg),
                TextField(
                  controller: description,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(hintText: tr('介绍一下这个歌单（可选）'), border: const OutlineInputBorder()),
                ),
                const SizedBox(height: NekoSpace.sm),
                SocialChoice(
                  title: tr('谁能看到'),
                  description: tr('对你公开的所有歌单都生效'),
                  options: visibilityChoices(),
                  selected: social.preferences?.of('playlists'),
                  onSelect: busy || social.savingPreferences
                      ? null
                      : (value) => unawaited(social.setPreference('playlists', value)),
                ),
              ] else if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: NekoSpace.lg),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (error != null) ...[
                const SizedBox(height: NekoSpace.md),
                Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('关闭'))),
          if (!ready && !busy)
            FilledButton(onPressed: load, child: Text(tr('重试')))
          else if (ready) ...[
            if (published)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                onPressed: busy
                    ? null
                    : () => finish(() => playlists.unpublish(widget.playlist.id), tr('已取消公开')),
                child: Text(tr('取消公开')),
              ),
            FilledButton(
              onPressed: busy || (!published && songs == 0)
                  ? null
                  : () => finish(
                      () => playlists.publish(widget.playlist, description: description.text.trim()),
                      published ? tr('已保存') : tr('歌单已公开'),
                    ),
              child: Text(published ? tr('保存') : tr('公开')),
            ),
          ],
        ],
      );
    },
  );
}
