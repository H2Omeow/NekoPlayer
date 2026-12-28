import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_client.dart';
import '../../../video/bili_live.dart';
import '../../app_shortcuts.dart';
import '../../neko_theme.dart';
import '../danmaku_settings_sheet.dart';
import '../video_badges.dart';
import '../video_feedback.dart';
import '../video_fullscreen.dart';
import '../video_hub.dart';
import '../video_paging.dart';
import '../video_watch_widgets.dart';
import '../video_widgets.dart';
import 'live_chat_pane.dart';
import 'live_prefs.dart';
import 'live_report_dialog.dart';
import 'live_session.dart';
import 'live_stage.dart';
import 'live_widgets.dart';

enum _Tab { chat, host, online, guards }

/// 直播间。宽窗口左边是画面和主播，右边是聊天；窄窗口上下排。
class LiveRoomPage extends StatefulWidget {
  const LiveRoomPage({super.key, required this.hub, required this.roomId});

  final VideoHub hub;
  final int roomId;

  @override
  State<LiveRoomPage> createState() => _LiveRoomPageState();
}

class _LiveRoomPageState extends State<LiveRoomPage> {
  VideoHub get hub => widget.hub;
  BiliClient get client => hub.client;
  late LiveSession session = hub.live!;

  final focusNode = FocusNode();
  final inputFocus = FocusNode();
  final input = TextEditingController();
  final _stageKey = GlobalKey<LiveStageState>();
  bool fullscreen = false;
  bool sending = false;
  bool followBusy = false;
  _Tab tab = _Tab.chat;
  Timer? _clock;

  late PagedLoader<LiveRankUser> online = _rank();
  late PagedLoader<LiveRankUser> guards = _guards();

  PagedLoader<LiveRankUser> _rank() => PagedLoader(
    (_) async => (items: await client.live.onlineRank(session.room!), hasMore: false),
    keyOf: (user) => user.key,
  );
  PagedLoader<LiveRankUser> _guards() =>
      PagedLoader((page) => client.live.guards(session.room!, page), keyOf: (user) => user.key);

