import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../domain/library.dart';
import '../../festival/festival_clock.dart';
import '../../festival/midnight_show.dart';
import '../../player_controller.dart';
import '../../video/bili_client.dart';
import '../video/video_hub.dart';
import '../video/video_session.dart';

/// 从头看 [video]。不管上次看到哪里，也不提示「已跳到上次看到的」。
Future<void> watchMidnightVideo(VideoHub hub, NavigatorState navigator, MidnightVideo video) => _watch(
  hub,
  navigator,
  BiliVideo(bvid: video.bvid, aid: 0, title: video.title, cover: '', upName: video.artist),
);

Future<void> _watch(VideoHub hub, NavigatorState navigator, BiliVideo video) async {
  hub.closePlayer?.call();
  // 白天看过的同一个视频还留着时，播放地址可能已经过期了，关掉重新打开
  if (hub.session case final session? when session.video?.bvid == video.bvid) unawaited(session.close());
  await hub.watchFrom(navigator, video, page: 1, start: Duration.zero);
}

/// 零点的视频，在软件自己的视频页里放。
class MidnightVideoPlayer extends MidnightPlayer {
  MidnightVideoPlayer(this.hub, this.navigator, this.video);

  final VideoHub hub;
  final NavigatorState? Function() navigator;
  final MidnightVideo video;
  bool _opened = false;

  VideoSession? get _session => hub.session?.video?.bvid == video.bvid ? hub.session : null;

  /// 视频要先取地址、缓冲，得提前一点打开。
  @override
  Duration get early => const Duration(seconds: 3);
  @override
  double get rate => hub.store?.settings.rate ?? 1;

  /// 倍速存在视频设置里，早点读出来才说得准几点开始。
  @override
  Duration get prepareAhead => const Duration(days: 8);

  @override
  Duration? get position => switch (_session) {
    final session? when session.playing && !session.buffering && session.position > Duration.zero => session.livePosition,
    _ => null,
  };

  @override
  bool get failed => _session?.error != null;
  @override
  bool get abandoned => _opened && _session == null;

  @override
  Future<void> prepare() => hub.load();

  @override
  Future<void> open(Duration start) async {
    final navigator = this.navigator();
    if (navigator == null) throw StateError('No place to show the video');
    await watchMidnightVideo(hub, navigator, video);
    _opened = true;
  }

  @override
  Future<void> hold() async => _session?.pause();
  @override
  Future<void> go() async => _session?.play();
  @override
  Future<void> seek(Duration position) async => _session?.seek(position);

  /// 视频没了就搜一个同名的，从头放。
  @override
  Future<bool> rescue() async {
    final navigator = this.navigator();
    final found = (await hub.client.search('${video.artist} ${video.title}'))
        .where(
          (item) =>
              item.bvid != video.bvid &&
              item.title.contains(video.artist) &&
              item.title.contains(video.title) &&
              item.durationSec >= 120 &&
              item.durationSec <= 300,
        )
        .firstOrNull;
    if (found == null || navigator == null) return false;
    await _watch(hub, navigator, found);
    return true;
  }
}

/// 自己选的歌：插到正在放的那首后面，切过去放，列表里别的歌不动。
class MidnightSongPlayer extends MidnightPlayer {
  MidnightSongPlayer(this.player, this.track);

  final PlayerController player;
  final Track track;
  Duration _start = Duration.zero;
  bool _opened = false;
  bool _failed = false;

  bool get _mine => player.current?.path == track.path;

  @override
  double get rate => player.rate;

  @override
  Duration? get position {
    final engine = player.engine;
    return _mine && engine.playing && !engine.buffering && engine.position > _start ? engine.livePosition : null;
  }

  @override
  bool get failed => _failed;
  @override
  bool get abandoned => _opened && !_failed && !_mine;

  /// 取过一次地址，歌就会存进缓存，到点马上能出声。
  @override
  Future<void> prepare() async {
    if (track.online case final song?) await player.onlineSource?.resolve(song, preferred: player.preferredQuality);
  }

  @override
  Future<void> open(Duration start) async {
    final queue = player.queue;
    final index = player.current == null ? -1 : player.queueIndex;
    final next = (index + 1).clamp(0, queue.length);
    _start = start;
    await player.playFrom([...queue.take(next), track, ...queue.skip(next)], next, start);
    _opened = true;
    if (_mine) return;
    // 原来那首还在放；原因由外面说一次就够了
    _failed = true;
    player.dismissError();
  }

  @override
  Future<void> hold() => player.pause();
  @override
  Future<void> go() => player.resume();
  @override
  Future<void> seek(Duration position) => player.seek(position);
}
