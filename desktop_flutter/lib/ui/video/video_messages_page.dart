import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_messages.dart';
import '../neko_theme.dart';
import 'video_badges.dart';
import 'video_chat_view.dart';
import 'video_feedback.dart';
import 'video_feedback_menu.dart';
import 'video_hub.dart';
import 'video_messages_state.dart';
import 'video_music_actions.dart';
import 'video_paging.dart';
import 'video_widgets.dart';

void openVideoMessages(BuildContext context, VideoHub hub, {MessageSession? peer}) {
  if (!hub.client.session.account.isLogin) {
    showBiliActionError(context, hub.client, tr('查看私信'), const BiliException('', -101));
    return;
  }
  unawaited(
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoMessagesPage(hub: hub, peer: peer))),
  );
}

/// 每隔一阵做一次；页面被盖住、窗口收起来时停。
class PollWhileVisible {
  PollWhileVisible(this._state, Duration every, void Function() action) {
    _timer = Timer.periodic(every, (_) {
      final life = WidgetsBinding.instance.lifecycleState;
      final hidden = life == AppLifecycleState.hidden || life == AppLifecycleState.paused;
      if (!_state.mounted || hidden || !(ModalRoute.of(_state.context)?.isCurrent ?? true)) return;
      action();
    });
  }

  final State _state;
  late final Timer _timer;

  void stop() => _timer.cancel();
}

/// B 站私信。宽窗口左边会话、右边聊天；窄窗口一次只显示一边。
class VideoMessagesPage extends StatefulWidget {
  const VideoMessagesPage({super.key, required this.hub, this.peer});

  final VideoHub hub;

  /// 直接打开和谁的聊天。
  final MessageSession? peer;

  @override
  State<VideoMessagesPage> createState() => _VideoMessagesPageState();
}

class _VideoMessagesPageState extends State<VideoMessagesPage> {
  BiliClient get client => widget.hub.client;
  late final list = MessageListState(client);
  late final PollWhileVisible _polling = PollWhileVisible(this, sessionsPoll, () => unawaited(list.refresh()));
  late final StreamSubscription<BiliAccount> _accounts;
  final scroll = ScrollController();
  ChatState? chat;

  @override
  void initState() {
    super.initState();
    unawaited(list.refresh());
    _polling;
    scroll.addListener(() {
      if (scroll.position.extentAfter < 300) unawaited(list.loadMore());
    });
    // 退出登录或换了账号，这里的内容就不是他的了
    final mid = client.session.account.mid;
    _accounts = client.session.changes.listen((account) {
      if (mounted && (!account.isLogin || account.mid != mid)) unawaited(Navigator.of(context).maybePop());
    });
    if (widget.peer case final peer?) chat = ChatState(client, peer);
  }

  @override
  void dispose() {
    _polling.stop();
    unawaited(_accounts.cancel());
    scroll.dispose();
    chat?.dispose();
    list.dispose();
    super.dispose();
  }

  void _open(MessageSession session) {
    // 粉丝团的群聊玩法多，在网页上看
    if (session.group) {
      unawaited(openVideoWeb(context, messageWebPage(session)));
      return;
    }
    list.opened(session);
    if (chat?.session.id == session.id) return;
    _show(ChatState(client, session));
  }

