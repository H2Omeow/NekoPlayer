import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../stats/stats_center.dart';
import '../../desktop_integration.dart';
import '../../domain/library.dart';
import '../../player_controller.dart';
import '../../video/bili_client.dart';
import '../../video/bili_download.dart';
import '../../video/bili_playback.dart';
import '../../video/video_local_store.dart';
import '../../video/video_settings.dart';
import 'live/live_room_page.dart';
import 'live/live_session.dart';
import 'video_home_feed.dart';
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
    music?.engine.status.addListener(_onMusic);
    _musicPlaying = _musicSounds;
  }

  final BiliClient client;

  /// 视频首页的内容，切到别的页面也留着。
  late final home = VideoHomeFeed(client);

  /// 视频下载；离开播放页也接着下。
  late final downloads = BiliDownloads(client);

  /// 不想看的视频和上次的弹幕样式；第一次用到时才读。
  late final local = VideoLocalStore();

  /// 音乐播放器；单独测试视频页面时可以没有，这时不显示「当音乐播放」那些入口。
  final PlayerController? music;

  /// 打开和收起音乐的全屏播放器，由主界面接上。
  VoidCallback? openPlayer;
  VoidCallback? closePlayer;
  final VideoSurfaceFactory createSurface;
  final Future<bool> Function(String url) probe;
  final math.Random? random;

  VideoSession? _session;
  Future<VideoSession>? _loading;
  bool _disposed = false;

  VideoSession? get session => _session;
  VideoSettingsStore? get store => _session?.store;

  /// 底部播放条现在该显示视频（为 false 时显示音乐）。
  bool get showVideo => _showVideo && (_live != null || (_session?.active ?? false));
  bool _showVideo = false;
  bool _videoPlaying = false;
  bool _musicPlaying = false;

  /// 音乐真的在放：还在打开的那首可能放不了，不能让它先把视频停掉。
  bool get _musicSounds => switch (music?.engine) {
    null => false,
    final engine => engine.playing && !engine.loading,
  };

  /// 媒体键、系统媒体面板和托盘这时该控制的视频。
  VideoRemote? get remote => _mv ?? (!showVideo ? null : _live == null ? _remote : _liveRemote);
  VideoRemote? _remote;
  VideoRemote? _mv;

  /// 网易云、酷狗的 MV 在自己的页面里放：开始、暂停和关掉（null）时告诉一声。
  void controlMv(VideoRemote? mv) {
    if (_disposed) return;
    _mv = mv;
    notifyListeners();
  }

  /// 正在让音乐停下来：这期间音乐可能刚加载完出声，不能当成用户又点了播放。
  int _pausingMusic = 0;

  /// 正在把声音交给音乐：一方停下、另一方出声都是安排好的，互相让位的规则先停用。
  bool _handingOver = false;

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
    _remote = _SessionRemote(session);
    if (_disposed) {
      session.dispose();
      return session;
    }
    session.addListener(_onSession);
    StatsCenter.current?.followVideo(session);
    notifyListeners();
    return session;
  }

  void _onSession() {
    final session = _session;
    if (session == null || _disposed) return;
    final started = session.playing && !_videoPlaying;
    _videoPlaying = session.playing;
    if (started && !_handingOver) _takeOver();
    notifyListeners();
  }

  void _takeOver() {
    _showVideo = true;
    final music = this.music;
    if (music == null) return;
    music.cancelIncoming();
    _pausingMusic++;
    unawaited(music.pause().whenComplete(() => _pausingMusic--));
  }

  void _onMusic() {
    final playing = _musicSounds;
    final started = playing && !_musicPlaying;
    _musicPlaying = playing;
    final session = _session;
    if (!started || _handingOver || _pausingMusic > 0) return;
    if (_live case final live?) {
      _showVideo = false;
      _livePages.isEmpty ? _closeLive() : unawaited(live.pause());
      notifyListeners();
      return;
    }
    if (session == null || !session.active) return;
    _showVideo = false;
    if (pageOpen) {
      unawaited(session.pause());
    } else {
      unawaited(session.close());
    }
    notifyListeners();
  }

  /// 把正在放的视频换成音乐播放器里的 [queue] 第 [index] 首：马上打开播放器，声音一直不断。
  /// 音乐放不出来时收起播放器，视频照旧放着，返回 false。
  Future<bool> switchToMusic(List<Track> queue, int index) async {
    final music = this.music;
    final session = _session;
    final video = session?.video;
    if (music == null || session == null || video == null || _handingOver) return false;
    _handingOver = true;
    session.leaving = true;
    _showVideo = false;
    final handing = music.takeOver(queue, index, _SessionSound(session));
    notifyListeners();
    openPlayer?.call();
    final done = await handing;
    _handingOver = false;
    final again = _watchingAgain;
    _watchingAgain = false;
    if (_disposed) return done;
    if (done || !session.active) {
      closeVideo();
    } else if (session.video?.bvid == video.bvid) {
      session.leaving = false;
      _showVideo = true;
      if (!again) closePlayer?.call();
      notifyListeners();
    }
    return done;
  }

  /// 还没换完就点了「看视频」：视频一直没停，直接回到播放页。
  bool _watchingAgain = false;

  // ==================== 打开页面 ====================

  /// 播放一个视频并打开播放页。[cid]、[start] 用在从历史记录进来时。
  void openVideo(BuildContext context, BiliVideo video, {int? cid, Duration? start}) =>
      unawaited(_open(Navigator.of(context), video, cid: cid, start: start));

  /// 音乐播放器里的「看视频」：从听到的位置接着看第 [page] P。
  Future<void> watchFrom(NavigatorState navigator, BiliVideo video, {required int page, required Duration start}) async {
    if (_handingOver && _session?.video?.bvid == video.bvid) {
      _watchingAgain = true;
      music?.cancelIncoming(keepVideo: true);
      showPage(navigator);
      return;
    }
    await _open(navigator, video, page: page, start: start);
  }

  Future<void> _open(NavigatorState navigator, BiliVideo video, {int? cid, int? page, Duration? start}) async {
    final session = _session ?? await load();
    if (_disposed || !navigator.mounted) return;
    _closeLive();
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

  // ==================== 直播 ====================

  /// 正在看的直播间；和点播的视频只会有一个在放。
  LiveSession? get live => _live;
  LiveSession? _live;
  VideoRemote? _liveRemote;
  Route<void>? _liveRoute;
  final _livePages = <Object>{};
  bool _livePlaying = false;

  void openRoom(BuildContext context, int roomId) {
    if (roomId > 0) unawaited(_openRoom(Navigator.of(context), roomId));
  }

  Future<void> _openRoom(NavigatorState navigator, int roomId) async {
    if (_session == null) await load();
    if (_disposed || !navigator.mounted) return;
    resumeRoom(roomId);
    _takeOver();
    showLivePage(navigator);
    notifyListeners();
  }

  /// 正在放的就是 [roomId] 时原样返回，否则停掉别的重新进。
  LiveSession resumeRoom(int roomId) {
    final now = _live;
    if (now != null && now.roomId == roomId) return now;
    if (_session?.active ?? false) closeVideo();
    _closeLive();
    final next = LiveSession(client: client, store: store!, roomId: roomId, createSurface: createSurface);
    _live = next..addListener(_onLive);
    _liveRemote = _LiveRemote(next);
    return next;
  }

  void _onLive() {
    final live = _live;
    if (live == null || _disposed) return;
    final started = live.playing && !_livePlaying;
    _livePlaying = live.playing;
    if (started) _takeOver();
    notifyListeners();
  }

  void _closeLive() {
    final live = _live;
    if (live == null) return;
    _live = null;
    _liveRemote = null;
    _livePlaying = false;
    live.removeListener(_onLive);
    unawaited(live.close());
  }

  void showLivePage(NavigatorState navigator) {
    final live = _live;
    if (live == null) return;
    final current = _liveRoute;
    if (current != null && current.isActive && current.settings.arguments == live.roomId) {
      if (current.isCurrent) return;
      if (current.navigator == navigator) navigator.removeRoute(current);
    }
    final route = MaterialPageRoute<void>(
      settings: RouteSettings(arguments: live.roomId),
      builder: (_) => LiveRoomPage(hub: this, roomId: live.roomId),
    );
    _liveRoute = route;
    unawaited(navigator.push(route));
  }

  void attachLivePage(Object page) => _livePages.add(page);

  void detachLivePage(Object page) {
    _livePages.remove(page);
    scheduleMicrotask(() {
      if (_disposed || _livePages.isNotEmpty) return;
      final live = _live;
      if (live == null) return;
      // 和点播一样：返回就是不看了，除非用户要接着放；没开播的房间没什么可放
      if (!(_showVideo && live.watchable && live.settings.keepPlaying)) {
        _showVideo = false;
        _closeLive();
      }
      notifyListeners();
    });
  }

  /// 睡眠定时到点、要放别的画面时：点播和直播都停。
  Future<void> pause() async {
    await _live?.pause();
    await _session?.pause();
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
      if (session != null && session.active && !_handingOver && !(_showVideo && session.settings.keepPlaying)) {
        _showVideo = false;
        unawaited(session.close());
      }
      notifyListeners();
    });
  }

  /// 底部播放条上的关闭：停止并释放播放器，播放条变回音乐。播放页还开着时一起关掉。
  void closeVideo() {
    if (_live != null) {
      _showVideo = false;
      _leaveRoute(_liveRoute);
      _closeLive();
      notifyListeners();
      return;
    }
    final session = _session;
    if (session == null) return;
    _showVideo = false;
    _leaveRoute(_route);
    unawaited(session.close());
    notifyListeners();
  }

  static void _leaveRoute(Route<void>? route) {
    if (route == null || !route.isActive) return;
    route.isCurrent ? route.navigator?.pop() : route.navigator?.removeRoute(route);
  }

  @override
  void dispose() {
    _disposed = true;
    home.dispose();
    downloads.dispose();
    local.dispose();
    music?.engine.status.removeListener(_onMusic);
    _session?.removeListener(_onSession);
    _session?.dispose();
    _live?.removeListener(_onLive);
    unawaited(_live?.close(afterFrame: false));
    super.dispose();
  }
}

