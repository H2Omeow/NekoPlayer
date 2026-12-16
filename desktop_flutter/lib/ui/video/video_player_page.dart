import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../diagnostics/crash_log.dart';
import '../../diagnostics/mpv_logging.dart';
import '../../i18n/tr.dart';
import '../../playback/desktop_video_controller.dart';
import '../../video/bili_client.dart';
import '../../video/bili_playback.dart';
import '../../video/video_settings.dart';
import '../neko_theme.dart';
import 'danmaku_overlay.dart';
import 'danmaku_settings_sheet.dart';
import 'video_fullscreen.dart';
import 'video_page.dart' show BiliLoginDialog;
import 'video_player_controls.dart';
import 'video_surface.dart';
import 'video_watch_layout.dart';
import 'video_watch_widgets.dart';
import 'video_widgets.dart';

/// 播放页。版式见 [VideoWatchLayout]，这里管播放、弹幕和互动的状态。
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.video,
    required this.client,
    required this.store,
    this.createSurface = createVideoSurface,
  });

  final BiliVideo video;
  final BiliClient client;
  final VideoSettingsStore store;
  final VideoSurfaceFactory createSurface;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final VideoSurface surface;
  Player get player => surface.player;
  final focusNode = FocusNode();
  final scrollController = ScrollController();

  /// 播放器在页面、小窗、全屏之间换位置时靠它保持同一个实例，画面不中断。
  final _playerKey = GlobalKey();
  final _playerSlot = GlobalKey();
  final _viewport = GlobalKey();
  final subscriptions = <StreamSubscription<dynamic>>[];

  BiliDetail? detail;
  List<BiliDanmaku> danmaku = const [];
  List<BiliVideo> related = const [];
  String? error;
  bool loading = true;
  bool fullscreen = false;
  bool showControls = true;
  bool playing = false;
  Duration position = Duration.zero;

  /// 播放进度每帧都会变。只让弹幕层和进度条跟着它重建，而不是每帧 setState 整个页面
  /// （那样简介、评论、推荐列表每帧都要重新布局和绘制）。
  final positionTick = ValueNotifier<Duration>(Duration.zero);
  final bufferTick = ValueNotifier<Duration>(Duration.zero);

  /// 拖动进度条时的预览位置；松手才真正 seek，避免拖动过程中连续触发几十次跳转。
  final dragPreview = ValueNotifier<double?>(null);
  Duration duration = Duration.zero;
  Timer? autosave;
  Timer? hideTimer;

  // 互动状态
  bool liked = false;
  bool favored = false;
  bool following = false;
  int coins = 0;
  bool actionBusy = false;
  BiliPlaySource? source;

  // 当前实际交给播放器的视频/音频地址（换过备用 CDN 后与 source 的主地址不同）
  String _activeVideoUrl = '';
  String _activeAudioUrl = '';

  /// 每次换源（首次打开、切清晰度）加一，用来丢弃过期的异步结果。
  int _openGeneration = 0;

  /// 本次播放源是否已经换过备用地址：只换一轮，地址都失效时不会来回重试。
  bool _backupTried = false;
  bool _switchingBackup = false;

  /// 新打开的文件是否已经加载出时长；换备用地址时据此决定从哪里续播。
  bool _streamLoaded = false;
  Duration? _openStart;
  bool _openPlay = true;
  final danmakuFocus = FocusNode();
  int likeCount = 0;
  int coinCount = 0;
  int favCount = 0;
  int replyCount = 0;
  List<BiliComment> comments = const [];
  bool commentsLoading = false;
  bool commentsEnd = false;
  int commentNext = 0;
  final danmakuInput = TextEditingController();
  bool sendingDanmaku = false;
  bool commentsFailed = false;

  /// 取不到时保持 null：页面上只是少一行数字。
  BiliUpCard? upCard;

  /// 往下看评论时播放器滚出了画面，缩成右下角的小窗继续播。
  bool mini = false;
  bool _miniClosed = false;
  int _openPopups = 0;

  /// 用键盘调音量时在画面中间闪一下当前数值。
  final volumeHint = ValueNotifier<String?>(null);
  Timer? _volumeHintTimer;

  VideoSettings get settings => widget.store.settings;

  @override
  void initState() {
    super.initState();
    surface = widget.createSurface(
      onOutputError: () {
        if (mounted) {
          setState(() => error = tr('视频解码失败，请检查视频地址与播放依赖。'));
        }
      },
    );
    subscriptions.add(attachMpvLog(player, 'mpv-video'));
    subscriptions.add(
      player.stream.position.listen((value) {
        position = value;
        positionTick.value = value;
      }),
    );
    subscriptions.add(player.stream.buffer.listen((value) => bufferTick.value = value));
    subscriptions.add(
      player.stream.duration.listen((value) {
        if (value > Duration.zero) _streamLoaded = true;
        if (mounted) setState(() => duration = value);
      }),
    );
    subscriptions.add(
      player.stream.playing.listen((value) {
        if (!mounted) return;
        setState(() => playing = value);
        _revealControls();
      }),
    );
    subscriptions.add(
      player.stream.error.listen((message) {
        if (!mounted || _tryBackupStreams(message)) return;
        setState(() => error = message);
      }),
    );
    autosave = Timer.periodic(const Duration(seconds: 5), (_) {
      final d = detail;
      // 时长还是 0 说明尚未真正开始播放，这时落盘会用 0 覆盖掉上次的进度
      if (d == null || !settings.rememberPosition || duration == Duration.zero) return;
      widget.store.recordWatch(
        bvid: d.video.bvid,
        title: d.video.title,
        cover: d.video.cover,
        upName: d.video.upName,
        durationSec: d.video.durationSec > 0 ? d.video.durationSec : duration.inSeconds,
        positionMs: position.inMilliseconds,
      );
    });
    scrollController.addListener(_updateMini);
    danmakuFocus.addListener(_revealControls);
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    autosave?.cancel();
    hideTimer?.cancel();
    // 全屏中离开播放页（返回、切换分区）时恢复窗口。dispose 时界面树是锁定的，
    // 不能直接通知外壳重建，放到当前帧之后再做。
    if (fullscreen) scheduleMicrotask(() => unawaited(setVideoFullscreen(false)));
    _volumeHintTimer?.cancel();
    scrollController.dispose();
    positionTick.dispose();
    bufferTick.dispose();
    dragPreview.dispose();
    volumeHint.dispose();
    for (final sub in subscriptions) {
      unawaited(sub.cancel());
    }
    focusNode.dispose();
    danmakuFocus.removeListener(_revealControls);
    danmakuFocus.dispose();
    danmakuInput.dispose();
    unawaited(player.dispose());
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      await surface.ready;
    } catch (failure) {
      CrashLog.error('mpv-video', 'Could not initialize video output', error: failure);
      if (mounted) {
        setState(() {
          loading = false;
          error = tr('视频解码失败，请检查视频地址与播放依赖。');
        });
      }
      return;
    }
    if (!mounted) return;
    try {
      final loaded = await widget.client.detail(widget.video.bvid);
      if (!mounted) return;
      setState(() {
        detail = loaded;
        loading = false;
        likeCount = loaded.likeCount;
        coinCount = loaded.coinCount;
        favCount = loaded.favCount;
        replyCount = loaded.replyCount;
      });
      unawaited(_loadFollowState(loaded.ownerMid));
      unawaited(_loadRelation(loaded.video.aid));
      unawaited(_loadUpCard(loaded.ownerMid));
      unawaited(_loadRelated());
      unawaited(_loadComments());
      // 续播位置要在开播前读出来：开播后自动保存会先写进一个 0
      final resume = settings.rememberPosition ? widget.store.positionOf(widget.video.bvid) : 0;
      final playSource = await widget.client.playUrl(widget.video.bvid, loaded.cid, qn: settings.quality);
      if (!mounted) return;
      setState(() => source = playSource);
      await _applyVolume();
      await _openSource(
        playSource,
        // 起播位置交给播放器，而不是 open 之后立刻 seek（那时文件还没加载完，会被丢掉）
        start: resume > 3000 ? Duration(milliseconds: resume) : null,
        play: true,
      );
      await player.setRate(settings.rate);
      unawaited(_logDecoder());
      final list = await widget.client.allDanmaku(loaded.cid, loaded.video.aid, loaded.video.durationSec);
      if (mounted) setState(() => danmaku = list);
    } catch (failure) {
      if (mounted) {
        setState(() {
          loading = false;
          error = failure.toString();
        });
      }
    }
  }

  /// 打开一个新的播放源（首次进入、切清晰度）。CDN 请求头和外挂音轨见 [openBiliStreams]。
  Future<void> _openSource(BiliPlaySource next, {Duration? start, required bool play}) async {
    _openGeneration++;
    _backupTried = false;
    _switchingBackup = false;
    _openStart = start;
    _openPlay = play;
    CrashLog.info(
      'mpv-video',
      'bili source qn=${next.quality} dash=${next.dash} codec=${next.codecId} '
          'audio=${next.audioId} backups=${next.videoUrls.length - 1}/${next.audioUrls.isEmpty ? 0 : next.audioUrls.length - 1}',
    );
    await _openStreams(next.url, next.audioUrl, start: start, play: play);
  }

  Future<void> _openStreams(String videoUrl, String audioUrl, {Duration? start, required bool play}) {
    _activeVideoUrl = videoUrl;
    _activeAudioUrl = audioUrl;
    _streamLoaded = false;
    return openBiliStreams(player, videoUrl: videoUrl, audioUrl: audioUrl, start: start, play: play);
  }

  /// 播放器报错时先试 `backup_url`。返回 true 表示这条错误已经接手处理，不用显示。
  ///
  /// 每个播放源只换一轮：探测出能用的视频/音频地址后从当前位置重新打开；
  /// 探测下来还是原来的地址（说明不是 CDN 的问题）或都不通，就照常显示错误。
  bool _tryBackupStreams(String message) {
    // 正在换地址：这期间的报错属于上一次尝试（视频和外挂音轨各报一次），不用管
    if (_switchingBackup) return true;
    final current = source;
    if (current == null || _backupTried || !current.hasBackups) return false;
    _backupTried = true;
    _switchingBackup = true;
    unawaited(_switchToBackups(current, message));
    return true;
  }

  Future<void> _switchToBackups(BiliPlaySource current, String message) async {
    final generation = _openGeneration;
    final resumeAt = _streamLoaded && position > Duration.zero ? position : _openStart;
    final resumePlay = _streamLoaded ? playing : _openPlay;
    try {
      final video = await firstReachableUrl(current.videoUrls, probeBiliStream);
      final audio = current.audioUrls.isEmpty ? '' : await firstReachableUrl(current.audioUrls, probeBiliStream);
      if (!mounted || generation != _openGeneration) return;
      if (video == null || audio == null || (video == _activeVideoUrl && audio == _activeAudioUrl)) {
        setState(() => error = message);
        return;
      }
      CrashLog.warn('mpv-video', 'bili CDN stream failed, switching to a backup URL');
      await _openStreams(video, audio, start: resumeAt, play: resumePlay);
    } catch (_) {
      if (mounted && generation == _openGeneration) setState(() => error = message);
    } finally {
      _switchingBackup = false;
    }
  }

  void _toggleFullscreen() {
    setState(() {
      fullscreen = !fullscreen;
      mini = false;
    });
    unawaited(setVideoFullscreen(fullscreen));
    _revealControls();
    // 外壳换了布局，把键盘焦点拿回来，空格、方向键和 Esc 才能继续用
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !danmakuFocus.hasFocus) focusNode.requestFocus();
    });
  }

  /// 显示控制栏；播放中 3 秒没有鼠标操作就自动隐藏（暂停时一直显示）。
  void _revealControls() {
    hideTimer?.cancel();
    if (!showControls && mounted) setState(() => showControls = true);
    if (!playing) return;
    hideTimer = Timer(const Duration(seconds: 3), () {
      // 正在拖进度、开着清晰度之类的面板、全屏里正在打字时都不收
      final busy = dragPreview.value != null || _openPopups > 0 || (fullscreen && danmakuFocus.hasFocus);
      if (mounted && playing && !busy) setState(() => showControls = false);
    });
  }

  void _onPopup(bool open) {
    _openPopups = math.max(0, _openPopups + (open ? 1 : -1));
    if (mounted) _revealControls();
  }

  /// 播放器整个滚出可视范围就换成小窗，滚回来再放回原位。
  void _updateMini() {
    if (fullscreen || !mounted) return;
    final slot = _playerSlot.currentContext?.findRenderObject();
    final viewport = _viewport.currentContext?.findRenderObject();
    if (slot is! RenderBox || viewport is! RenderBox || !slot.hasSize) return;
    final gone = slot.localToGlobal(Offset(0, slot.size.height), ancestor: viewport).dy <= 0;
    if (!gone) _miniClosed = false;
    final next = gone && !_miniClosed && duration > Duration.zero;
    if (next != mini) setState(() => mini = next);
  }

  void _closeMini() {
    // 只是收起画面，声音照常放；滚回播放器之后再往下滚，小窗会重新出现
    _miniClosed = true;
    setState(() => mini = false);
  }

  void _backToPlayer() =>
      unawaited(scrollController.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOut));

  Future<void> _applyVolume() => player.setVolume(settings.muted ? 0 : settings.volume);

  void _setVolume(double value, {bool hint = false}) {
    final volume = value.clamp(0, 100).toDouble();
    // 拖到 0 等于静音；再次取消静音时回到最后一次听得见的音量
    widget.store.updateSettings(
      volume == 0 ? settings.copyWith(muted: true) : settings.copyWith(volume: volume, muted: false),
    );
    unawaited(_applyVolume());
    if (hint) _showVolumeHint();
    setState(() {});
  }

  void _toggleMute({bool hint = false}) {
    widget.store.updateSettings(settings.copyWith(muted: !settings.muted));
    unawaited(_applyVolume());
    if (hint) _showVolumeHint();
    setState(() {});
  }

  double get _shownVolume => settings.muted ? 0 : settings.volume;

  void _showVolumeHint() {
    volumeHint.value = tr('音量 {percent}%', {'percent': _shownVolume.round()});
    _volumeHintTimer?.cancel();
    _volumeHintTimer = Timer(const Duration(milliseconds: 900), () => volumeHint.value = null);
  }

  /// 记录实际生效的解码方式，排查「卡顿 / 黑屏」时看日志就能知道走的是哪条路径。
  Future<void> _logDecoder() async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    try {
      final hwdec = await native.getProperty('hwdec-current');
      CrashLog.info('mpv-video', 'hwdec-current=$hwdec compat=${videoOutputCompat.value}');
    } catch (_) {
      // 只是诊断信息
    }
  }

  Future<void> _loadUpCard(int mid) async {
    if (mid <= 0) return;
    try {
      final card = await widget.client.upCard(mid);
      if (mounted) setState(() => upCard = card);
    } catch (_) {
      // 粉丝数和投稿数只是附加信息，取不到就不显示
    }
  }

  Future<void> _loadRelated() async {
    try {
      final list = await widget.client.related(widget.video.bvid);
      if (mounted) setState(() => related = list.where((v) => v.bvid != widget.video.bvid).take(20).toList());
    } catch (_) {
      // 推荐取不到不影响观看
    }
  }

  Future<void> _loadRelation(int aid) async {
    try {
      final relation = await widget.client.relation(aid);
      if (!mounted) return;
      setState(() {
        liked = relation.liked;
        favored = relation.favorited;
        coins = relation.coins;
      });
    } catch (_) {
      // 取不到已点赞/已收藏状态不影响观看，按未操作显示
    }
  }

  /// 把互动失败翻译成用户能据此行动的话，而不是一律「请先登录」。
  String _actionError(String action, Object failure) {
    if (failure is BiliException) {
      if (failure.code == BiliException.noCsrf) {
        return tr('当前登录信息缺少 bili_jct，无法{action}。请改用扫码登录，或重新导入完整 Cookie', {'action': action});
      }
      if (failure.needsLogin) {
        return BiliSession.instance.account.isLogin
            ? tr('登录状态已失效，请重新登录 B 站账号')
            : tr('{action}失败，请先登录 B 站账号', {'action': action});
      }
      if (failure.message.isNotEmpty) {
        return tr('{action}失败：{reason}', {'action': action, 'reason': failure.message});
      }
    }
    return tr('{action}失败，请检查网络后重试', {'action': action});
  }

  /// 点赞/投币/收藏/关注共用：进行中不重复提交，失败时说出真实原因，未登录时直接给登录入口。
  Future<void> _interact(String action, Future<void> Function() run) async {
    if (actionBusy) return;
    setState(() => actionBusy = true);
    try {
      await run();
    } catch (failure) {
      if (!mounted) return;
      final needsLogin = failure is BiliException && (failure.needsLogin || failure.code == BiliException.noCsrf);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_actionError(action, failure)),
          action: needsLogin
              ? SnackBarAction(
                  label: tr('登录'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => BiliLoginDialog(client: widget.client),
                  ),
                )
              : null,
        ),
      );
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  Future<void> _loadFollowState(int mid) async {
    if (mid <= 0) return;
    final value = await widget.client.isFollowing(mid);
    if (mounted) setState(() => following = value);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleLike() async {
    final d = detail;
    if (d == null) return;
    final next = !liked;
    await _interact(tr('点赞'), () async {
      await widget.client.like(d.video.aid, liked: next);
      if (!mounted) return;
      setState(() {
        liked = next;
        likeCount += next ? 1 : -1;
        if (likeCount < 0) likeCount = 0;
      });
    });
  }

  Future<void> _addCoin() async {
    final d = detail;
    if (d == null) return;
    if (coins >= 2) {
      _toast(tr('这个视频已经投满 2 个币了'));
      return;
    }
    await _interact(tr('投币'), () async {
      await widget.client.coin(d.video.aid, 1);
      if (!mounted) return;
      setState(() {
        coins += 1;
        coinCount += 1;
      });
      _toast(tr('投币成功'));
    });
  }

  Future<void> _toggleFavorite() async {
    final d = detail;
    if (d == null) return;
    final next = !favored;
    await _interact(tr('收藏'), () async {
      await widget.client.favorite(d.video.aid, fav: next);
      if (!mounted) return;
      setState(() {
        favored = next;
        favCount += next ? 1 : -1;
        if (favCount < 0) favCount = 0;
      });
      _toast(next ? tr('已收藏到默认收藏夹') : tr('已取消收藏'));
    });
  }

  Future<void> _toggleFollow() async {
    final d = detail;
    if (d == null || d.ownerMid <= 0) return;
    final next = !following;
    await _interact(tr('关注'), () async {
      await widget.client.follow(d.ownerMid, follow: next);
      if (mounted) setState(() => following = next);
    });
  }

  Future<void> _loadComments() async {
    final d = detail;
    if (d == null || commentsLoading || commentsEnd) return;
    setState(() {
      commentsLoading = true;
      commentsFailed = false;
    });
    try {
      final page = await widget.client.comments(d.video.aid, next: commentNext);
      if (!mounted) return;
      setState(() {
        comments = [...comments, ...page.items];
        commentNext = page.next;
        commentsEnd = page.isEnd || page.items.isEmpty;
        commentsLoading = false;
      });
    } catch (failure) {
      if (!mounted) return;
      // 评论是打开页面时自动加载的，失败在原处显示并给重试，不弹提示打扰
      setState(() {
        commentsLoading = false;
        commentsFailed = true;
      });
    }
  }

  Future<void> _sendDanmaku() async {
    final d = detail;
    final text = danmakuInput.text.trim();
    if (d == null || text.isEmpty || sendingDanmaku) return;
    final atMs = position.inMilliseconds;
    setState(() => sendingDanmaku = true);
    try {
      await widget.client.postDanmaku(cid: d.cid, aid: d.video.aid, content: text, progressMs: atMs);
      if (!mounted) return;
      danmakuInput.clear();
      setState(() {
        // 弹幕轨道分配假定列表按时间升序，直接追加到末尾的话自己发的那条通常显示不出来
        danmaku = [...danmaku, BiliDanmaku(progressMs: atMs, mode: 1, fontSize: 25, color: 16777215, content: text)]
          ..sort((a, b) => a.progressMs.compareTo(b.progressMs));
      });
      _toast(tr('弹幕已发送'));
    } catch (failure) {
      if (mounted) _toast(_actionError(tr('发送弹幕'), failure));
    } finally {
      // 无论成败都要复位，否则一次异常就会让「发送」按钮永久不可用
      if (mounted) setState(() => sendingDanmaku = false);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // 正在输入弹幕时，空格、D、F 和方向键是文字和光标，不是播放器快捷键
    if (danmakuFocus.hasFocus) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // 上下键和 M 调音量，和网页播放器一致；按住可以连续调
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_shownVolume + (key == LogicalKeyboardKey.arrowUp ? 5 : -5), hint: true);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyM) {
      _toggleMute(hint: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      player.playOrPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(player.seek(position + const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(player.seek(position - const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD) {
      _updateDanmaku(settings.danmaku.copyWith(enabled: !settings.danmaku.enabled));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && fullscreen) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _updateDanmaku(DanmakuSettings next) {
    widget.store.updateSettings(settings.copyWith(danmaku: next));
    setState(() {});
  }

  void _toggleDanmaku() => _updateDanmaku(settings.danmaku.copyWith(enabled: !settings.danmaku.enabled));

  void _setRate(double rate) {
    widget.store.updateSettings(settings.copyWith(rate: rate));
    unawaited(player.setRate(rate));
    setState(() {});
  }

  Future<void> _selectQuality(int choice) async {
    widget.store.updateSettings(settings.copyWith(quality: choice));
    setState(() {});
    final d = detail;
    if (d == null) return;
    // 已经在放这一档就不用重新打开；播放出错时再选一次当前档位等于重试
    if (choice == source?.quality && error == null) return;
    try {
      // open 会先把进度重置成 0，所以要在它之前记下当前位置，并作为起播位置传进去
      final resumeAt = position;
      final wasPlaying = playing;
      final next = await widget.client.playUrl(widget.video.bvid, d.cid, qn: choice);
      if (!mounted) return;
      setState(() {
        source = next;
        error = null;
      });
      await _openSource(next, start: resumeAt > Duration.zero ? resumeAt : null, play: wasPlaying);
    } catch (failure) {
      _toast(failure.toString());
    }
  }

  Future<void> _openDanmakuSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 520),
      isScrollControlled: true,
      builder: (context) => DanmakuSettingsSheet(
        settings: settings.danmaku,
        onChange: (next) => _updateDanmaku(next),
        onReset: () {
          widget.store.resetDanmaku();
          setState(() {});
        },
      ),
    );
  }

  Future<void> _share() async {
    final bvid = detail?.video.bvid ?? widget.video.bvid;
    await Clipboard.setData(ClipboardData(text: 'https://www.bilibili.com/video/$bvid'));
    _toast(tr('链接已复制'));
  }

  void _openRelated(BiliVideo item) => unawaited(
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          video: item,
          client: widget.client,
          store: widget.store,
          createSurface: widget.createSurface,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: fullscreen ? Colors.black : NekoPalette.of(context).canvas,
    body: Focus(
      focusNode: focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: SafeArea(
        child: fullscreen
            ? _buildPlayer(context)
            : LayoutBuilder(
                key: _viewport,
                builder: (context, box) =>
                    _buildPage(context, VideoWatchMetrics.resolve(box.biggest, MediaQuery.textScalerOf(context))),
              ),
      ),
    ),
  );

  Widget _buildPage(BuildContext context, VideoWatchMetrics metrics) {
    final d = detail;
    final video = d?.video ?? widget.video;
    final miniWidth = math.min(340.0, metrics.mainWidth * 0.6);
    return Stack(
      fit: StackFit.expand,
      children: [
        VideoWatchLayout(
          metrics: metrics,
          controller: scrollController,
          header: VideoWatchHeader(
            title: video.title,
            views: video.views,
            danmakuCount: video.danmakuCount,
            pubdate: video.pubdate,
            reprint: d?.reprint ?? false,
            noReprint: d?.noReprint ?? false,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          // 小窗播放时原位留一块同样大小的黑底，页面不会跳
          player: SizedBox.expand(
            key: _playerSlot,
            child: mini ? const ColoredBox(color: Colors.black) : _buildPlayer(context),
          ),
          danmakuBar: DanmakuBar(
            count: danmaku.length,
            enabled: settings.danmaku.enabled,
            onToggle: _toggleDanmaku,
            onSettings: () => unawaited(_openDanmakuSettings()),
            input: _buildDanmakuInput(),
          ),
          actions: VideoActionBar(
            likes: likeCount,
            coins: coinCount,
            favorites: favCount,
            shares: d?.shareCount ?? 0,
            liked: liked,
            coined: coins > 0,
            favorited: favored,
            onLike: () => unawaited(_toggleLike()),
            onCoin: () => unawaited(_addCoin()),
            onFavorite: () => unawaited(_toggleFavorite()),
            onShare: () => unawaited(_share()),
          ),
          description: VideoDescription(text: d?.desc ?? '', category: d?.tname ?? ''),
          comments: _buildComments(context),
          uploader: UploaderCard(
            name: video.upName,
            face: (d?.ownerFace ?? '').isNotEmpty ? d!.ownerFace : video.upFace,
            card: upCard,
            following: following,
            onFollow: d == null || d.ownerMid <= 0 ? null : () => unawaited(_toggleFollow()),
          ),
          related: _buildRelated(context),
        ),
        if (mini)
          Positioned(
            right: metrics.gutter,
            bottom: NekoSpace.lg,
            width: miniWidth,
            height: miniWidth * 9 / 16,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                boxShadow: [BoxShadow(color: Color(0x73000000), blurRadius: 18, offset: Offset(0, 6))],
              ),
              child: _buildPlayer(context),
            ),
          ),
      ],
    );
  }

  Widget _buildDanmakuInput({bool onVideo = false}) => DanmakuInput(
    controller: danmakuInput,
    focusNode: danmakuFocus,
    sending: sendingDanmaku,
    onVideo: onVideo,
    onSend: () => unawaited(_sendDanmaku()),
    onLeave: focusNode.requestFocus,
  );

  Widget _buildPlayer(BuildContext context) => KeyedSubtree(
    key: _playerKey,
    child: ColoredBox(
      color: Colors.black,
      child: MouseRegion(
        cursor: showControls || mini ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (_) => _revealControls(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // 单击暂停/播放、双击全屏，和主流播放器一致。控制条在它外面，点按钮不用等双击判定
              onTap: () {
                focusNode.requestFocus();
                unawaited(player.playOrPause());
                _revealControls();
              },
              onDoubleTap: _toggleFullscreen,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  surface.view,
                  if (!mini)
                    RepaintBoundary(
                      child: ValueListenableBuilder<Duration>(
                        valueListenable: positionTick,
                        builder: (context, value, _) => DanmakuOverlay(
                          items: danmaku,
                          settings: settings.danmaku,
                          position: value,
                          duration: duration,
                        ),
                      ),
                    ),
                  if (loading) const Center(child: CircularProgressIndicator(color: Colors.white70)),
                  if (error != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(NekoSpace.xl),
                        child: Text(
                          tr('播放失败：') + error!,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (mini)
              _buildMiniControls()
            else ...[
              _buildVolumeHint(),
              _buildControls(context),
              // 窗口里标题在播放器上方；全屏看不到那一行，所以叠在画面顶部
              if (fullscreen) _buildFullscreenTitle(),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _buildMiniControls() => Positioned(
    top: 0,
    right: 0,
    child: Material(
      type: MaterialType.transparency,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0x80000000),
          borderRadius: BorderRadius.only(bottomLeft: Radius.circular(NekoRadius.control)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerIconButton(icon: Icons.open_in_full, size: 16, tooltip: tr('回到播放器'), onPressed: _backToPlayer),
            PlayerIconButton(icon: Icons.close, size: 18, tooltip: tr('关闭'), onPressed: _closeMini),
          ],
        ),
      ),
    ),
  );

  Widget _buildVolumeHint() => Center(
    child: IgnorePointer(
      child: ValueListenableBuilder<String?>(
        valueListenable: volumeHint,
        builder: (context, text, _) => text == null
            ? const SizedBox.shrink()
            : Container(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xB3000000),
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                ),
                child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white)),
              ),
      ),
    ),
  );

  Widget _buildFullscreenTitle() => Positioned(
    left: 0,
    right: 0,
    top: 0,
    child: _Reveal(
      visible: showControls,
      child: Container(
        padding: const EdgeInsets.fromLTRB(NekoSpace.sm, NekoSpace.sm, NekoSpace.lg, NekoSpace.xl),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000)],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              // 全屏时「返回」先退出全屏，而不是直接离开播放页
              onPressed: _toggleFullscreen,
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              tooltip: tr('退出全屏'),
            ),
            const SizedBox(width: NekoSpace.xs),
            Expanded(
              child: Text(
                detail?.video.title ?? widget.video.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// 控制条：进度条独占一行，下面左边是播放和时间，右边是清晰度、倍速、音量、全屏。
  Widget _buildControls(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    child: _Reveal(
      visible: showControls,
      child: RepaintBoundary(
        child: Container(
          padding: const EdgeInsets.fromLTRB(NekoSpace.md, NekoSpace.xxl, NekoSpace.md, 6),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xCC000000)],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VideoProgressBar(
                  position: positionTick,
                  buffered: bufferTick,
                  duration: duration,
                  preview: dragPreview,
                  onSeek: (target) => unawaited(player.seek(target)),
                  onDragging: (_) => _revealControls(),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    PlayerIconButton(
                      icon: playing ? Icons.pause : Icons.play_arrow,
                      size: 28,
                      tooltip: playing ? tr('暂停') : tr('播放'),
                      onPressed: () => unawaited(player.playOrPause()),
                    ),
                    const SizedBox(width: NekoSpace.sm),
                    if (fullscreen && box.maxWidth >= 860) ...[
                      _buildClock(context),
                      ..._buildDanmakuButtons(),
                      const SizedBox(width: NekoSpace.sm),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: _buildDanmakuInput(onVideo: true),
                          ),
                        ),
                      ),
                    ] else
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          // 窗口特别窄、文字又放大时缩小，不把右边的按钮挤出去
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [_buildClock(context), if (fullscreen) ..._buildDanmakuButtons()],
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: NekoSpace.sm),
                    _buildQualityButton(context),
                    _buildRateButton(context),
                    _buildVolumeButton(),
                    PlayerIconButton(
                      icon: fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      size: 26,
                      tooltip: fullscreen ? tr('退出全屏') : tr('全屏'),
                      onPressed: _toggleFullscreen,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  /// 全屏看不到播放器下面的弹幕栏，开关、设置和输入框都挪进控制条。
  List<Widget> _buildDanmakuButtons() => [
    const SizedBox(width: NekoSpace.md),
    PlayerIconButton(
      icon: settings.danmaku.enabled ? Icons.subtitles : Icons.subtitles_off_outlined,
      tooltip: settings.danmaku.enabled ? tr('弹幕开') : tr('弹幕关'),
      onPressed: _toggleDanmaku,
    ),
    PlayerIconButton(
      icon: Icons.tune,
      size: 20,
      tooltip: tr('弹幕设置'),
      onPressed: () => unawaited(_openDanmakuSettings()),
    ),
  ];

  Widget _buildClock(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([positionTick, dragPreview]),
    builder: (context, _) {
      final drag = dragPreview.value;
      final shown = drag == null
          ? positionTick.value
          : Duration(milliseconds: (duration.inMilliseconds * drag).round());
      return Text(
        '${formatDuration(shown.inSeconds)} / ${formatDuration(duration.inSeconds)}',
        maxLines: 1,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    },
  );

  Widget _barLabel(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Text(
      text,
      maxLines: 1,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13, color: Colors.white),
    ),
  );

  Widget _buildQualityButton(BuildContext context) {
    final current = source?.quality ?? settings.quality;
    return PlayerPopup(
      tooltip: tr('清晰度'),
      onOpenChanged: _onPopup,
      button: _barLabel(context, qualityLabel(current)),
      popup: (context, close) => PlayerMenuList(
        width: 168,
        items: [
          // 只列服务端对当前账号真正提供的档位，避免选了 1080P 实际还是 720P
          for (final qn in (source?.acceptQuality.isNotEmpty ?? false) ? source!.acceptQuality : const [80, 64, 32, 16])
            PlayerMenuItem(
              label: source?.labelFor(qn) ?? qualityLabel(qn),
              selected: qn == current,
              onTap: () {
                close();
                unawaited(_selectQuality(qn));
              },
            ),
        ],
        footer: BiliSession.instance.account.isLogin
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                child: Text(
                  tr('登录后可播放 1080P / 4K、发送弹幕，并同步收藏与历史。'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white60, height: 1.45),
                ),
              ),
      ),
    );
  }

  Widget _buildRateButton(BuildContext context) => PlayerPopup(
    tooltip: tr('倍速'),
    onOpenChanged: _onPopup,
    button: _barLabel(context, settings.rate == 1 ? tr('倍速') : '${settings.rate}x'),
    popup: (context, close) => PlayerMenuList(
      width: 84,
      items: [
        for (final rate in const [2.0, 1.5, 1.25, 1.0, 0.75, 0.5])
          PlayerMenuItem(
            label: '${rate}x',
            selected: rate == settings.rate,
            onTap: () {
              close();
              _setRate(rate);
            },
          ),
      ],
    ),
  );

  Widget _buildVolumeButton() => PlayerPopup(
    tooltip: settings.muted ? tr('取消静音') : tr('静音'),
    onOpenChanged: _onPopup,
    onPressed: _toggleMute,
    button: Icon(
      _shownVolume == 0
          ? Icons.volume_off_rounded
          : _shownVolume < 50
          ? Icons.volume_down_rounded
          : Icons.volume_up_rounded,
      color: Colors.white,
      size: 22,
    ),
    popup: (context, _) => PlayerVolumePanel(volume: _shownVolume, onChanged: _setVolume),
  );

  Widget _buildComments(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final Widget body;
    if (comments.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
        child: Center(
          child: commentsLoading || (detail == null && error == null)
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : commentsFailed
              ? TextButton.icon(
                  onPressed: () => unawaited(_loadComments()),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: Text(tr('加载失败，点击重试')),
                )
              : Text(tr('还没有评论'), style: TextStyle(color: colors.onSurfaceVariant)),
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final comment in comments) _CommentRow(comment: comment),
          if (!commentsEnd)
            Center(
              child: TextButton(
                onPressed: commentsLoading ? null : () => unawaited(_loadComments()),
                child: Text(
                  commentsLoading
                      ? tr('加载中…')
                      : commentsFailed
                      ? tr('加载失败，点击重试')
                      : tr('加载更多评论'),
                ),
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: NekoSpace.sm, bottom: NekoSpace.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(tr('评论'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500)),
              const SizedBox(width: NekoSpace.sm),
              if (replyCount > 0)
                Text(
                  formatCount(replyCount),
                  style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                ),
            ],
          ),
        ),
        body,
      ],
    );
  }

  Widget _buildRelated(BuildContext context) {
    if (related.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            tr('相关推荐'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
          ),
        ),
        for (final item in related) RelatedVideoTile(video: item, onTap: () => _openRelated(item)),
      ],
    );
  }
}

/// 控制条的淡入淡出；隐藏时不接收点击。
class _Reveal extends StatelessWidget {
  const _Reveal({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      child: Material(type: MaterialType.transparency, child: child),
    ),
  );
}

class _CommentRow extends StatelessWidget {
  const _CommentRow({required this.comment});

  final BiliComment comment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VideoAvatar(url: comment.face, radius: 18),
          const SizedBox(width: NekoSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(comment.uname, style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant)),
                const SizedBox(height: 4),
                Text(comment.content, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
