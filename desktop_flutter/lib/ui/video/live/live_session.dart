import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../../diagnostics/crash_log.dart';
import '../../../diagnostics/mpv_logging.dart';
import '../../../i18n/tr.dart';
import '../../../playback/buffer_speed.dart';
import '../../../video/bili_client.dart';
import '../../../video/bili_live.dart';
import '../../../video/bili_live_chat.dart';
import '../../../video/bili_playback.dart';
import '../../../video/bili_space.dart';
import '../../../video/video_settings.dart';
import '../video_surface.dart';
import 'live_chat_log.dart';

/// 比现场慢了 [ahead] 时该怎么追：返回接下来的播放速度，null 是慢得太多，重新取流更快。
double? catchUpSpeed(Duration ahead, double speed) {
  if (ahead > const Duration(seconds: 30)) return null;
  if (ahead > const Duration(seconds: 8)) return 1.1;
  // 追到只差一点再慢下来，免得在界线上来回变速
  if (ahead > const Duration(seconds: 3) && speed > 1) return speed;
  return 1;
}

/// 断线后第 [attempt] 次（从 0 起）重连前等多久。
Duration reconnectDelay(int attempt) => Duration(seconds: const [0, 1, 2, 4, 8, 15][attempt.clamp(0, 5)]);

/// 一个正在看的直播间：播放器、房间信息和弹幕。
///
/// 和点播的会话一样不跟页面走，由视频中枢创建和关闭。
class LiveSession extends ChangeNotifier implements VolumeOwner {
  LiveSession({
    required this.client,
    required this.store,
    required this.roomId,
    this.createSurface = createVideoSurface,
    LiveChat Function(LiveSession session, int roomId)? chatFeed,
  }) : _chatFeed = chatFeed ?? _openChat {
    _accounts = client.session.changes.listen((account) {
      if (account.isLogin == _member) return;
      _member = account.isLogin;
      refreshAccount();
      _feed?.stop();
      _feed = null;
      if (room case final info?) _startChat(info.roomId);
      unawaited(refresh());
    });
    _member = client.session.account.isLogin;
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    unawaited(load());
  }

  /// 自己重连这么多次还不行就停下，请用户决定。
  static const maxReconnects = 8;

  /// 一直等不到数据，当成断了。
  static const _stallSeconds = 12;

  static LiveChat _openChat(LiveSession session, int roomId) => LiveChat(
    roomId: roomId,
    server: () => session.client.live.chatServer(roomId),
    onConnected: session.onChatConnected,
    onEvents: session.receive,
  );

  final BiliClient client;
  final VideoSettingsStore store;

  /// 打开时给的房间号，可能是短号；真正的在 [room] 里。
  final int roomId;
  final VideoSurfaceFactory createSurface;
  final LiveChat Function(LiveSession session, int roomId) _chatFeed;
  late final StreamSubscription<BiliAccount> _accounts;
  late bool _member;
  late final Timer _watch;

  VideoSurface? surface;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  BufferSpeed? bufferSpeed;
  LiveChat? _feed;
  Timer? _retry;
  bool _closed = false;
  bool get closed => _closed;

  LiveRoom? room;
  bool loading = true;

  /// 房间信息没取到的原因。
  Object? error;
  LiveStatus status = LiveStatus.live;
  LivePlay? play;

  /// 正在用第几条线路。
  int line = 0;

  /// 自己重连不上时的原因。
  String? playError;
  bool reconnecting = false;

  /// 正在放的轮播。
  LiveRound? round;
  BiliPlaySource? roundSource;

  bool playing = false;
  bool buffering = false;

  /// 用户想看着（没有按暂停）。
  bool wanted = true;
  bool get stalled => wanted && playError == null && status != LiveStatus.offline && !reconnecting && (buffering || !_loaded);
  bool _loaded = false;

  String watched = '';
  int online = 0;
  int likes = 0;

  /// 超管给主播的提醒。
  String notice = '';
  final chat = LiveChatLog();
  final danmaku = LiveDanmakuQueue();
  bool chatConnected = false;
  int danmakuLength = liveDanmakuLength;
  bool following = false;

  /// 主播最近的视频，没开播时放在页面上。
  List<BiliVideo> videos = const [];

  int _quality = liveBestQuality;
  int _attempts = 0;
  int _token = 0;
  int _stalledFor = 0;
  int _steadyFor = 0;
  double _speed = 1;
  int _pendingLikes = 0;
  Timer? _likeTimer;

