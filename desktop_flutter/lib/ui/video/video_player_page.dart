import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/video_settings.dart';
import '../app_shortcuts.dart';
import '../neko_theme.dart';
import 'danmaku_settings_sheet.dart';
import 'video_comments.dart';
import 'video_episodes.dart';
import 'video_download_dialog.dart';
import 'video_feedback.dart';
import 'video_fullscreen.dart';
import 'video_hub.dart';
import 'video_music_actions.dart';
import 'video_session.dart';
import 'video_stage.dart';
import 'video_watch_layout.dart';
import 'video_watch_widgets.dart';

/// 播放页。版式见 [VideoWatchLayout]。
///
/// 播放器和当前视频在 [VideoSession] 里，这一页只是把它摆出来，外加标题、互动、评论和推荐。
/// 所以关掉这一页视频还会接着放，再打开也不用重新加载；连播换到别的视频时页面内容跟着换。
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({super.key, required this.hub});

  final VideoHub hub;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  VideoHub get hub => widget.hub;
  BiliClient get client => hub.client;
  late final VideoSession session = hub.session!;
  VideoSettings get settings => session.settings;

  final focusNode = FocusNode();
  final scrollController = ScrollController();

  /// 播放器在页面、小窗、全屏之间换位置时靠它保持同一个实例，画面不中断。
  final _stageKey = GlobalKey<VideoStageState>();
  final _playerSlot = GlobalKey();
  final _viewport = GlobalKey();
  late final StreamSubscription<String> _messages;
  late final StreamSubscription<BiliAccount> _accounts;
  late bool _member;

  /// 视频已经停掉、页面还在退场动画里时，继续显示原来的标题。
  late BiliVideo video = session.video ?? const BiliVideo(bvid: '', aid: 0, title: '', cover: '', upName: '');
  BiliDetail? get detail => session.detail;

  bool fullscreen = false;

  /// 往下看评论时播放器滚出了画面，缩成右下角的小窗继续播。
  bool mini = false;
  bool _miniClosed = false;

  // 当前视频的互动状态；连播换了视频就重新取
  String _loadedFor = '';
  bool liked = false;
  bool favored = false;
  bool following = false;
  int coins = 0;
  bool actionBusy = false;
  int likeCount = 0;
  int coinCount = 0;
  int favCount = 0;
  List<BiliVideo> related = const [];

  /// 取不到时保持 null：页面上只是少一行数字。
  BiliUpCard? upCard;

  final danmakuFocus = FocusNode();
  final danmakuInput = TextEditingController();
  bool sendingDanmaku = false;

  @override
  void initState() {
    super.initState();
    hub.attachPage(this);
    session.addListener(_onSession);
    _messages = session.messages.listen((message) {
      if (mounted) showVideoToast(context, message);
    });
    _member = client.session.account.isLogin;
    _accounts = client.session.changes.listen(_onAccount);
    scrollController.addListener(_updateMini);
    _loadSide();
  }

  @override
  void dispose() {
    // 全屏中离开播放页（返回、切换分区）时恢复窗口。dispose 时界面树是锁定的，
    // 不能直接通知外壳重建，放到当前帧之后再做。
    if (fullscreen) scheduleMicrotask(() => unawaited(setVideoFullscreen(false)));
    session.removeListener(_onSession);
    unawaited(_messages.cancel());
    unawaited(_accounts.cancel());
    hub.detachPage(this);
    scrollController.dispose();
    focusNode.dispose();
    danmakuFocus.dispose();
    danmakuInput.dispose();
    super.dispose();
  }

  void _onSession() {
    if (!mounted) return;
    final now = session.video;
    if (now != null && now.bvid != video.bvid && scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
    setState(() {
      if (now != null) video = now;
    });
    _loadSide();
    _updateMini();
  }

  /// 视频信息到了之后再取互动状态、UP 主、推荐；同一个视频只取一次。
  void _loadSide() {
    final loaded = detail;
    if (loaded == null || loaded.video.bvid == _loadedFor) return;
    _loadedFor = loaded.video.bvid;
    setState(() {
      liked = favored = following = false;
      coins = 0;
      likeCount = loaded.likeCount;
      coinCount = loaded.coinCount;
      favCount = loaded.favCount;
      related = const [];
      upCard = null;
    });
    unawaited(_loadFollowState(loaded));
    unawaited(_loadRelation(loaded));
    unawaited(_loadUpCard(loaded));
    unawaited(_loadRelated(loaded));
  }

  /// 点赞、收藏、关注都是登录的那个人的；清晰度、字幕由 [VideoSession] 自己换。
  void _onAccount(BiliAccount account) {
    if (!mounted || account.isLogin == _member) return;
    _member = account.isLogin;
    setState(() {
      liked = favored = following = false;
      coins = 0;
    });
    final loaded = detail;
    if (loaded == null || !_member) return;
    unawaited(_loadFollowState(loaded));
    unawaited(_loadRelation(loaded));
  }

  bool _still(BiliDetail loaded) => mounted && _loadedFor == loaded.video.bvid;

  Future<void> _loadUpCard(BiliDetail loaded) async {
    if (loaded.ownerMid <= 0) return;
    try {
      final card = await client.upCard(loaded.ownerMid);
      if (_still(loaded)) setState(() => upCard = card);
    } catch (_) {
      // 粉丝数和投稿数只是附加信息，取不到就不显示
    }
  }

  Future<void> _loadRelated(BiliDetail loaded) async {
    // 推荐取不到不影响观看，过几秒再试一次就算了
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 3));
      if (!_still(loaded)) return;
      try {
        final list = await client.related(loaded.video.bvid);
        if (_still(loaded)) {
          setState(() => related = list.where((v) => v.bvid != loaded.video.bvid).take(20).toList());
        }
        return;
      } catch (_) {
        // 见上
      }
    }
  }

  Future<void> _loadRelation(BiliDetail loaded) async {
    try {
      final relation = await client.relation(loaded.video.aid);
      if (!_still(loaded)) return;
      setState(() {
        liked = relation.liked;
        favored = relation.favorited;
        coins = relation.coins;
      });
    } catch (_) {
      // 取不到已点赞/已收藏状态不影响观看，按未操作显示
    }
  }

  Future<void> _loadFollowState(BiliDetail loaded) async {
    if (loaded.ownerMid <= 0) return;
    final value = await client.isFollowing(loaded.ownerMid);
    if (_still(loaded)) setState(() => following = value);
  }

  // ==================== 全屏与小窗 ====================

  void _toggleFullscreen() {
    setState(() {
      fullscreen = !fullscreen;
      mini = false;
    });
    unawaited(setVideoFullscreen(fullscreen));
    _stageKey.currentState?.reveal();
    // 外壳换了布局，把键盘焦点拿回来，空格、方向键和 Esc 才能继续用
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !danmakuFocus.hasFocus) focusNode.requestFocus();
    });
  }

  /// 播放器整个滚出可视范围就换成小窗，滚回来再放回原位。
  void _updateMini() {
    if (fullscreen || !mounted) return;
    final slot = _playerSlot.currentContext?.findRenderObject();
    final viewport = _viewport.currentContext?.findRenderObject();
    if (slot is! RenderBox || viewport is! RenderBox || !slot.hasSize || !slot.attached) return;
    final gone = slot.localToGlobal(Offset(0, slot.size.height), ancestor: viewport).dy <= 0;
    if (!gone) _miniClosed = false;
    final next = gone && !_miniClosed && (mini || session.duration > Duration.zero);
    if (next != mini) setState(() => mini = next);
  }

  void _closeMini() {
    // 只是收起画面，声音照常放；滚回播放器之后再往下滚，小窗会重新出现
    _miniClosed = true;
    setState(() => mini = false);
  }

  void _backToPlayer() =>
      unawaited(scrollController.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOut));

  // ==================== 互动 ====================

  /// 点赞/投币/收藏/关注共用：进行中不重复提交，失败时说出真实原因，未登录时直接给登录入口。
  Future<void> _interact(String action, Future<void> Function() run) async {
    if (actionBusy) return;
    setState(() => actionBusy = true);
    try {
      await run();
    } catch (failure) {
      if (mounted) showBiliActionError(context, client, action, failure);
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  void _toast(String message) {
    if (mounted) showVideoToast(context, message);
  }

  Future<void> _toggleLike() async {
    final d = detail;
    if (d == null) return;
    final next = !liked;
    await _interact(tr('点赞'), () async {
      await client.like(d.video.aid, liked: next);
      if (!_still(d)) return;
      setState(() {
        liked = next;
        likeCount = math.max(0, likeCount + (next ? 1 : -1));
      });
    });
  }

  Future<void> _triple() async {
    final d = detail;
    if (d == null) return;
    await _interact(tr('三连'), () async {
      final result = await client.triple(d.video.aid);
      if (!_still(d)) return;
      setState(() {
        if (result.liked && !liked) likeCount++;
        if (result.favorited && !favored) favCount++;
        final total = math.min(2, coins + result.coins);
        coinCount += total - coins;
        coins = total;
        liked = liked || result.liked;
        favored = favored || result.favorited;
      });
      _toast(liked && favored && coins > 0 ? tr('三连成功') : tr('硬币没投成，可能是不够了'));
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
      await client.coin(d.video.aid, 1);
      if (!_still(d)) return;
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
      await client.favorite(d.video.aid, fav: next);
      if (!_still(d)) return;
      setState(() {
        favored = next;
        favCount = math.max(0, favCount + (next ? 1 : -1));
      });
      _toast(next ? tr('已收藏到默认收藏夹') : tr('已取消收藏'));
    });
  }

  Future<void> _toggleFollow() async {
    final d = detail;
    if (d == null || d.ownerMid <= 0) return;
    final next = !following;
    await _interact(tr('关注'), () async {
      await client.follow(d.ownerMid, follow: next);
      if (_still(d)) setState(() => following = next);
    });
  }

  Future<void> _sendDanmaku() async {
    final d = detail;
    final text = danmakuInput.text.trim();
    if (d == null || text.isEmpty || sendingDanmaku) return;
    final atMs = session.position.inMilliseconds;
    final cid = session.cid;
    setState(() => sendingDanmaku = true);
    try {
      await client.postDanmaku(cid: cid, aid: d.video.aid, content: text, progressMs: atMs);
      if (!mounted) return;
      danmakuInput.clear();
      if (session.cid == cid) {
        session.addDanmaku(
          BiliDanmaku(progressMs: atMs, mode: 1, fontSize: 25, color: 16777215, content: text),
        );
      }
      _toast(tr('弹幕已发送'));
    } catch (failure) {
      if (mounted) _toast(biliActionError(client, tr('发送弹幕'), failure));
    } finally {
      // 无论成败都要复位，否则一次异常就会让「发送」按钮永久不可用
      if (mounted) setState(() => sendingDanmaku = false);
    }
  }

  Future<void> _download(BiliDetail d) async {
    final part = session.part;
    final source = session.source;
    await downloadBiliVideo(
      context,
      hub,
      video: d.video,
      cid: session.cid,
      title: d.pages.length > 1 && part != null ? '${d.video.title} - P${part.page} ${part.title}' : d.video.title,
      durationSec: session.duration.inSeconds,
      qualities: source?.acceptQuality ?? const [],
      labelOf: source?.labelFor ?? qualityLabel,
      quality: source?.quality ?? settings.quality,
    );
  }

  Future<void> _share() async {
    final part = session.part;
    final suffix = part != null && part.page > 1 ? '?p=${part.page}' : '';
    await Clipboard.setData(ClipboardData(text: 'https://www.bilibili.com/video/${video.bvid}$suffix'));
    _toast(tr('链接已复制'));
  }

  // ==================== 键盘与设置 ====================

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || danmakuFocus.hasFocus || typingText) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // 上下键和 M 调音量，和网页播放器一致；按住可以连续调
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      session.setVolume(session.volume + (key == LogicalKeyboardKey.arrowUp ? 5 : -5));
      _stageKey.currentState?.showVolumeHint();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // 带 Ctrl 之类的是应用的快捷键
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isAltPressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyM) {
      session.toggleMute();
      _stageKey.currentState?.showVolumeHint();
    } else if (key == LogicalKeyboardKey.space) {
      unawaited(session.toggle());
    } else if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(session.seek(session.position + const Duration(seconds: 10)));
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(session.seek(session.position - const Duration(seconds: 10)));
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyD) {
      _updateDanmaku(settings.danmaku.copyWith(enabled: !settings.danmaku.enabled));
    } else if (key == LogicalKeyboardKey.escape && fullscreen) {
      _toggleFullscreen();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _updateDanmaku(DanmakuSettings next) {
    session.store.updateSettings(settings.copyWith(danmaku: next));
    setState(() {});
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
          session.store.resetDanmaku();
          setState(() {});
        },
      ),
    );
  }

  List<PopupMenuEntry<VoidCallback>> _musicMenu(BuildContext _) {
    final track = hub.currentTrack;
    final saved = track != null && hub.music!.favorites.contains(track.path);
    return [
      if (track != null) ...[
        musicMenuItem(
          context,
          Icons.playlist_play_rounded,
          tr('加入播放列表'),
          () => unawaited(hub.enqueueTracks(context, Future.value([track]))),
        ),
        if (!session.interactive && session.parts.length > 1)
          musicMenuItem(
            context,
            Icons.queue_music_rounded,
            tr('全部分 P 加入播放列表'),
            () => unawaited(hub.enqueueTracks(context, hub.tracksOf(video, allParts: true))),
          ),
        musicMenuItem(
          context,
          Icons.playlist_add_rounded,
          tr('添加到歌单…'),
          () => unawaited(hub.addToPlaylist(context, Future.value([track]))),
        ),
        musicMenuItem(
          context,
          saved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          saved ? tr('从「我喜欢」移除') : tr('收藏为歌曲'),
          () => hub.toggleFavoriteTrack(context, track),
        ),
      ],
      musicMenuHint(context),
    ];
  }

  // ==================== 界面 ====================

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: fullscreen ? Colors.black : NekoPalette.of(context).canvas,
    body: Focus(
      focusNode: focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: SafeArea(
        child: fullscreen
            ? _buildStage()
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
            child: mini ? const ColoredBox(color: Colors.black) : _buildStage(),
          ),
          danmakuBar: DanmakuBar(
            count: session.danmaku.length,
            enabled: settings.danmaku.enabled,
            onToggle: () => _updateDanmaku(settings.danmaku.copyWith(enabled: !settings.danmaku.enabled)),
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
            onTriple: () => unawaited(_triple()),
            onCoin: () => unawaited(_addCoin()),
            onFavorite: () => unawaited(_toggleFavorite()),
            onShare: () => unawaited(_share()),
            onDownload: d == null ? null : () => unawaited(_download(d)),
            onListen: hub.music == null || d == null ? null : () => unawaited(hub.listen(context)),
            menuBuilder: hub.music == null || d == null ? null : _musicMenu,
          ),
          description: VideoDescription(text: d?.desc ?? '', category: d?.tname ?? ''),
          comments: _buildComments(),
          uploader: UploaderCard(
            name: video.upName,
            face: (d?.ownerFace ?? '').isNotEmpty ? d!.ownerFace : video.upFace,
            card: upCard,
            following: following,
            onFollow: d == null || d.ownerMid <= 0 ? null : () => unawaited(_toggleFollow()),
            onOpen: d == null || d.ownerMid <= 0
                ? null
                : () => hub.openSpace(context, d.ownerMid, name: video.upName, face: d.ownerFace),
          ),
          episodes: VideoEpisodes.available(session) ? VideoEpisodes(session: session) : null,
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
              child: _buildStage(),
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

  Widget _buildStage() => VideoStage(
    key: _stageKey,
    session: session,
    title: video.title,
    mini: mini,
    fullscreen: fullscreen,
    danmakuFocus: danmakuFocus,
    danmakuInput: (_) => _buildDanmakuInput(onVideo: true),
    onFocus: focusNode.requestFocus,
    onToggleFullscreen: _toggleFullscreen,
    onDanmakuSettings: () => unawaited(_openDanmakuSettings()),
    onBackToPlayer: _backToPlayer,
    onCloseMini: _closeMini,
  );

  Widget _buildComments() {
    final d = detail;
    if (d == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
        child: Center(
          child: session.loading
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : const SizedBox.shrink(),
        ),
      );
    }
    return VideoComments(
      key: ValueKey('comments-${d.video.aid}'),
      hub: hub,
      aid: d.video.aid,
      count: d.replyCount,
      upMid: d.ownerMid,
      onSeek: (at) => unawaited(session.seekAndPlay(at)),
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
        for (final item in related)
          RelatedVideoTile(video: item, hub: hub, onTap: () => hub.openVideo(context, item)),
      ],
    );
  }
}