class _SessionRemote implements VideoRemote {
  _SessionRemote(this._session);

  final VideoSession _session;

  @override
  Listenable get progress => _session.positionTick;
  @override
  String get id => 'bili:${_session.video?.bvid}:${_session.cid}';
  @override
  String get title => _session.video?.title ?? '';
  @override
  String get artist => _session.video?.upName ?? '';
  @override
  bool get playing => _session.playing;
  @override
  Duration get position => _session.position;
  @override
  Duration get duration => _session.duration;
  @override
  double get volume => _session.volume;
  @override
  double get rate => _session.rate;

  @override
  Future<void> play() => _session.play();
  @override
  Future<void> pause() => _session.pause();
  @override
  Future<void> toggle() => _session.toggle();
  @override
  Future<void> next() => _session.playNext();
  @override
  Future<void> previous() => _session.playPrevious();
  @override
  Future<void> seek(Duration position) => _session.seek(position);
  @override
  void setVolume(double value) => _session.setVolume(value);
  @override
  void setRate(double value) => _session.setRate(value.clamp(0.5, 3));
}

/// 直播没有进度，也没有上一个下一个。
class _LiveRemote implements VideoRemote {
  _LiveRemote(this._session);

  final LiveSession _session;

  @override
  Listenable get progress => _session;
  @override
  String get id => 'live:${_session.roomId}';
  @override
  String get title => _session.room?.title ?? '';
  @override
  String get artist => _session.room?.uname ?? '';
  @override
  bool get playing => _session.playing;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => Duration.zero;
  @override
  double get volume => _session.volume;
  @override
  double get rate => 1;

