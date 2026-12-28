import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import '../../diagnostics/crash_log.dart';
import '../../diagnostics/mpv_logging.dart';
import '../../asr/lyric_maker.dart';
import '../../domain/library.dart' show Track;
import '../../domain/lyric_aligner.dart' show SubtitleCue;
import '../../domain/lyric_source.dart' show LyricOrigin;
import '../../i18n/tr.dart';
import '../../playback/buffer_speed.dart';
import '../../playback/desktop_video_controller.dart';
import '../../playback/sound_handoff.dart';
import '../../video/bili_client.dart';
import '../../video/bili_episodes.dart';
import '../../video/bili_music.dart' show biliTrack;
import '../../video/bili_playback.dart';
import '../../video/bili_player_api.dart';
import '../../video/bili_story.dart';
import '../../video/bili_subtitles.dart';
import '../../video/video_settings.dart';
import '../now_playing/lyric_tuning.dart' show lyricOriginLabel;
import 'video_surface.dart';

/// 「已跳到上次看到的…」提示。
@immutable
class ResumeNotice {
  const ResumeNotice(this.position, {this.page});

  final Duration position;

  /// 跳到了别的分 P 时是第几 P。
  final int? page;
}

/// 正在放的 B 站视频，全应用只有一份。
///
/// 播放器、当前视频、进度都在这里，不归播放页所有：离开播放页视频接着播，由底部播放条接管；
/// 回到播放页只是重新把画面摆出来，不会重新加载。关闭时才释放播放器。
class VideoSession extends ChangeNotifier implements VolumeOwner {
  VideoSession({
    required this.client,
    required this.store,
    this.createSurface = createVideoSurface,
    this.probe = probeBiliStream,
    math.Random? random,
  }) : _random = random {
    _member = client.session.account.isLogin;
    _accounts = client.session.changes.listen((account) => unawaited(_onAccount(account)));
    _made = LyricMaker.instance?.made.listen((made) => unawaited(_onMade(made)));
  }

  final BiliClient client;
  final VideoSettingsStore store;
  final VideoSurfaceFactory createSurface;

  /// 探测一个备用地址能不能用。
  final Future<bool> Function(String url) probe;
  final math.Random? _random;

  VideoSurface? surface;
  Player? get _player => surface?.player;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  StreamSubscription<LyricsMade>? _made;
  Timer? _autosave;
  Timer? _reportTimer;
  bool _disposed = false;

  BiliVideo? video;
  BiliDetail? detail;
  List<BiliPart> parts = const [];
  int cid = 0;
  BiliPlaySource? source;
  List<BiliDanmaku> danmaku = const [];

  /// 这一段的字幕；[subtitlesFailed] 是没取到，不是没有。
  List<BiliSubtitle> subtitles = const [];
  bool subtitlesFailed = false;

  /// B 站字幕以外能用的：自己或别人修正过的歌词、本机生成的，好的在前。
  List<BiliSubtitle> extraSubtitles = const [];

  /// 正在显示的那一份，没开时是 null。
  BiliSubtitle? subtitle;
  List<SubtitleCue> _cues = const [];
  List<BiliChapter> chapters = const [];
  String? error;
  bool loading = false;

  /// 播放器在等数据；暂停时也可能是真。
  bool buffering = false;
  BufferSpeed? bufferSpeed;

  /// 想播但卡在缓冲。
  bool get stalled => !loading && playing && buffering && error == null;
  bool playing = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  final _clock = PositionClock();

  /// 比 [position] 更准的当前位置，和音乐换声音时对齐用。
  Duration get livePosition => _clock.read(moving: playing && !buffering, rate: rate);

  /// 画面出来了没有；没出来时播放器上先垫着封面。
  bool pictureShown = false;

  /// 按住画面或右方向键时临时快放，松开回到用户选的倍速。
  static const boostRate = 3.0;
  bool boosting = false;
  double get rate => boosting ? boostRate : settings.rate;

  /// 正在把声音交给音乐：这时放完了也不接着放下一个。
  bool leaving = false;

  /// 播放进度每帧都会变。只让弹幕层和进度条跟着它重建，其他界面听 [ChangeNotifier] 的通知。
  final positionTick = ValueNotifier<Duration>(Duration.zero);
  final bufferTick = ValueNotifier<Duration>(Duration.zero);
  final resume = ValueNotifier<ResumeNotice?>(null);

  /// 画面上此刻该显示的字幕，和正放到第几段（-1 是没分段）。
  final subtitleText = ValueNotifier<String>('');
  final chapterIndex = ValueNotifier<int>(-1);
  Timer? _resumeTimer;

  /// 要在界面上提示一下的话（切清晰度失败之类）。
  final _messages = StreamController<String>.broadcast();
  Stream<String> get messages => _messages.stream;