  VideoSettings get settings => store.settings;
  int get realId => room?.roomId ?? roomId;

  /// 离开页面后还有没有东西可以接着放。
  bool get watchable => room != null && playError == null && status != LiveStatus.offline;

  void _notify() {
    bufferSpeed?.watching = stalled;
    if (!_closed) notifyListeners();
  }

  Future<void> load() async {
    loading = true;
    error = null;
    _notify();
    // 画面不用等房间信息，两边各自加载
    unawaited(openStream(fresh: true));
    try {
      final info = await client.live.room(roomId);
      if (_closed) return;
      room = info;
      loading = false;
      watched = info.watched;
      online = info.online;
      likes = info.likes;
      chat.pin(info.superChats);
      _startChat(info.roomId);
      refreshAccount();
      unawaited(_loadVideos(info.uid));
    } catch (failure) {
      if (_closed) return;
      error = failure;
      loading = false;
    }
    _notify();
  }

  Future<void> _loadVideos(int uid) async {
    try {
      final found = await client.space.videos(uid, page: 1, order: BiliSpaceOrder.latest, keyword: '');
      if (_closed) return;
      videos = found.items;
      _notify();
    } catch (_) {
      // 取不到不影响看直播，页面上少一块
    }
  }

  /// 登录状态变了：关注没关注、能发多长都要重新问。
  void refreshAccount() {
    final info = room;
    if (info == null) return;
    following = false;
    danmakuLength = liveDanmakuLength;
    if (!client.session.account.isLogin) return;
    unawaited(
      client.isFollowing(info.uid).then((value) {
        following = value;
        _notify();
      }),
    );
    unawaited(
      client.live.danmakuLength(info.roomId).then((value) {
        danmakuLength = value;
        _notify();
      }, onError: (_) {}),
    );
  }

  // ==================== 画面 ====================

  Future<VideoSurface?> _ready() async {
    final existing = surface;
    if (existing != null) return existing;
    late final VideoSurface created;
    created = createSurface(onOutputError: () => _failPlay(tr('视频解码失败，请检查视频地址与播放依赖。')));
    surface = created;
    final player = created.player;
    bufferSpeed = BufferSpeed(player);
    _subscriptions.addAll([
      attachMpvLog(player, 'mpv-live'),
      player.stream.playing.listen((value) {
        if (value == playing) return;
        playing = value;
        _notify();
      }),
      player.stream.buffering.listen((value) {
        if (value == buffering) return;
        buffering = value;
        _notify();
      }),
      player.stream.position.listen((value) {
        if (_loaded || value <= Duration.zero) return;
        _loaded = true;
        reconnecting = false;
        _notify();
      }),
      player.stream.completed.listen((done) {
        if (!done) return;
        if (status == LiveStatus.round && _loaded) {
          unawaited(_startRound());
        } else {
          reconnect();
        }
      }),
      // 开播中途的报错不一定要紧，真断了会放完或者等不到数据；一开始就打不开的要马上换
      player.stream.error.listen((_) {
        if (!_loaded) reconnect();
      }),
    ]);
    try {
      await created.ready;
      await player.setVolume(volume);
      return surface == created ? created : null;
    } catch (failure) {
      CrashLog.error('mpv-live', 'Could not initialize video output', error: failure);
      if (surface == created) unawaited(_detach()?.player.dispose());
      _failPlay(tr('视频解码失败，请检查视频地址与播放依赖。'));
      return null;
    }
  }

  void _failPlay(String reason) {
    playError = reason;
    reconnecting = false;
    _notify();
  }

  /// 取地址并开始放。[fresh] 是用户要的，重新计重连次数。
  Future<void> openStream({required bool fresh, ValueChanged<Object?>? onResult}) async {
    if (_closed) return;
    if (fresh) _attempts = 0;
    _retry?.cancel();
    playError = null;
    wanted = true;
    _stalledFor = 0;
    _loaded = false;
    final token = ++_token;
    _notify();
    try {
      final state = await client.live.play(realId, quality: _quality);
      if (token != _token) return;
      final next = state.play;
      if (state.locked) {
        _goOffline();
        _failPlay(tr('这个直播间被封禁了'));
      } else if (state.encrypted) {
        _goOffline();
        _failPlay(tr('这个直播间要输密码，请到 B 站看'));
      } else if (next != null) {
        status = LiveStatus.live;
        round = null;
        roundSource = null;
        play = next;
        if (line >= next.lines.length) line = 0;
        _notify();
        final current = await _ready();
        if (current == null || token != _token) return;
        await _setSpeed(1);
        await openBiliStreams(current.player, videoUrl: next.lines[line], play: true);
      } else if (state.status == LiveStatus.round) {
        status = LiveStatus.round;
        await _startRound();
      } else {
        _goOffline();
      }
      onResult?.call(null);
    } catch (failure) {
      if (token != _token) return;
      if (fresh) {
        _failPlay(failure is BiliException && failure.message.isNotEmpty ? failure.message : tr('网络不稳定，请稍后重试'));
        onResult?.call(failure);
      } else {
        reconnect();
      }
    }
  }