  void _show(ChatState? next) {
    final old = chat;
    setState(() => chat = next);
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  Future<void> _try(String action, Future<void> Function() run) async {
    try {
      await run();
    } catch (error) {
      if (mounted) showBiliActionError(context, client, action, error);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: NekoPalette.of(context).canvas,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 820;
          final chat = this.chat;
          final view = chat == null
              ? null
              : VideoChatView(
                  key: ObjectKey(chat),
                  hub: widget.hub,
                  state: chat,
                  // 从 UP 主页直接进来的，返回就回到那里
                  onBack: wide ? null : () => widget.peer != null ? Navigator.of(context).maybePop() : _show(null),
                );
          if (!wide) return view ?? _buildList(context);
          return Row(
            children: [
              SizedBox(width: 320, child: _buildList(context)),
              const VerticalDivider(width: 1),
              Expanded(
                child:
                    view ??
                    Center(
                      child: Text(
                        tr('选一个会话开始聊天'),
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _buildList(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(NekoSpace.sm),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back),
              tooltip: tr('返回'),
            ),
            const SizedBox(width: NekoSpace.xs),
            Expanded(child: Text(tr('B 站私信'), style: Theme.of(context).textTheme.titleLarge, maxLines: 1)),
            IconButton(
              onPressed: () => unawaited(list.refresh()),
              icon: const Icon(Icons.refresh, size: 20),
              tooltip: tr('刷新'),
            ),
          ],
        ),
      ),
      Expanded(
        child: ListenableBuilder(
          listenable: list,
          builder: (context, _) {
            if (list.sessions.isEmpty) {
              return Center(
                child: list.failure != null
                    ? VideoFailure(failure: list.failure!, client: client, onRetry: () => unawaited(list.retry()))
                    : list.loaded
                    ? Text(tr('还没有私信'))
                    : const CircularProgressIndicator(),
              );
            }
            return ListView.builder(
              controller: scroll,
              itemCount: list.sessions.length + 1,
              itemBuilder: (context, index) =>
                  index < list.sessions.length ? _buildSession(context, list.sessions[index]) : _buildEnd(),
            );
          },
        ),
      ),
    ],
  );

  Widget _buildEnd() => Padding(
    padding: const EdgeInsets.all(NekoSpace.md),
    child: Center(
      child: list.failure != null
          ? TextButton(onPressed: () => unawaited(list.retry()), child: Text(tr('加载失败，点击重试')))
          : list.hasMore
          ? TextButton(
              onPressed: list.loading ? null : () => unawaited(list.loadMore()),
              child: Text(list.loading ? tr('加载中…') : tr('加载更多')),
            )
          : null,
    ),
  );

  Widget _buildSession(BuildContext context, MessageSession session) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    final selected = chat?.session.id == session.id;
    return GestureDetector(
      key: ValueKey('session-${session.type}-${session.peer}'),
      onSecondaryTapUp: (details) => unawaited(_menu(context, session, details.globalPosition)),
      onLongPressStart: (details) => unawaited(_menu(context, session, details.globalPosition)),
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: .12)
            : session.pinned
            ? colors.onSurface.withValues(alpha: .04)
            : Colors.transparent,
        child: InkWell(
          onTap: () => _open(session),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: 10),
            child: Row(
              children: [
                VideoAvatar(url: session.face, radius: 21),
                const SizedBox(width: NekoSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              session.name.isEmpty ? tr('B 站用户') : session.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          if (session.pinned) ...[
                            Icon(Icons.push_pin, size: 12, color: colors.onSurfaceVariant),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            formatCommentTime(session.time ~/ 1000000),
                            style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (session.last?.summary ?? '').replaceAll('\n', ' '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: small,
                            ),
                          ),
                          if (session.muted) ...[
                            const SizedBox(width: 4),
                            Icon(Icons.notifications_off_outlined, size: 14, color: colors.onSurfaceVariant),
                          ],
                          if (session.unread > 0) ...[
                            const SizedBox(width: 6),
                            UnreadBadge(session.unread, quiet: session.muted),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, MessageSession session, Offset at) async {
    final size = MediaQuery.sizeOf(context);
    final run = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, size.width - at.dx, size.height - at.dy),
      items: [
        musicMenuItem(
          context,
          Icons.push_pin_outlined,
          session.pinned ? tr('取消置顶') : tr('置顶'),
          () => unawaited(_try(tr('置顶'), () => list.pin(session))),
        ),
        if (!session.group)
          musicMenuItem(
            context,
            Icons.notifications_off_outlined,
            session.muted ? tr('取消免打扰') : tr('免打扰'),
            () => unawaited(_try(tr('免打扰'), () => list.mute(session))),
          ),
        musicMenuItem(
          context,
          Icons.open_in_new,
          tr('在网页里看'),
          () => unawaited(openVideoWeb(context, messageWebPage(session))),
        ),
      ],
    );
    run?.call();
  }
}

class UnreadBadge extends StatelessWidget {
  const UnreadBadge(this.count, {super.key, this.quiet = false});

  final int count;

  /// 免打扰的用灰色。
  final bool quiet;

  @override
  Widget build(BuildContext context) => Badge(
    backgroundColor: quiet ? Theme.of(context).colorScheme.outline : null,
    label: Text(count > 99 ? '99+' : '$count'),
  );
}

/// 「我的」页上的私信按钮，带未读数。
class MessagesButton extends StatefulWidget {
  const MessagesButton({super.key, required this.hub});

  final VideoHub hub;

  @override
  State<MessagesButton> createState() => _MessagesButtonState();
}

class _MessagesButtonState extends State<MessagesButton> {
  int unread = 0;
  late final PollWhileVisible _polling = PollWhileVisible(this, sessionsPoll, () => unawaited(_check()));

  @override
  void initState() {
    super.initState();
    unawaited(_check());
    _polling;
  }

  @override
  void dispose() {
    _polling.stop();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final count = await widget.hub.client.messageUnread();
      if (mounted) setState(() => unread = count);
    } catch (_) {
      // 未读数只是提示，取不到就不显示
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton.tonal(
    onPressed: () {
      openVideoMessages(context, widget.hub);
      setState(() => unread = 0);
    },
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(tr('私信')),
        if (unread > 0) ...[const SizedBox(width: 6), UnreadBadge(unread)],
      ],
    ),
  );
}

/// 复制文字并提示一声。
void copyMessage(BuildContext context, String text) {
  unawaited(Clipboard.setData(ClipboardData(text: text)));
  showVideoToast(context, tr('已复制'));
}