  // 互动视频
  StoryRun? story;
  int _graphVersion = 0;
  bool choosing = false;
  bool storyEnded = false;
  bool _choiceBusy = false;
  Timer? _choiceTimer;

  /// 每换一个视频或分 P 加一，用来丢弃过期的异步结果。
  int _videoToken = 0;
  int _partToken = 0;

  // 当前实际交给播放器的地址（换过备用 CDN 后与 source 的主地址不同）
  String _activeVideoUrl = '';
  String _activeAudioUrl = '';
  int _openGeneration = 0;

  /// 本次播放源是否已经换过备用地址：只换一轮，地址都失效时不会来回重试。
  bool _backupTried = false;
  bool _switchingBackup = false;

  late final StreamSubscription<BiliAccount> _accounts;
  late bool _member;

  /// 上一次打开时要的是哪里，重试时再要一遍。
  ({int? cid, int? page, Duration? start}) _asked = (cid: null, page: null, start: null);
  Duration? _partStart;

  /// 上次断在哪里。接上以后又断在同一处，说明不是网络的问题。
  Duration? _cutAt;

  /// 报错时放到了哪里。播放器报的错不一定要紧，之后还在往前走就是自己好了。
  Duration? _troubleAt;

  /// 新打开的文件是否已经加载出时长；换备用地址时据此决定从哪里续播。
  bool _streamLoaded = false;
  Duration? _openStart;
  bool _openPlay = true;
  (int, int)? _lastReport;

  VideoSettings get settings => store.settings;
  bool get active => video != null;
  BiliPart? get part => parts.where((part) => part.cid == cid).firstOrNull;
  int get partIndex => parts.indexWhere((part) => part.cid == cid);
  bool get interactive => detail?.interactive ?? false;
  BiliSeason? get season => interactive ? null : detail?.season;
  @override
  double get volume => settings.muted ? 0 : settings.volume;

  /// 当前这一 P 的时长；播放器还没报时长时用接口给的。
  int get partSeconds {
    if (duration > Duration.zero) return duration.inSeconds;
    final listed = part?.durationSec ?? 0;
    return listed > 0 ? listed : video?.durationSec ?? 0;
  }

  bool get hasNext => !interactive && (_partAfter != null || _episodeAfter != null);

  BiliPart? get _partAfter {
    final index = partIndex;
    return index >= 0 && index + 1 < parts.length ? parts[index + 1] : null;
  }

  BiliEpisode? get _episodeAfter {
    final current = season;
    final index = current?.indexOf(video?.bvid ?? '') ?? -1;
    return index >= 0 && index + 1 < current!.episodes.length ? current.episodes[index + 1] : null;
  }

  void _notify() {
    bufferSpeed?.watching = stalled;
    if (!_disposed) notifyListeners();
  }

  void _say(String message) {
    if (!_disposed) _messages.add(message);
  }

  // ==================== 打开与关闭 ====================

  /// 播放一个视频。已经在放同一个时不重新加载，只在指定了别的 [cid] 或 [start] 时切过去。
  ///
  /// [start] 不给表示按「上次看到哪里」接着放；给 [Duration.zero] 表示从头放。
  /// 从音乐播放器切回来时只知道是第几 P：给 [page]（从 1 开始），一定从 [start] 接着放。
  Future<void> open(BiliVideo next, {int? cid, int? page, Duration? start}) async {
    if (_disposed) return;
    if (video?.bvid == next.bvid && surface != null && error == null) {
      if (page != null) cid = parts.where((part) => part.page == page).firstOrNull?.cid;
      if (cid != null && cid != this.cid && !interactive) {
        final target = parts.where((part) => part.cid == cid).firstOrNull;
        if (target != null) await playPart(target, start: start);
      } else if (start != null && duration > Duration.zero) {
        await seek(start);
      }
      return;
    }
    _leavePart();
    _asked = (cid: cid, page: page, start: start);
    final token = ++_videoToken;
    _partToken++;
    video = next;
    detail = null;
    _info = null;
    parts = const [];
    this.cid = 0;
    _resetPart();
    story = null;
    loading = true;
    _notify();
    if (playing) unawaited(_player?.pause());

    final VideoSurface current;
    try {
      current = surface ?? _createSurface();
      await current.ready;
    } catch (failure) {
      CrashLog.error('mpv-video', 'Could not initialize video output', error: failure);
      if (token == _videoToken) unawaited(_detachSurface()?.player.dispose());
      _fail(token, tr('视频解码失败，请检查视频地址与播放依赖。'));
      return;
    }
    if (token != _videoToken || surface != current) return;
    try {
      final loaded = await client.detail(next.bvid);
      if (token != _videoToken) return;
      detail = loaded;
      video = loaded.video;
      parts = loaded.pages.isNotEmpty
          ? loaded.pages
          : [BiliPart(cid: loaded.cid, page: 1, title: '', durationSec: loaded.video.durationSec)];
      loading = false;
      _notify();
      if (loaded.interactive && await _startStory(loaded, token)) return;
      if (token != _videoToken) return;
      await _openFirstPart(loaded, token, cid: cid, page: page, start: start);
    } catch (failure) {
      _fail(token, failure.toString());
    }
  }

