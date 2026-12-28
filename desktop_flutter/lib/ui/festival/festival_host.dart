import 'dart:async';

import 'package:flutter/material.dart';

import '../../appearance_controller.dart';
import '../../cloud/cloud_files_client.dart';
import '../../data/account_store.dart';
import '../../festival/festival_clock.dart';
import '../../festival/fortune.dart';
import '../../festival/midnight_plan.dart';
import '../../festival/midnight_show.dart';
import '../../festival/new_year.dart';
import '../../festival/red_envelope.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../social_controller.dart';
import '../cloud_files_page.dart';
import '../toast.dart';
import '../video/video_fullscreen.dart';
import '../video/video_hub.dart';
import '../video/video_stage.dart';
import 'fortune_dialog.dart';
import 'midnight_overlay.dart';
import 'midnight_players.dart';
import 'midnight_song_dialog.dart';
import 'red_envelope_dialog.dart';

/// 元旦的活动：零点那一刻、踩点跨年、红包、歌签，还有收到头像框时说一声。包在主界面外面。
class FestivalHost extends StatefulWidget {
  const FestivalHost({
    super.key,
    required this.player,
    required this.social,
    required this.accounts,
    required this.videoHub,
    required this.navigator,
    required this.onLogin,
    required this.onOpenProfile,
    this.loadCards,
    required this.child,
  });

  final PlayerController player;
  final SocialController social;
  final AccountStore accounts;
  final VideoHub videoHub;

  /// 内容区的导航，视频页在这里打开。
  final GlobalKey<NavigatorState> navigator;
  final VoidCallback onLogin;
  final void Function(String userId) onOpenProfile;

  /// 问云存储里有哪些卡；测试里换成假的。
  final Future<CloudState> Function()? loadCards;
  final Widget child;

  @override
  State<FestivalHost> createState() => FestivalHostState();
}

/// 主页的卡片从这里拿到当天的活动；没有 [FestivalHost] 包着时是 null。
class FestivalScope extends InheritedWidget {
  const FestivalScope({super.key, required this.host, required super.child});
  final FestivalHostState host;

  static FestivalHostState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FestivalScope>()?.host;

  @override
  bool updateShouldNotify(FestivalScope old) => old.host != host;
}

class FestivalHostState extends State<FestivalHost> {
  /// 零点前这么久盖上倒数。
  static const _count = Duration(seconds: 10);

  /// 电脑睡着时定时器也停着，醒来最多晚这么久重新算。
  static const _walk = Duration(seconds: 5);

  final envelope = RedEnvelope();
  final fortunes = FortuneBox();
  MidnightShow? _show;

  /// 踩点跨年；没有外观设置的界面里是 null，活动都不出现。
  MidnightShow? get show => _show;

  AppearanceController? _appearance;
  late final AppLifecycleListener _window;
  bool _windowShown = true;

  /// 露在外面的那张主页卡片。
  Object? _home;
  Timer? _timer;

  OverlayEntry? _overlay;

  /// 已经被用户关掉的那一年，不再盖第二次。
  int? _closed;
  bool _overVideo = false;
  bool _planned = false;
  bool _envelopeOpen = false;
  bool _checking = false;

