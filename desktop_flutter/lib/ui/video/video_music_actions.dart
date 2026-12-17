import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/library.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../video/bili_client.dart';
import '../../video/bili_music.dart';
import '../neko_theme.dart';
import '../playlist_picker.dart';
import 'video_hub.dart';

/// 这些是存在软件里的歌单和收藏，和 B 站账号的收藏夹是两回事，菜单里要说清楚。
String get videoMusicHint => tr('存在 NekoPlayer 的歌单和收藏里，和 B 站收藏夹无关');

void _toast(ScaffoldMessengerState? messenger, String message) => messenger
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

/// 视频当音乐用的几个动作。
extension VideoMusicActions on VideoHub {
  /// 视频对应的歌。分 P 名要向 B 站问一次；问不到时先按单 P 存，不影响播放。
  Future<List<Track>> tracksOf(BiliVideo video, {bool allParts = false}) async {
    try {
      final detail = session?.detail?.video.bvid == video.bvid ? session!.detail! : await client.detail(video.bvid);
      final parts = detail.interactive ? detail.pages.take(1).toList() : detail.pages;
      if (parts.isEmpty) return [biliTrack(detail.video)];
      return [
        for (final part in allParts ? parts : parts.take(1))
          biliTrack(detail.video, part: part, multiPart: parts.length > 1),
      ];
    } catch (_) {
      return [biliTrack(video)];
    }
  }

  /// 正在看的这一 P 对应的歌。
  Track? get currentTrack {
    final session = this.session;
    final detail = session?.detail;
    if (session == null || detail == null) return null;
    return biliTrack(detail.video, part: session.part, multiPart: !detail.interactive && session.parts.length > 1);
  }

  /// 「听视频」：从当前进度接着放音频，视频停掉，放起来后打开全屏播放器。
  Future<void> listen(BuildContext context) async {
    final track = currentTrack;
    final music = this.music;
    final session = this.session;
    if (track == null || music == null || session == null) return;
    final at = session.position;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
    await session.close();
    // 取播放地址要等一下，先说一声在做什么
    _toast(messenger, tr('正在转为音乐播放…'));
    await music.playFrom([track], 0, at);
    if (music.current?.path == track.path) {
      messenger?.hideCurrentSnackBar();
      openPlayer?.call();
    } else {
      _toast(messenger, music.error ?? tr('播放失败'));
    }
  }

  /// 正在放的视频能不能转成音乐；互动视频要看画面选剧情，不行。
  bool get canContinueAsMusic {
    final session = this.session;
    return music != null && session?.detail != null && !session!.interactive;
  }

  /// 点了底部播放条里的视频：从当前位置转成音乐接着放，暂停着的就保持暂停。
  /// 只是想打开播放器，所以不清空原来的播放列表，插在正在放的歌后面。
  /// 放不出来时视频照旧，返回 false。
  Future<bool> continueAsMusic() async {
    final music = this.music;
    final session = this.session;
    final detail = session?.detail;
    if (music == null || session == null || detail == null || !canContinueAsMusic) return false;
    final parts = session.parts;
    final tracks = [
      for (final part in parts) biliTrack(detail.video, part: part, multiPart: parts.length > 1),
    ];
    if (tracks.isEmpty) return false;
    final playing = session.playing;
    final target = tracks[session.partIndex.clamp(0, tracks.length - 1)];
    final (queue, index) = insertIntoQueue(music.queue, music.queueIndex, tracks, target);
    // 停在片尾时从头放，不然一打开就跳到下一首
    final ended = session.duration > Duration.zero && session.position >= session.duration;
    final at = ended ? Duration.zero : session.position;
    await session.pause();
    await music.playFrom(queue, index, at, play: playing);
    if (music.current?.path != target.path) {
      if (playing && session.active && !session.playing) await session.toggle();
      return false;
    }
    closeVideo();
    return true;
  }