  void _fail(int token, String message) {
    if (_disposed || token != _videoToken) return;
    loading = false;
    error = message;
    _notify();
  }

  Future<void> _openFirstPart(BiliDetail loaded, int token, {int? cid, int? page, Duration? start}) async {
    if (page != null) {
      final wanted = parts.where((part) => part.page == page).firstOrNull;
      await playPart(wanted ?? parts.first, start: wanted == null ? Duration.zero : start ?? Duration.zero);
      return;
    }
    var target = parts.where((part) => part.cid == cid).firstOrNull;
    var at = start;
    ResumeNotice? notice;
    if (start == null && settings.rememberPosition) {
      final last = await _lastPosition(loaded, cid);
      if (token != _videoToken) return;
      if (last != null && (target == null || target.cid == last.cid)) {
        final found = parts.where((part) => part.cid == last.cid).firstOrNull;
        final resumed = found ?? target ?? parts.first;
        final seconds = resumed.durationSec > 0 ? resumed.durationSec : loaded.video.durationSec;
        final usable = resumable(last.position, seconds);
        // 跳到第 2P 以后就算只看了几秒也算「上次看到这里」
        if (usable != null || resumed.page > 1) {
          target = resumed;
          at = usable;
          notice = ResumeNotice(usable ?? Duration.zero, page: resumed.page > 1 ? resumed.page : null);
        }
      }
    } else if (start != null && start > Duration.zero) {
      final seconds = (target ?? parts.first).durationSec;
      at = resumable(start, seconds);
      if (at != null) notice = ResumeNotice(at);
    }
    await playPart(target ?? parts.first, start: at ?? Duration.zero, notice: notice);
  }

  /// 上次进度、剧情图、分段都在同一个接口里，同一段只问一次；失败的不留。
  (int, Future<BiliPlayerInfo>)? _info;

  Future<BiliPlayerInfo> _playerInfo(BiliDetail loaded, int cid) {
    if (_info case final known? when known.$1 == cid) return known.$2;
    final asked = client.player.info(bvid: loaded.video.bvid, aid: loaded.video.aid, cid: cid);
    _info = (cid, asked);
    asked.then((_) {}, onError: (_) => _info = null).ignore();
    return asked;
  }

  /// 上次看到哪里：登录时问 B 站，没登录或问不到时用本机记录。
  Future<({int cid, Duration position})?> _lastPosition(BiliDetail loaded, int? cid) async {
    if (client.session.account.isLogin) {
      try {
        final info = await _playerInfo(loaded, cid ?? loaded.cid).timeout(const Duration(seconds: 4));
        if (info.lastPlayMs > 0 && info.lastPlayCid > 0) {
          return (cid: info.lastPlayCid, position: Duration(milliseconds: info.lastPlayMs));
        }
      } catch (_) {
        // 取不到就用本机记录
      }
    }
    final local = store.positionOf(loaded.video.bvid);
    final entry = store.entryOf(loaded.video.bvid);
    if (local <= 0 && (entry == null || entry.page <= 1)) return null;
    return (cid: entry != null && entry.cid > 0 ? entry.cid : loaded.cid, position: Duration(milliseconds: local));
  }

  /// 值得跳过去的位置：刚开头 5 秒和片尾 10 秒内不跳。
  static Duration? resumable(Duration at, int durationSec) {
    if (at.inSeconds < 5) return null;
    if (durationSec > 0 && at.inSeconds > durationSec - 10) return null;
    return at;
  }