  FestivalClock? get _clock => _appearance?.festival;
  NewYearMoment? get _moment => _appearance?.newYear;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _windowShown = state != AppLifecycleState.hidden && state != AppLifecycleState.paused;
    _window = AppLifecycleListener(
      onShow: () {
        _windowShown = true;
        _changed();
      },
      onHide: () {
        _windowShown = false;
        _timer?.cancel();
        _removeOverlay();
      },
    );
    videoFullscreen.addListener(_changed);
    widget.social.addListener(_tellFrame);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appearance = AppearanceScope.maybeOf(context);
    // 上面盖着别的窗口时先不弹红包，关掉以后会再走到这里
    ModalRoute.isCurrentOf(context);
    if (appearance != null && _show == null) {
      _appearance = appearance;
      appearance.festival.addListener(_changed);
      _show = MidnightShow(
        clock: appearance.festival,
        enabled: () => appearance.festivalTheme != FestivalTheme.off,
        videoPlayer: (video) => MidnightVideoPlayer(widget.videoHub, _clearStage, video),
        songPlayer: (track) => MidnightSongPlayer(widget.player, track),
        onTrouble: _trouble,
      );
      unawaited(_show!.restore());
      unawaited(fortunes.restore());
      unawaited(envelope.restore().then((_) => _changed()));
    }
    _changed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _removeOverlay();
    _window.dispose();
    videoFullscreen.removeListener(_changed);
    widget.social.removeListener(_tellFrame);
    _clock?.removeListener(_changed);
    _show?.dispose();
    envelope.dispose();
    fortunes.dispose();
    super.dispose();
  }

  /// 时间、设置、窗口变了，重新看看该做什么。可能正在重建界面，所以等这一帧画完。
  void _changed() {
    if (!mounted || _checking) return;
    _checking = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _checking = false;
        if (!mounted) return;
        _show?.refresh();
        _schedule();
        _tellFrame();
        _offerEnvelope();
      })
      ..ensureVisualUpdate();
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  // ==================== 零点那一刻 ====================

  void _schedule() {
    _timer?.cancel();
    final clock = _clock;
    if (clock == null || !_windowShown || _moment == null) return;
    final left = NewYear.toMidnight(clock.local);
    if (left <= Duration.zero) return;
    if (left > _count) {
      final wait = left - _count;
      _timer = Timer(wait < _walk ? wait : _walk, _schedule);
      return;
    }
    if (videoFullscreen.value && !_playingVideo) {
      // 全屏看着别的视频，不盖住，到点说一声就好
      _timer = Timer(left, () {
        if (mounted) _say(tr('{year}，新年快乐', {'year': NewYear.nearest(clock.local)}));
      });
      return;
    }
    if (_overlay == null && _closed != NewYear.nearest(clock.local)) _countDown(clock);
  }

  /// 踩点的那个视频正放在眼前；收到底部接着听的不算。
  bool get _playingVideo =>
      _show!.showing && (_show!.plan?.video ?? false) && widget.videoHub.pageVisible;

  /// 视频画面在窗口里的位置；页面里、小窗和全屏都是同一个 [VideoStage]。
  Rect? _videoPicture() {
    if (!mounted) return null;
    final window = Overlay.of(context, rootOverlay: true).context;
    RenderBox? picture;
    void look(Element element) {
      if (element.widget is VideoStage) {
        // 压在下面的视频页也在，要最上面的
        if (element.renderObject case final RenderBox box? when box.attached && box.hasSize) picture = box;
      } else {
        element.visitChildElements(look);
      }
    }

    window.visitChildElements(look);
    final box = picture;
    if (box == null) return null;
    return MatrixUtils.transformRect(box.getTransformTo(window.findRenderObject()), Offset.zero & box.size);
  }

  void _countDown(FestivalClock clock) {
    final show = _show!;
    _overVideo = _planned = false;
    final entry = _overlay = OverlayEntry(
      builder: (context) => ListenableBuilder(
        listenable: show,
        builder: (context, _) {
          // 过了零点计划就清掉了，这里要记着
          if (_playingVideo) _overVideo = true;
          if (show.plan != null) _planned = true;
          final video = _planned ? null : clock.video;
          return MidnightOverlay(
            clock: clock,
            overVideo: _overVideo,
            picture: _videoPicture,
            fireworks: !_appearance!.performanceUiEnabled && !MediaQuery.disableAnimationsOf(context),
            watchLabel: video == null ? null : watchLabel(video),
            onWatch: () {
              _dismissOverlay();
              watchVideo();
            },
            onClose: _closeOverlay,
          );
        },
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  void _dismissOverlay() {
    _closed = _clock?.moment?.year;
    _removeOverlay();
  }

  void _closeOverlay() {
    _dismissOverlay();
    // 等着它收起来的红包可以出来了
    _changed();
  }

  void _removeOverlay() {
    final entry = _overlay;
    if (entry == null) return;
    _overlay = null;
    entry
      ..remove()
      ..dispose();
  }

  // ==================== 踩点跨年 ====================

  String watchLabel(MidnightVideo video) => tr('看{name}', {'name': midnightVideoName(video)});

  /// 视频页开在内容区里，先收起盖在上面的窗口。
  NavigatorState? _clearStage() {
    if (!mounted) return null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    return widget.navigator.currentState;
  }

  void watchVideo() {
    final video = _clock?.video;
    if (video == null) return;
    if (_clearStage() case final navigator?) {
      unawaited(watchMidnightVideo(widget.videoHub, navigator, video));
    }
  }

  Future<void> choosePlan() async {
    final show = _show;
    if (show == null) return;
    final plan = await showMidnightSongDialog(context, clock: show.clock, player: widget.player);
    if (plan != null && mounted) show.choose(plan);
  }

  void _trouble(MidnightPlan plan) {
    if (!mounted) return;
    _say(
      plan.track == null
          ? tr('零点的视频没能放出来')
          : tr('「{title}」放不了，零点就不换歌了', {'title': plan.track!.title}),
    );
  }

  // ==================== 头像框、红包、歌签 ====================

  void _tellFrame() {
    final social = widget.social;
    if (!mounted || social.newFrame == null || !_windowShown || videoFullscreen.value || _overlay != null) return;
    social.newFrame = null;
    // 红包里就有它，不说第二遍
    final moment = _moment;
    if (moment != null && moment.arrived && (_envelopeOpen || envelope.isNew(moment.year))) return;
    showActionToast(
      context,
      tr('收到一个元旦头像框，已经戴上了'),
      label: tr('去看看'),
      onPressed: (_) => widget.onOpenProfile(social.userId),
    );
  }

  /// 主页的卡片 [card] 露出来了，或者被盖住、撤掉了；第一次看到主页时弹红包。
  void homeShown(Object card, {required bool visible}) {
    if (visible == (_home == card)) return;
    _home = visible ? card : null;
    if (visible) _changed();
  }

  void _offerEnvelope() {
    if (!mounted || !_windowShown || _home == null || _overlay != null || _envelopeOpen) return;
    final moment = _moment;
    if (moment == null || !moment.arrived || !envelope.isNew(moment.year)) return;
    if (ModalRoute.isCurrentOf(context) == false) return;
    openEnvelope(moment.year);
  }

  Future<void> openEnvelope(int year) async {
    if (_envelopeOpen) return;
    _envelopeOpen = true;
    if (envelope.isNew(year)) envelope.show(year);
    await showDialog<void>(
      context: context,
      builder: (_) => RedEnvelopeDialog(
        year: year,
        social: widget.social,
        loadCards:
            widget.loadCards ?? CloudFilesClient(token: () => widget.accounts.siteToken).state,
        onOpened: () => envelope.open(year),
        onLogin: widget.onLogin,
        onProfile: () => widget.onOpenProfile(widget.social.userId),
        onCloud: _openCloud,
      ),
    );
    _envelopeOpen = false;
  }

  void _openCloud() => widget.navigator.currentState?.push(
    MaterialPageRoute<void>(
      builder: (_) => CloudFilesPage(
        accounts: widget.accounts,
        social: widget.social,
        player: widget.player,
        onLogin: widget.onLogin,
      ),
    ),
  );

  Future<void> drawFortune() async {
    final clock = _clock;
    if (clock == null) return;
    final player = widget.player;
    final favorites = [
      for (final track in player.tracks)
        if (player.favorites.contains(track.path) && !player.isMissing(track)) track,
    ];
    final recent = [
      for (final track in player.recent)
        if (!player.isMissing(track)) track,
    ];
    final fortune = fortunes.draw(clock.local, favorites.isEmpty ? recent : favorites);
    await showFortuneDialog(
      context,
      fortune,
      onPlay: () => unawaited(player.play([fortune.track!], 0)),
    );
  }

  @override
  Widget build(BuildContext context) => FestivalScope(host: this, child: widget.child);
}