  Future<void> playAsMusic(BuildContext context, BiliVideo video) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final tracks = await tracksOf(video, allParts: true);
    _toast(messenger, tr('正在当音乐播放：{title}', {'title': video.title}));
    await music?.play(tracks, 0);
  }

  Future<void> playAllAsMusic(List<BiliVideo> videos) async {
    if (videos.isEmpty) return;
    await music?.play([for (final video in videos) biliTrack(video)], 0);
  }

  Future<void> enqueueTracks(BuildContext context, Future<List<Track>> loading) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final tracks = await loading;
    await music?.enqueueAll(tracks);
    _toast(messenger, tracks.length == 1 ? tr('已加入播放列表') : tr('已把 {count} 个分 P 加入播放列表', {'count': tracks.length}));
  }

  Future<void> addToPlaylist(BuildContext context, Future<List<Track>> loading) async {
    final tracks = await loading;
    if (!context.mounted || music == null || tracks.isEmpty) return;
    await showPlaylistPicker(context, music!, tracks.first);
  }

  void toggleFavoriteTrack(BuildContext context, Track track) {
    final PlayerController? music = this.music;
    if (music == null) return;
    music.toggleFavorite(track);
    _toast(
      ScaffoldMessenger.maybeOf(context),
      music.favorites.contains(track.path) ? tr('已收藏到 NekoPlayer 的「我喜欢」') : tr('已从 NekoPlayer 的「我喜欢」移除'),
    );
  }
}

/// 把 [tracks] 插到正在放的那首后面，返回新列表和 [target] 的位置。
/// [target] 已经在列表里时直接用原来的，不会越点越多。
(List<Track>, int) insertIntoQueue(List<Track> queue, int current, List<Track> tracks, Track target) {
  final known = queue.indexWhere((track) => track.path == target.path);
  if (known >= 0) return (List.of(queue), known);
  final paths = {for (final track in queue) track.path};
  final fresh = [
    for (final track in tracks)
      if (!paths.contains(track.path)) track,
  ];
  final at = queue.isEmpty ? 0 : (current + 1).clamp(0, queue.length);
  return ([...queue.take(at), ...fresh, ...queue.skip(at)], at + fresh.indexOf(target));
}

PopupMenuEntry<VoidCallback> musicMenuItem(BuildContext context, IconData icon, String label, VoidCallback run) =>
    PopupMenuItem(
      value: run,
      height: 42,
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: NekoSpace.md),
          Flexible(child: Text(label)),
        ],
      ),
    );

PopupMenuEntry<VoidCallback> musicMenuHint(BuildContext context) => PopupMenuItem(
  enabled: false,
  height: 34,
  child: Text(
    videoMusicHint,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
  ),
);

/// 视频卡片上右键或长按弹出的菜单。
Future<void> showVideoMenu(BuildContext context, VideoHub hub, BiliVideo video, Offset position) async {
  if (hub.music == null || video.bvid.isEmpty) return;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final at = overlay.globalToLocal(position);
  final run = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, overlay.size.width - at.dx, overlay.size.height - at.dy),
    constraints: const BoxConstraints(minWidth: 200, maxWidth: 340),
    items: [
      musicMenuItem(context, Icons.headphones_outlined, tr('当音乐播放'), () => unawaited(hub.playAsMusic(context, video))),
      musicMenuItem(
        context,
        Icons.playlist_play_rounded,
        tr('加入播放列表'),
        () => unawaited(hub.enqueueTracks(context, hub.tracksOf(video))),
      ),
      musicMenuItem(
        context,
        Icons.playlist_add_rounded,
        tr('添加到歌单…'),
        () => unawaited(hub.addToPlaylist(context, hub.tracksOf(video))),
      ),
      if (video.upMid > 0)
        musicMenuItem(
          context,
          Icons.person_outline,
          tr('查看 UP 主主页'),
          () => hub.openSpace(context, video.upMid, name: video.upName, face: video.upFace),
        ),
      musicMenuHint(context),
    ],
  );
  run?.call();
}
