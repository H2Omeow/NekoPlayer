import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../player_controller.dart';
import '../../video/bili_client.dart';
import '../../video/bili_download.dart';
import '../../video/bili_playback.dart';
import '../../video/video_settings.dart';
import 'video_player_page.dart';
import 'video_session.dart';
import 'video_space_page.dart';
import 'video_surface.dart';

/// 视频模块的中枢：各页面共用的接口客户端、设置、正在放的视频，以及「打开视频 / 打开 UP 主页」。
///
/// 也负责和音乐播放器互相让位：谁最后开始播，底部播放条就显示谁，另一个暂停。
class VideoHub extends ChangeNotifier {
  VideoHub({
    BiliClient? client,
    this.music,
    VideoSettingsStore? store,
    this.createSurface = createVideoSurface,
    this.probe = probeBiliStream,
    this.random,
  }) : client = client ?? BiliClient() {
    if (store != null) _attach(store);
    music?.engine.addListener(_onMusic);
    _musicPlaying = music?.engine.playing ?? false;
  }

  final BiliClient client;

  /// 视频下载；离开播放页也接着下。
  late final downloads = BiliDownloads(client);

  /// 音乐播放器；单独测试视频页面时可以没有，这时不显示「当音乐播放」那些入口。
  final PlayerController? music;

  /// 打开音乐的全屏播放器，由主界面接上。
  VoidCallback? openPlayer;
  final VideoSurfaceFactory createSurface;
  final Future<bool> Function(String url) probe;
  final math.Random? random;

  VideoSession? _session;
  Future<VideoSession>? _loading;
  bool _disposed = false;

  VideoSession? get session => _session;
  VideoSettingsStore? get store => _session?.store;

  /// 底部播放条现在该显示视频（为 false 时显示音乐）。
  bool get showVideo => _showVideo && (_session?.active ?? false);
  bool _showVideo = false;
  bool _videoPlaying = false;
  bool _musicPlaying = false;

  /// 正在让音乐停下来：这期间音乐可能刚加载完出声，不能当成用户又点了播放。
  int _pausingMusic = 0;

  final _pages = <Object>{};
  Route<void>? _route;

  /// 播放页还在（可能被 UP 主页盖住）。
  bool get pageOpen => _pages.isNotEmpty;

  /// 播放页就在最上面。
  bool get pageVisible => pageOpen && (_route?.isCurrent ?? true);

  /// 读出视频设置。第一次用到视频功能时才读，不拖慢启动。
  Future<VideoSession> load() => _loading ??= () async {
    final ready = _session;
    if (ready != null) return ready;
    final store = await VideoSettingsStore.open();
    return _session ?? _attach(store);
  }();

  VideoSession _attach(VideoSettingsStore store) {
    final session = VideoSession(
      client: client,
      store: store,
      createSurface: createSurface,
      probe: probe,
      random: random,
    );
    _session = session;
    if (_disposed) {
      session.dispose();
      return session;
    }
    session.addListener(_onSession);
    notifyListeners();
    return session;
  }

  void _onSession() {
    final session = _session;
    if (session == null || _disposed) return;
    final started = session.playing && !_videoPlaying;
    _videoPlaying = session.playing;
    if (started) _takeOver();
    notifyListeners();
  }

  void _takeOver() {
    _showVideo = true;
    final music = this.music;
    if (music == null) return;
    _pausingMusic++;
    unawaited(music.pause().whenComplete(() => _pausingMusic--));
  }

  void _onMusic() {
    final playing = music?.engine.playing ?? false;
    final started = playing && !_musicPlaying;
    _musicPlaying = playing;
    final session = _session;
    if (!started || _pausingMusic > 0 || session == null || !session.active) return;
    _showVideo = false;
    if (pageOpen) {
      unawaited(session.pause());
    } else {
      unawaited(session.close());
    }
    notifyListeners();
  }

  // ==================== 打开页面 ====================

  /// 播放一个视频并打开播放页。[cid]、[start] 用在从历史记录进来时。
  void openVideo(BuildContext context, BiliVideo video, {int? cid, Duration? start}) =>
      unawaited(_open(Navigator.of(context), video, cid: cid, start: start));

  /// 音乐播放器里的「看视频」：从听到的位置接着看第 [page] P。
  Future<void> watchFrom(NavigatorState navigator, BiliVideo video, {required int page, required Duration start}) =>
      _open(navigator, video, page: page, start: start);

  Future<void> _open(NavigatorState navigator, BiliVideo video, {int? cid, int? page, Duration? start}) async {
    final session = _session ?? await load();
    if (_disposed || !navigator.mounted) return;
    _takeOver();
    unawaited(session.open(video, cid: cid, page: page, start: start));
    showPage(navigator);
    notifyListeners();
  }

  /// 把播放页放到最前面。播放页只有一个：已经开着但被别的页面盖住时，挪到最上面。
  void showPage(NavigatorState navigator) {
    final current = _route;
    if (current != null && current.isActive) {
      if (current.isCurrent) return;
      if (current.navigator == navigator) navigator.removeRoute(current);
    }
    final route = MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(hub: this));
    _route = route;
    unawaited(navigator.push(route));
  }

  void openSpace(BuildContext context, int mid, {String name = '', String face = ''}) {
    if (mid <= 0) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoSpacePage(hub: this, mid: mid, name: name, face: face),
        ),
      ),
    );
  }

  /// 播放页挂上和离开时各调一次。
  void attachPage(Object page) => _pages.add(page);

  void detachPage(Object page) {
    _pages.remove(page);
    // 离开时界面树是锁定的，放到之后再通知
    scheduleMicrotask(() {
      if (_disposed || pageOpen) return;
      final session = _session;
      // 返回就是不看了，除非用户要接着放；离开前已经换成放音乐的，视频也不留在后台
      if (session != null && session.active && !(_showVideo && session.settings.keepPlaying)) {
        _showVideo = false;
        unawaited(session.close());
      }
      notifyListeners();
    });
  }

  /// 底部播放条上的关闭：停止并释放播放器，播放条变回音乐。播放页还开着时一起关掉。
  void closeVideo() {
    final session = _session;
    if (session == null) return;
    _showVideo = false;
    final route = _route;
    if (route != null && route.isActive) {
      route.isCurrent ? route.navigator?.pop() : route.navigator?.removeRoute(route);
    }
    unawaited(session.close());
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    downloads.dispose();
    music?.engine.removeListener(_onMusic);
    _session?.removeListener(_onSession);
    _session?.dispose();
    super.dispose();
  }
}