  VideoSurface _createSurface() {
    late final VideoSurface created;
    created = createSurface(
      onOutputError: () {
        error = tr('视频解码失败，请检查视频地址与播放依赖。');
        _notify();
      },
    );
    surface = created;
    final player = created.player;
    bufferSpeed = BufferSpeed(player);
    _subscriptions.addAll([
      attachMpvLog(player, 'mpv-video'),
      player.stream.position.listen((value) {
        position = value;
        _clock.update(value);
        positionTick.value = value;
        if (!pictureShown && value > Duration.zero) {
          pictureShown = true;
          _notify();
        }
        if (_troubleAt case final at? when value - at > const Duration(seconds: 1)) {
          _troubleAt = null;
          error = null;
          _notify();
        }
        _followPosition();
        _checkStory();
      }),
      player.stream.buffer.listen((value) => bufferTick.value = value),
      player.stream.buffering.listen((value) {
        if (value == buffering) return;
        buffering = value;
        _notify();
      }),
      player.stream.duration.listen((value) {
        if (value > Duration.zero) _streamLoaded = true;
        if (value == duration) return;
        duration = value;
        _notify();
      }),
      player.stream.playing.listen((value) {
        if (value == playing) return;
        playing = value;
        if (!value) {
          _save();
          _report();
        }
        _notify();
      }),
      player.stream.completed.listen((done) {
        if (done && _streamLoaded) unawaited(_onCompleted());
      }),
      player.stream.error.listen((message) {
        if (!_tryBackupStreams(message)) _showTrouble(message);
      }),
    ]);
    _autosave = Timer.periodic(const Duration(seconds: 5), (_) => _save());
    _reportTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (playing) _report();
    });
    return created;
  }

  /// 停止并释放播放器。
  Future<void> close() => _close(afterFrame: true);

  Future<void> _close({required bool afterFrame}) async {
    if (!active && surface == null) return;
    leaving = false;
    _leavePart();
    _videoToken++;
    _partToken++;
    _openGeneration++;
    video = null;
    detail = null;
    parts = const [];
    cid = 0;
    loading = false;
    playing = false;
    story = null;
    _resetPart();
    final closing = _detachSurface();
    _notify();
    if (closing == null) return;
    if (afterFrame) {
      // 先停声音；等画面从界面上撤下来再释放，不让还挂着的画面指向已经没了的纹理
      unawaited(closing.player.pause());
      await SchedulerBinding.instance.endOfFrame;
    }
    await closing.player.dispose();
  }

  /// 不再用现在的播放器；交出来由调用的人释放。
  VideoSurface? _detachSurface() {
    final leaving = surface;
    surface = null;
    buffering = false;
    bufferSpeed?.dispose();
    bufferSpeed = null;
    _autosave?.cancel();
    _reportTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    return leaving;
  }

  @override
  void dispose() {
    if (_disposed) return;
    unawaited(_accounts.cancel());
    unawaited(_made?.cancel());
    unawaited(_close(afterFrame: false));
    _disposed = true;
    _resumeTimer?.cancel();
    unawaited(_messages.close());
    positionTick.dispose();
    bufferTick.dispose();
    resume.dispose();
    subtitleText.dispose();
    chapterIndex.dispose();
    super.dispose();
  }

  void _resetPart() {
    source = null;
    danmaku = const [];
    subtitles = const [];
    subtitlesFailed = false;
    extraSubtitles = const [];
    subtitle = null;
    _cues = const [];
    chapters = const [];
    error = null;
    _troubleAt = null;
    position = Duration.zero;
    duration = Duration.zero;
    _streamLoaded = false;
    pictureShown = false;
    boosting = false;
    positionTick.value = Duration.zero;
    bufferTick.value = Duration.zero;
    _followPosition();
    dismissResume();
    _hideChoices();
    storyEnded = false;
  }

  /// 换视频、换分 P 或关闭之前：把当前这一 P 的进度记下来。
  void _leavePart() {
    _save();
    _report();
  }

  // ==================== 分 P 与连播 ====================

  /// 切到某一 P：只换音视频流和弹幕，不重建播放器。
  Future<void> playPart(BiliPart next, {Duration? start, ResumeNotice? notice}) async {
    if (video == null || surface == null) return;
    if (cid != 0) _leavePart();
    await _playCid(next.cid, start: start, notice: notice, danmakuSeconds: next.durationSec);
  }

  Future<void> _playCid(int next, {Duration? start, ResumeNotice? notice, int danmakuSeconds = 0}) async {
    final current = detail;
    if (current == null) return;
    final token = ++_partToken;
    cid = next;
    _partStart = start;
    _cutAt = null;
    // 取新地址要一点时间，这期间不能还放着上一段
    if (playing) unawaited(_player?.pause());
    _resetPart();
    _notify();
    try {
      final playSource = await client.playUrl(current.video.bvid, next, qn: settings.quality);
      if (token != _partToken) return;
      source = playSource;
      _notify();
      await _applyVolume();
      await _openSource(
        playSource,
        // 起播位置交给播放器，而不是 open 之后立刻 seek（那时文件还没加载完，会被丢掉）
        start: start == null || start <= Duration.zero ? null : start,
        play: true,
      );
      if (token != _partToken) return;
      await _player?.setRate(rate);
      if (notice != null) _showResume(notice);
      unawaited(_logDecoder());
      unawaited(_loadDanmaku(next, current, danmakuSeconds > 0 ? danmakuSeconds : current.video.durationSec, token));
      unawaited(loadSubtitles());
      if (!interactive) unawaited(_loadChapters(next, current, token));
    } catch (failure) {
      if (_disposed || token != _partToken) return;
      error = failure.toString();
      _notify();
    }
  }

  Future<void> _loadDanmaku(int target, BiliDetail current, int seconds, int token) async {
    try {
      final list = await client.allDanmaku(target, current.video.aid, seconds);
      if (_disposed || token != _partToken) return;
      danmaku = list;
      _notify();
    } catch (_) {
      // 弹幕取不到不影响播放
    }
  }

  // ==================== 字幕与分段 ====================

  void _followPosition() {
    subtitleText.value = subtitleAt(_cues, position.inMilliseconds / 1000);
    chapterIndex.value = chapters.lastIndexWhere((chapter) => chapter.start <= position);
  }

  Future<void> loadSubtitles() async {
    final current = detail;
    if (current == null || cid == 0) return;
    final token = _partToken;
    try {
      final found = await biliSubtitles(client, bvid: current.video.bvid, aid: current.video.aid, cid: cid);
      if (_disposed || token != _partToken) return;
      subtitles = found;
      subtitlesFailed = false;
      if (settings.subtitles) unawaited(_showSubtitle(pickSubtitle(found, settings.subtitleLanguage)));
    } catch (_) {
      if (_disposed || token != _partToken) return;
      subtitlesFailed = true;
    }
    _notify();
    if (settings.subtitles && subtitle == null && subtitles.isEmpty) {
      await loadExtraSubtitles();
      if (_disposed || token != _partToken || subtitle != null || extraSubtitles.isEmpty) return;
      unawaited(_showSubtitle(extraSubtitles.first));
    }
  }

  /// 正在放的这一 P 当成歌曲是哪一首，字幕和歌词靠它对上；互动视频分不清是哪一 P，是 null。
  Track? get asTrack {
    final current = detail?.video ?? video;
    if (current == null || cid == 0 || interactive) return null;
    return biliTrack(current, part: part, multiPart: parts.length > 1);
  }

  /// 看看有没有 [extraSubtitles]；打开字幕菜单时也会来问。
  Future<void> loadExtraSubtitles() async {
    final song = asTrack?.online;
    final maker = LyricMaker.instance;
    if (song == null || maker == null) return;
    final token = _partToken;
    final found = await maker.saved(song, online: subtitles.isEmpty);
    if (_disposed || token != _partToken) return;
    final old = subtitle;
    extraSubtitles = [
      for (final lyric in found)
        BiliSubtitle(language: 'neko-${lyric.origin.name}', name: lyricOriginLabel(lyric), url: '', cues: lyricCues(lyric)),
    ];
    // 重新取过以后是新的一份，正显示的要接上
    if (old?.cues != null) {
      unawaited(_showSubtitle(extraSubtitles.where((track) => track.language == old!.language).firstOrNull));
    }
    _notify();
  }

  Future<void> _onMade(LyricsMade made) async {
    if (made.outcome != LyricOutcome.done || made.job.key != asTrack?.online?.key) return;
    final token = _partToken;
    await loadExtraSubtitles();
    if (_disposed || token != _partToken || !made.job.video) return;
    final track = extraSubtitles.where((track) => track.language == 'neko-${LyricOrigin.generated.name}').firstOrNull;
    if (track != null) await selectSubtitle(track);
  }

  /// 换一种字幕，null 是不显示。之后的视频也照这次选的来。
  Future<void> selectSubtitle(BiliSubtitle? track) {
    store.updateSettings(settings.copyWith(subtitles: track != null, subtitleLanguage: track?.cues == null ? track?.family : null));
    return _showSubtitle(track);
  }

  Future<void> _showSubtitle(BiliSubtitle? track) async {
    final token = _partToken;
    subtitle = track;
    _cues = track?.cues ?? const [];
    _followPosition();
    _notify();
    if (track == null || track.cues != null) return;
    try {
      final cues = await biliSubtitleCues(client, track);
      if (_disposed || token != _partToken || subtitle != track) return;
      _cues = cues;
      _followPosition();
    } catch (_) {
      if (_disposed || token != _partToken || subtitle != track) return;
      subtitle = null;
      _say(tr('字幕没有加载成功，请再选一次'));
      _notify();
    }
  }

  Future<void> _loadChapters(int target, BiliDetail current, int token) async {
    try {
      final info = await _playerInfo(current, target);
      if (_disposed || token != _partToken || info.chapters.isEmpty) return;
      chapters = info.chapters;
      _followPosition();
      _notify();
    } catch (_) {
      // 分段取不到不影响播放
    }
  }

  /// 放下一 P；没有下一 P 就放合集的下一个。两样都没有时什么也不做。
  Future<bool> playNext() async {
    if (interactive) return false;
    final next = _partAfter;
    if (next != null) {
      await playPart(next);
      return true;
    }
    final episode = _episodeAfter;
    if (episode == null) return false;
    await openEpisode(episode, start: Duration.zero);
    return true;
  }

  Future<void> playPrevious() async {
    final index = partIndex;
    if (index > 0 && !interactive) {
      await playPart(parts[index - 1]);
    } else {
      await seek(Duration.zero);
    }
  }

  Future<void> openEpisode(BiliEpisode episode, {Duration? start}) => open(
    BiliVideo(
      bvid: episode.bvid,
      aid: episode.aid,
      title: episode.title,
      cover: episode.cover,
      upName: video?.upName ?? '',
      upFace: video?.upFace ?? '',
      upMid: video?.upMid ?? 0,
      durationSec: episode.durationSec,
      views: episode.views,
    ),
    start: start,
  );

  /// 断网时播放器重连几次就说「放完了」：离结尾还远就是断了。
  bool get _cutShort {
    if (duration - position < const Duration(seconds: 5)) return false;
    final last = _cutAt;
    return last == null || (position - last).abs() > const Duration(seconds: 1);
  }

  /// 打不开或者放到一半断了：再试一次，接着原来的位置。
  Future<void> retry() async {
    final current = video;
    if (current == null) return;
    if (detail == null || cid == 0) {
      await open(current, cid: _asked.cid, page: _asked.page, start: _asked.start);
    } else {
      await _playCid(cid, start: position > Duration.zero ? position : _partStart, danmakuSeconds: partSeconds);
    }
  }

  /// 登录、退出以后能看的清晰度和字幕都不一样：重新问一次，有更合适的就从现在的位置换过去。
  Future<void> _onAccount(BiliAccount account) async {
    if (account.isLogin == _member) return;
    _member = account.isLogin;
    _info = null;
    if (video == null) return;
    if (error != null) return retry();
    if (source == null) return;
    unawaited(loadSubtitles());
    await _changeSource(settings.quality, always: false);
  }

  Future<void> _onCompleted() async {
    _save();
    _report();
    if (_cutShort && !leaving) {
      // 换个新地址从断的地方接着放
      final at = position;
      await _playCid(cid, start: at, danmakuSeconds: partSeconds);
      _cutAt = at;
      return;
    }
    if (story != null) {
      await _onStoryEnd();
      return;
    }
    if (settings.autoplayNext && !leaving) await playNext();
  }

  // ==================== 接着看与观看记录 ====================

  void _showResume(ResumeNotice notice) {
    _resumeTimer?.cancel();
    resume.value = notice;
    _resumeTimer = Timer(const Duration(seconds: 8), dismissResume);
  }

  void dismissResume() {
    _resumeTimer?.cancel();
    if (!_disposed) resume.value = null;
  }

  /// 「从头播放」：跳到了后面的分 P 时回到第 1P。
  Future<void> playFromStart() async {
    final notice = resume.value;
    dismissResume();
    if (notice?.page != null && parts.isNotEmpty) {
      await playPart(parts.first);
    } else {
      await seek(Duration.zero);
    }
  }

  void _save() {
    final current = detail;
    // 时长还是 0 说明尚未真正开始播放，这时落盘会用 0 覆盖掉上次的进度
    if (current == null || !settings.rememberPosition || duration == Duration.zero) return;
    final branching = story != null;
    final now = part;
    store.recordWatch(
      bvid: current.video.bvid,
      title: current.video.title,
      cover: current.video.cover,
      upName: current.video.upName,
      upMid: current.ownerMid,
      durationSec: duration.inSeconds,
      // 互动视频每段都是另一个文件，记进度没有意义，只留下「看过」
      positionMs: branching ? 0 : position.inMilliseconds,
      cid: branching ? 0 : cid,
      page: branching ? 1 : now?.page ?? 1,
    );
  }

  void _report() {
    final current = detail;
    if (current == null || story != null || cid == 0 || duration == Duration.zero) return;
    if (!settings.syncHistory || !client.session.account.isLogin) return;
    final seconds = position.inSeconds;
    // 播完时「暂停」和「播完」会连着来，同一个位置只报一次
    if (_lastReport == (cid, seconds)) return;
    _lastReport = (cid, seconds);
    unawaited(_sendProgress(current.video.aid, cid, seconds));
  }

  Future<void> _sendProgress(int aid, int cid, int seconds) async {
    try {
      await client.player.reportProgress(aid: aid, cid: cid, seconds: seconds);
    } catch (_) {
      // 同步失败不打扰观看
    }
  }

  // ==================== 互动视频 ====================

  /// 返回 false 表示拿不到剧情图，按普通视频放第一段。
  Future<bool> _startStory(BiliDetail loaded, int token) async {
    try {
      final info = await _playerInfo(loaded, loaded.cid);
      if (token != _videoToken) return true;
      if (info.graphVersion <= 0) return false;
      _graphVersion = info.graphVersion;
      final node = await client.player.storyNode(loaded.video.bvid, _graphVersion);
      if (token != _videoToken) return true;
      story = StoryRun(node, loaded.cid, random: _random);
    } catch (_) {
      if (token == _videoToken) _say(tr('互动选项加载失败，按普通视频播放'));
      return token != _videoToken;
    }
    await _playCid(loaded.cid);
    return true;
  }

  void _checkStory() {
    final question = story?.node.question;
    if (question == null || duration == Duration.zero || _choiceBusy) return;
    if (story!.node.ending || question.silent || question.startBeforeEndMs <= 0) return;
    final left = (duration - position).inMilliseconds;
    if (!choosing && left <= question.startBeforeEndMs) {
      _showChoices(question);
    } else if (choosing && left > question.startBeforeEndMs + 800) {
      // 往回拖了进度，选项先收起来，放到那里再出现
      _hideChoices();
      _notify();
    }
  }

  Future<void> _onStoryEnd() async {
    final run = story;
    if (run == null || _choiceBusy) return;
    final question = run.node.question;
    if (run.node.ending) {
      storyEnded = true;
      _notify();
    } else if (question!.silent) {
      final next = run.defaultChoice;
      if (next != null) await choose(next);
    } else if (!choosing) {
      _showChoices(question);
    }
  }

  void _showChoices(StoryQuestion question) {
    choosing = true;
    if (question.pauseVideo && playing) unawaited(_player?.pause());
    if (question.countdownMs > 0) {
      _choiceTimer = Timer(Duration(milliseconds: question.countdownMs), () {
        final next = story?.defaultChoice;
        if (next != null) unawaited(choose(next));
      });
    }
    _notify();
  }

  void _hideChoices() {
    _choiceTimer?.cancel();
    _choiceTimer = null;
    choosing = false;
  }

  Future<void> choose(StoryChoice choice) async {
    final run = story;
    final current = detail;
    if (run == null || current == null || _choiceBusy) return;
    _choiceBusy = true;
    _choiceTimer?.cancel();
    final token = _videoToken;
    try {
      final node = await client.player.storyNode(current.video.bvid, _graphVersion, edgeId: choice.edgeId);
      if (token != _videoToken || story != run) return;
      run.advance(choice, node);
      _choiceBusy = false;
      await _playCid(choice.cid);
    } catch (failure) {
      if (token != _videoToken) return;
      // 留在当前节点，选项还在，可以再点一次
      if (!choosing) choosing = true;
      _say(tr('剧情加载失败，请重试'));
      _notify();
    } finally {
      _choiceBusy = false;
    }
  }

  Future<void> storyBack() async {
    final run = story;
    if (run == null || !run.canGoBack) return;
    run.back();
    await _playCid(run.cid);
  }

  Future<void> storyRestart() async {
    final run = story;
    if (run == null) return;
    run.restart();
    await _playCid(run.cid);
  }

  // ==================== 播放控制 ====================

  Future<void> toggle() async => error != null && !playing ? retry() : _player?.playOrPause();

  Future<void> pause() async {
    if (playing) await _player?.pause();
  }

  Future<void> play() async {
    if (!playing) await toggle();
  }

  Future<void> seek(Duration target) async {
    final player = _player;
    if (player == null) return;
    if (storyEnded) {
      storyEnded = false;
      _notify();
    }
    final upper = duration > Duration.zero ? duration : target;
    await player.seek(target < Duration.zero ? Duration.zero : (target > upper ? upper : target));
  }

  /// 点评论里的时间、拖底部进度条之后：暂停着的话接着放。
  Future<void> seekAndPlay(Duration target) async {
    await seek(target);
    if (!playing) await _player?.play();
  }

  Future<void> _applyVolume() async => _player?.setVolume(volume);

  /// 换声音时用：在现在的音量上再乘 0 到 1。
  Future<void> setGain(double gain) async => _player?.setVolume(volumeForGain(volume, gain));

  double? _heldVolume;

  /// 开始和结束拖音量滑块。拖到头变成静音时，要记住的是拖之前的音量，不是快到头时的那一点点。
  @override
  void holdVolume() => _heldVolume = settings.muted ? null : settings.volume;
  @override
  void releaseVolume() => _heldVolume = null;

  @override
  void setVolume(double value) {
    final next = value.clamp(0, 100).toDouble();
    // 拖到 0 等于静音；再次取消静音时回到最后一次听得见的音量
    store.updateSettings(
      next == 0 ? settings.copyWith(volume: _heldVolume, muted: true) : settings.copyWith(volume: next, muted: false),
    );
    unawaited(_applyVolume());
    _notify();
  }

  void toggleMute() {
    store.updateSettings(settings.copyWith(muted: !settings.muted));
    unawaited(_applyVolume());
    _notify();
  }

  void setRate(double value) {
    store.updateSettings(settings.copyWith(rate: value));
    unawaited(_player?.setRate(rate));
    _notify();
  }

  void boost(bool on) {
    if (on == boosting || (on && !playing)) return;
    boosting = on;
    unawaited(_player?.setRate(rate));
    _notify();
  }

  void setAutoplayNext(bool value) {
    store.updateSettings(settings.copyWith(autoplayNext: value));
    _notify();
  }

  Future<void> selectQuality(int choice) async {
    store.updateSettings(settings.copyWith(quality: choice));
    _notify();
    // 已经在放这一档就不用重新打开；播放出错时再选一次当前档位等于重试
    if (choice == source?.quality && error == null) return;
    await _changeSource(choice);
  }

  /// 从现在的位置换一档清晰度。[always] 为 false 时，拿到的还是现在这一档就不重新打开。
  Future<void> _changeSource(int choice, {bool always = true}) async {
    final current = detail;
    if (current == null) return;
    final token = _partToken;
    try {
      final next = await client.playUrl(current.video.bvid, cid, qn: choice);
      if (token != _partToken) return;
      final same = next.quality == source?.quality;
      source = next;
      error = null;
      _troubleAt = null;
      _notify();
      if (same && !always) return;
      // open 会先把进度重置成 0，所以要在它之前记下当前位置，并作为起播位置传进去
      await _openSource(next, start: position > Duration.zero ? position : _partStart, play: playing || !_streamLoaded);
    } catch (failure) {
      _say(failure.toString());
    }
  }

  /// 自己刚发的弹幕先放进列表里。轨道分配假定按时间升序，所以要重新排。
  void addDanmaku(BiliDanmaku item) {
    danmaku = [...danmaku, item]..sort((a, b) => a.progressMs.compareTo(b.progressMs));
    _notify();
  }

  // ==================== 播放源 ====================

  /// 打开一个新的播放源（首次进入、换分 P、切清晰度）。CDN 请求头和外挂音轨见 [openBiliStreams]。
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

  Future<void> _openStreams(String videoUrl, String audioUrl, {Duration? start, required bool play}) async {
    final player = _player;
    if (player == null) return;
    _activeVideoUrl = videoUrl;
    _activeAudioUrl = audioUrl;
    _streamLoaded = false;
    await openBiliStreams(player, videoUrl: videoUrl, audioUrl: audioUrl, start: start, play: play);
  }

  void _showTrouble(String message) {
    _troubleAt = position;
    error = readableTrouble(message);
    // 一个画面都没出来就是真的放不了，播放器自己却会一直说在放
    if (!_streamLoaded) unawaited(_player?.pause());
    _notify();
  }

  /// mpv 的原话里带着整条播放地址，用户看不懂，也不该露出来。
  @visibleForTesting
  static String readableTrouble(String message) =>
      message.startsWith('Failed to open') || message.startsWith('Can not open external file')
      ? tr('连不上视频服务器，请检查网络后重试。')
      : message.replaceAll(RegExp(r'https?://\S+'), '').trim();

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
    void fail() {
      if (generation == _openGeneration) _showTrouble(message);
    }

    try {
      // 播放器点名打不开的那个放到最后：时好时坏的节点，探测时可能又是通的
      List<String> others(List<String> urls, String active) =>
          active.isNotEmpty && message.contains(active) ? [...urls.where((url) => url != active), active] : urls;
      final picture = await firstReachableUrl(others(current.videoUrls, _activeVideoUrl), probe);
      final sound = current.audioUrls.isEmpty
          ? ''
          : await firstReachableUrl(others(current.audioUrls, _activeAudioUrl), probe);
      if (_disposed || generation != _openGeneration) return;
      if (picture == null || sound == null || (picture == _activeVideoUrl && sound == _activeAudioUrl)) {
        fail();
        return;
      }
      CrashLog.warn('mpv-video', 'bili CDN stream failed, switching to a backup URL');
      await _openStreams(picture, sound, start: resumeAt, play: resumePlay);
    } catch (_) {
      fail();
    } finally {
      if (generation == _openGeneration) _switchingBackup = false;
    }
  }

  /// 记录实际生效的解码方式，排查「卡顿 / 黑屏」时看日志就能知道走的是哪条路径。
  Future<void> _logDecoder() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    await Future<void>.delayed(const Duration(seconds: 3));
    if (native != _player?.platform) return;
    try {
      final hwdec = await native.getProperty('hwdec-current');
      CrashLog.info('mpv-video', 'hwdec-current=$hwdec compat=${videoOutputCompat.value}');
    } catch (_) {
      // 只是诊断信息
    }
  }
}