  void _goOffline() {
    _token++;
    _retry?.cancel();
    status = LiveStatus.offline;
    play = null;
    round = null;
    roundSource = null;
    reconnecting = false;
    unawaited(surface?.player.stop());
    _notify();
  }

  /// 断了：等一会儿换条线路再连，几次都不行就停下来告诉用户。
  void reconnect() {
    if (_closed || status == LiveStatus.offline || !wanted || (_retry?.isActive ?? false)) return;
    if (_attempts >= maxReconnects) {
      _failPlay(tr('直播断开了，没能重新连上'));
      return;
    }
    reconnecting = true;
    _stalledFor = 0;
    _retry = Timer(reconnectDelay(_attempts++), () {
      final lines = play?.lines.length ?? 0;
      if (lines > 1) line = (line + 1) % lines;
      unawaited(status == LiveStatus.round ? _startRound() : openStream(fresh: false));
    });
    _notify();
  }

  /// 每秒看一眼：落后太多就追，等不到数据就重连，放稳了就把重连次数清零。
  @visibleForTesting
  void tick() {
    chat.unpinExpired(DateTime.now().millisecondsSinceEpoch ~/ 1000);
    if (status != LiveStatus.live || !wanted || playError != null || (_retry?.isActive ?? false)) {
      _stalledFor = _steadyFor = 0;
      return;
    }
    if (buffering || !_loaded) {
      _steadyFor = 0;
      if (++_stalledFor >= _stallSeconds) reconnect();
      return;
    }
    _stalledFor = 0;
    if (++_steadyFor >= 10) _attempts = 0;
    final player = surface?.player;
    if (player == null || !playing) return;
    final next = catchUpSpeed(player.state.buffer - player.state.position, _speed);
    if (next == null) {
      unawaited(openStream(fresh: false));
    } else if (next != _speed) {
      unawaited(_setSpeed(next));
    }
  }

  Future<void> _setSpeed(double value) async {
    if (value == _speed) return;
    _speed = value;
    await surface?.player.setRate(value);
  }

  Future<void> refresh() => room == null || error != null ? load() : openStream(fresh: true);

  Future<void> toggle() => wanted && playError == null ? pause() : resume();

  Future<void> pause() async {
    if (!wanted) return;
    wanted = false;
    _retry?.cancel();
    reconnecting = false;
    _notify();
    await surface?.player.pause();
  }

  /// 接着看就是看最新的画面，不从停下的地方放。
  Future<void> resume() async {
    if (status == LiveStatus.round && _loaded && playError == null) {
      wanted = true;
      _notify();
      await surface?.player.play();
    } else {
      await openStream(fresh: true);
    }
  }

  /// 换清晰度；没登录时 B 站只给到较低的一档，这时 [onLimited] 会被调用。
  Future<void> selectQuality(int qn, {required VoidCallback onLimited, required VoidCallback onFailure}) {
    if (status == LiveStatus.round) {
      _roundQuality = qn;
      return _startRound();
    }
    _quality = qn;
    return openStream(
      fresh: true,
      onResult: (failure) {
        if (failure != null) return onFailure();
        if ((play?.quality ?? qn) < qn) onLimited();
      },
    );
  }

  void selectLine(int index) {
    if (index == line) return;
    line = index;
    unawaited(openStream(fresh: true));
  }

  int? _roundQuality;

  Future<void> _startRound() async {
    final token = ++_token;
    _loaded = false;
    try {
      final next = await client.live.round(realId);
      if (token != _token) return;
      if (next == null) return _goOffline();
      final source = await client.playUrl(next.bvid, next.cid, qn: _roundQuality ?? settings.quality);
      if (token != _token) return;
      play = null;
      round = next;
      roundSource = source;
      _notify();
      final current = await _ready();
      if (current == null || token != _token) return;
      await openBiliStreams(
        current.player,
        videoUrl: source.url,
        audioUrl: source.audioUrls.firstOrNull ?? '',
        start: next.position,
        play: true,
      );
    } catch (failure) {
      if (token != _token) return;
      _failPlay(failure is BiliException && failure.message.isNotEmpty ? failure.message : tr('网络不稳定，请稍后重试'));
    }
  }