  @override
  void initState() {
    super.initState();
    unawaited(LivePrefs.instance.load());
    hub.attachLivePage(this);
    session.addListener(_onSession);
    // 开播多久了，半分钟更新一次
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 从这里点开视频时直播已经停了，回来接着看
    if (!(ModalRoute.of(context)?.isCurrent ?? true) || !session.closed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !session.closed || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final next = hub.resumeRoom(widget.roomId);
      setState(() {
        session.removeListener(_onSession);
        session = next..addListener(_onSession);
        online.dispose();
        guards.dispose();
        online = _rank();
        guards = _guards();
      });
    });
  }

  @override
  void dispose() {
    if (fullscreen) scheduleMicrotask(() => unawaited(setVideoFullscreen(false)));
    session.removeListener(_onSession);
    hub.detachLivePage(this);
    _clock?.cancel();
    online.dispose();
    guards.dispose();
    focusNode.dispose();
    inputFocus.dispose();
    input.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  void _toast(String text) {
    if (mounted) showVideoToast(context, text);
  }

  // ==================== 互动 ====================

  /// 没登录就先给登录入口。
  bool _needLogin() {
    if (client.session.account.isLogin) return false;
    showBiliLogin(context, client);
    return true;
  }

  Future<void> _send() async {
    final text = input.text.trim();
    if (text.isEmpty || sending || _needLogin()) return;
    if (text.characters.length > session.danmakuLength) {
      return _toast(tr('最多能发 {count} 个字', {'count': session.danmakuLength}));
    }
    setState(() => sending = true);
    try {
      await client.live.send(session.realId, text);
      input.clear();
    } catch (failure) {
      if (mounted) showBiliActionError(context, client, tr('发送弹幕'), failure);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void _like() {
    if (_needLogin()) return;
    session.like((failure) {
      if (mounted) showBiliActionError(context, client, tr('点赞'), failure);
    });
  }

  Future<void> _follow() async {
    if (followBusy || _needLogin()) return;
    setState(() => followBusy = true);
    try {
      await session.toggleFollow();
    } catch (failure) {
      if (mounted) showBiliActionError(context, client, tr('关注'), failure);
    } finally {
      if (mounted) setState(() => followBusy = false);
    }
  }

  void _report() {
    if (!_needLogin()) unawaited(showLiveReport(context, session));
  }

  void _toggleFullscreen() {
    setState(() => fullscreen = !fullscreen);
    unawaited(setVideoFullscreen(fullscreen));
    _stageKey.currentState?.reveal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !inputFocus.hasFocus) focusNode.requestFocus();
    });
  }

  Future<void> _danmakuSettings() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Theme.of(context).colorScheme.surface,
    constraints: const BoxConstraints(maxWidth: 520),
    isScrollControlled: true,
    builder: (context) => DanmakuSettingsSheet(
      settings: session.settings.danmaku,
      onChange: session.updateDanmaku,
      onReset: () {
        session.store.resetDanmaku();
        _onSession();
      },
    ),
  );

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || inputFocus.hasFocus || typingText) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      session.setVolume(session.volume + (key == LogicalKeyboardKey.arrowUp ? 5 : -5));
      _stageKey.currentState?.showVolumeHint();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isAltPressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyM) {
      session.toggleMute();
      _stageKey.currentState?.showVolumeHint();
    } else if (key == LogicalKeyboardKey.space) {
      unawaited(session.toggle());
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyR) {
      unawaited(session.refresh());
    } else if (key == LogicalKeyboardKey.keyD) {
      final danmaku = session.settings.danmaku;
      session.updateDanmaku(danmaku.copyWith(enabled: !danmaku.enabled));
    } else if (key == LogicalKeyboardKey.escape && fullscreen) {
      _toggleFullscreen();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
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
            ? _stage()
            : LayoutBuilder(
                builder: (context, box) => box.maxWidth >= 900 ? _buildWide(context, box) : _buildNarrow(context, box),
              ),
      ),
    ),
  );

  Widget _stage() => LiveStage(
    key: _stageKey,
    session: session,
    fullscreen: fullscreen,
    onFocus: focusNode.requestFocus,
    onToggleFullscreen: _toggleFullscreen,
    onDanmakuSettings: () => unawaited(_danmakuSettings()),
    inputFocus: inputFocus,
    danmakuInput: (_) => _input(onVideo: true),
  );

  Widget _input({bool onVideo = false}) => DanmakuInput(
    controller: input,
    focusNode: inputFocus,
    sending: sending,
    onVideo: onVideo,
    onSend: () => unawaited(_send()),
    onLeave: focusNode.requestFocus,
  );

  Widget _buildWide(BuildContext context, BoxConstraints box) {
    const side = 340.0;
    final width = box.maxWidth - side - NekoSpace.lg * 3;
    // 竖屏直播给高一点，横屏的按 16:9，都不超过窗口的大半
    final portrait = session.play?.portrait ?? false;
    final height = math.min(portrait ? box.maxHeight * .8 : width * 9 / 16, box.maxHeight * .8);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _buildTitle(context)),
                SliverToBoxAdapter(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(NekoRadius.control),
                    child: SizedBox(height: height, child: _stage()),
                  ),
                ),
                SliverToBoxAdapter(child: _buildHost(context)),
                ..._hostSlivers(context),
              ],
            ),
          ),
          const SizedBox(width: NekoSpace.lg),
          SizedBox(
            width: side,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: NekoSpace.lg),
              child: _buildSide(context, const [_Tab.chat, _Tab.online, _Tab.guards]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNarrow(BuildContext context, BoxConstraints box) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm), child: _buildTitle(context)),
      SizedBox(height: math.min(box.maxWidth * 9 / 16, box.maxHeight * .45), child: _stage()),
      Padding(padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg), child: _buildHost(context)),
      Expanded(child: _buildSide(context, _Tab.values)),
    ],
  );

  String _liveTime(int startedAt) {
    final minutes = (DateTime.now().millisecondsSinceEpoch ~/ 1000 - startedAt) ~/ 60;
    if (startedAt <= 0 || minutes < 0) return '';
    if (minutes < 1) return tr('刚刚开播');
    if (minutes < 60) return tr('已播 {minutes} 分钟', {'minutes': minutes});
    return tr('已播 {hours} 小时 {minutes} 分', {'hours': minutes ~/ 60, 'minutes': minutes % 60});
  }

  Widget _buildTitle(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w400,
    );
    final room = session.room;
    final facts = room == null
        ? [if (session.error case final failure?) biliErrorText(failure) else tr('加载中…')]
        : [
            switch (session.status) {
              LiveStatus.live => _liveTime(room.startedAt),
              LiveStatus.round => tr('轮播中'),
              LiveStatus.offline => tr('未开播'),
            },
            room.areaText,
            if (session.status != LiveStatus.offline) audienceText(session.watched, session.online),
          ].where((part) => part.isNotEmpty);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back, size: 20),
            tooltip: tr('返回'),
          ),
          const SizedBox(width: NekoSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  room?.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w500),
                ),
                Text(facts.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                if (session.notice.isNotEmpty)
                  Text(session.notice, style: small?.copyWith(color: theme.colorScheme.error)),
              ],
            ),
          ),
          if (session.error != null)
            TextButton(onPressed: () => unawaited(session.refresh()), child: Text(tr('重试')))
          else
            PopupMenuButton<VoidCallback>(
              tooltip: tr('更多'),
              onSelected: (run) => run(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => unawaited(copyLink(context, liveLink(session.realId))),
                  child: Text(tr('复制链接')),
                ),
                PopupMenuItem(
                  value: () => unawaited(openWeb(context, liveLink(session.realId))),
                  child: Text(tr('在浏览器打开')),
                ),
                PopupMenuItem(value: _report, child: Text(tr('举报直播间'))),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildHost(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final room = session.room;
    void open() {
      if (room != null) hub.openSpace(context, room.uid, name: room.uname, face: room.face);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
      child: Row(
        children: [
          InkWell(
            onTap: room == null ? null : open,
            customBorder: const CircleBorder(),
            child: VideoAvatar(url: room?.face ?? '', radius: 21),
          ),
          const SizedBox(width: NekoSpace.md),
          Expanded(
            child: InkWell(
              onTap: room == null ? null : open,
              borderRadius: BorderRadius.circular(NekoRadius.control),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(room?.uname ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  Text(
                    room == null ? '' : tr('{count} 粉丝', {'count': formatCount(room.followers)}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (session.status != LiveStatus.offline)
            TextButton.icon(
              onPressed: room == null ? null : _like,
              icon: const Icon(Icons.thumb_up_outlined, size: 18),
              label: Text(session.likes > 0 ? formatCount(session.likes) : tr('点赞')),
            ),
          const SizedBox(width: NekoSpace.sm),
          if (session.following)
            FilledButton.tonal(onPressed: followBusy ? null : () => unawaited(_follow()), child: Text(tr('已关注')))
          else
            FilledButton(
              onPressed: room == null || followBusy ? null : () => unawaited(_follow()),
              child: Text(tr('关注')),
            ),
        ],
      ),
    );
  }

  /// 公告、简介和主播最近的视频。
  List<Widget> _hostSlivers(BuildContext context) {
    final theme = Theme.of(context);
    final room = session.room;
    final about = [
      (tr('公告'), room?.notice ?? ''),
      (tr('简介'), room?.description ?? ''),
      (tr('标签'), room?.tags.join(' · ') ?? ''),
    ].where((part) => part.$2.isNotEmpty);
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (name, text) in about) ...[
              Text(name, style: theme.textTheme.titleSmall),
              const SizedBox(height: NekoSpace.xs),
              SelectableText(
                text,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.6),
              ),
              const SizedBox(height: NekoSpace.lg),
            ],
            if (session.videos.isNotEmpty)
              Row(
                children: [
                  Expanded(child: Text(tr('主播的视频'), style: theme.textTheme.titleMedium)),
                  TextButton(
                    onPressed: () => hub.openSpace(context, room!.uid, name: room.uname, face: room.face),
                    child: Text(tr('查看全部')),
                  ),
                ],
              ),
            const SizedBox(height: NekoSpace.sm),
          ],
        ),
      ),
      VideoGridSliver(
        count: session.videos.length,
        itemBuilder: (context, index) => VideoGridCard(
          video: session.videos[index],
          hub: hub,
          showUploader: false,
          onTap: () => hub.openVideo(context, session.videos[index]),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: NekoSpace.xxl)),
    ];
  }

  Widget _buildSide(BuildContext context, List<_Tab> tabs) {
    final colors = Theme.of(context).colorScheme;
    // 没开播就没人聊天，窄窗口里直接看主播的其他内容
    final offline = session.status == LiveStatus.offline;
    final fallback = offline && tabs.contains(_Tab.host) ? _Tab.host : _Tab.chat;
    final current = tab == _Tab.chat || !tabs.contains(tab) ? fallback : tab;
    final guardCount = session.room?.guards ?? 0;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(NekoRadius.card),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
            child: Row(
              children: [
                for (final item in tabs)
                  if (item != _Tab.chat || fallback == _Tab.chat)
                    TextButton(
                      onPressed: () {
                        // 高能榜一直在变，每次打开都看最新的
                        if (item == _Tab.online && item != tab && online.started) unawaited(online.refresh());
                        setState(() => tab = item);
                      },
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        foregroundColor: item == current ? colors.primary : colors.onSurfaceVariant,
                      ),
                      child: Text(switch (item) {
                        _Tab.chat => tr('聊天'),
                        _Tab.host => tr('主播'),
                        _Tab.online => tr('高能榜'),
                        _Tab.guards => guardCount > 0 ? '${tr('大航海')} $guardCount' : tr('大航海'),
                      }),
                    ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant.withValues(alpha: .5)),
          Expanded(
            child: switch (current) {
              _Tab.chat => LiveChatPane(session: session),
              _Tab.host => Padding(
                padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.lg, NekoSpace.lg, 0),
                child: CustomScrollView(slivers: _hostSlivers(context)),
              ),
              _Tab.online => _RankList(key: const ValueKey('online'), hub: hub, session: session, loader: online),
              _Tab.guards => _RankList(key: const ValueKey('guards'), hub: hub, session: session, loader: guards),
            },
          ),
          if (current == _Tab.chat && !offline)
            Padding(
              padding: const EdgeInsets.all(NekoSpace.sm),
              child: Row(
                children: [
                  const LiveActivityToggle(),
                  Expanded(child: _input()),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RankList extends StatelessWidget {
  const _RankList({super.key, required this.hub, required this.session, required this.loader});

  final VideoHub hub;
  final LiveSession session;
  final PagedLoader<LiveRankUser> loader;

  @override
  Widget build(BuildContext context) {
    if (session.room == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PagedScrollView<LiveRankUser>(
      loader: loader,
      client: hub.client,
      emptyText: tr('榜上还没有人'),
      slivers: (context, items) => [
        SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, index) {
            final user = items[index];
            return InkWell(
              onTap: user.uid == 0 ? null : () => hub.openSpace(context, user.uid, name: user.name, face: user.face),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${user.rank}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: user.rank <= 3 ? colors.primary : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    VideoAvatar(url: user.face, radius: 16),
                    const SizedBox(width: NekoSpace.md),
                    Expanded(child: Text(user.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text(
                      user.score > 0 ? formatCount(user.score) : guardName(user.guardLevel),
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