  @override
  Future<void> play() async => _session.wanted ? null : _session.resume();
  @override
  Future<void> pause() => _session.pause();
  @override
  Future<void> toggle() => _session.toggle();
  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  void setVolume(double value) => _session.setVolume(value);
  @override
  void setRate(double value) {}
}

/// 换声音时的视频这一方。换了视频、关掉之后就什么也不做。
class _SessionSound implements PlayingVideo {
  _SessionSound(this._session)
    : _token = (_session.video?.bvid, _session.cid),
      _events = Listenable.merge([_session, _session.positionTick]);

  final VideoSession _session;
  final (String?, int) _token;
  final Listenable _events;
  bool get _same => _token == (_session.video?.bvid, _session.cid);

  @override
  void addListener(VoidCallback listener) => _events.addListener(listener);
  @override
  void removeListener(VoidCallback listener) => _events.removeListener(listener);

  @override
  Duration get position => _same ? _session.livePosition : Duration.zero;
  @override
  Duration get buffered => _same ? _session.bufferTick.value : Duration.zero;
  @override
  Duration get duration => _same ? _session.duration : Duration.zero;
  @override
  double get rate => _session.settings.rate;
  @override
  bool get playing => _same && _session.playing;

  @override
  Future<void> play() async => _same ? _session.play() : null;
  @override
  Future<void> pause() async => _same ? _session.pause() : null;
  @override
  Future<void> seek(Duration position) async => _same ? _session.seek(position) : null;
  @override
  Future<void> setGain(double gain) async => _same ? _session.setGain(gain) : null;
  @override
  void release() {
    if (_same) unawaited(_session.close());
  }
}