  // ==================== 音量 ====================

  @override
  double get volume => settings.muted ? 0 : settings.volume;
  double? _heldVolume;

  @override
  void holdVolume() => _heldVolume = settings.muted ? null : settings.volume;
  @override
  void releaseVolume() => _heldVolume = null;

  /// 和点播同一份音量；拖到 0 等于静音，记住的是拖之前的音量。
  @override
  void setVolume(double value) {
    final next = value.clamp(0, 100).toDouble();
    store.updateSettings(
      next == 0 ? settings.copyWith(volume: _heldVolume, muted: true) : settings.copyWith(volume: next, muted: false),
    );
    unawaited(surface?.player.setVolume(volume));
    _notify();
  }

  void toggleMute() {
    store.updateSettings(settings.copyWith(muted: !settings.muted));
    unawaited(surface?.player.setVolume(volume));
    _notify();
  }

  void updateDanmaku(DanmakuSettings next) {
    store.updateSettings(settings.copyWith(danmaku: next));
    _notify();
  }

  // ==================== 弹幕 ====================

  void _startChat(int id) => (_feed ??= _chatFeed(this, id)).start();

  void onChatConnected(bool connected) {
    chatConnected = connected;
    _notify();
  }

  void receive(List<LiveEvent> events) {
    if (_closed) return;
    var changed = false;
    for (final event in events) {
      switch (event) {
        case LiveDanmaku():
          danmaku.offer(event, settings.danmaku);
          continue;
        case LiveWatched(:final text):
          watched = text;
        case LiveOnline(:final count):
          online = count;
        case LiveLikes(:final count):
          if (count > likes) likes = count;
        case LiveRoomChanged():
          String? kept(String text) => text.isEmpty ? null : text;
          room = room?.copyWith(
            title: kept(event.title),
            parentArea: kept(event.parentArea),
            area: kept(event.area),
          );
        case LiveStarted():
          if (status == LiveStatus.live) continue;
          room = room?.copyWith(startedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000);
          unawaited(openStream(fresh: true));
        case LiveStopped(:final round):
          _goOffline();
          if (round) {
            status = LiveStatus.round;
            unawaited(_startRound());
          }
        case LiveNotice(:final text, :final cut):
          notice = text;
          if (cut) _goOffline();
        default:
          continue;
      }
      changed = true;
    }
    chat.add(events, blockWords: settings.danmaku.blockWords);
    if (changed) _notify();
  }

  // ==================== 互动 ====================

  /// 连着点会攒成一次再发。
  void like(ValueChanged<Object> onFailure) {
    final info = room;
    if (info == null) return;
    _pendingLikes++;
    likes++;
    _notify();
    _likeTimer?.cancel();
    _likeTimer = Timer(const Duration(milliseconds: 1500), () async {
      final times = _pendingLikes;
      _pendingLikes = 0;
      try {
        await client.live.like(info, times);
      } catch (failure) {
        if (_closed) return;
        likes = likes > times ? likes - times : 0;
        _notify();
        onFailure(failure);
      }
    });
  }

  Future<void> toggleFollow() async {
    final info = room;
    if (info == null) return;
    final next = !following;
    await client.follow(info.uid, follow: next);
    following = next;
    room = room?.copyWith(followers: info.followers + (next ? 1 : -1));
    _notify();
  }

  VideoSurface? _detach() {
    final leaving = surface;
    surface = null;
    bufferSpeed?.dispose();
    bufferSpeed = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    return leaving;
  }

  /// 停下并释放。先停声音；等画面从界面上撤下来再释放，不让还挂着的画面指向已经没了的纹理。
  Future<void> close({bool afterFrame = true}) async {
    if (_closed) return;
    _token++;
    _retry?.cancel();
    _likeTimer?.cancel();
    _watch.cancel();
    _feed?.stop();
    unawaited(_accounts.cancel());
    final closing = _detach();
    playing = false;
    _notify();
    _closed = true;
    if (closing == null) return;
    if (afterFrame) {
      unawaited(closing.player.pause());
      await SchedulerBinding.instance.endOfFrame;
    }
    await closing.player.dispose();
  }
}
