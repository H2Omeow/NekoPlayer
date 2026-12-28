import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_messages.dart';
import '../neko_theme.dart';
import 'comment_pictures.dart';
import 'video_badges.dart';
import 'video_comment_text.dart';
import 'video_feedback.dart';
import 'video_feedback_menu.dart';
import 'video_hub.dart';
import 'video_images.dart';
import 'video_messages_page.dart';
import 'video_messages_state.dart';
import 'video_music_actions.dart';
import 'video_paging.dart';
import 'video_widgets.dart';

/// 和一个人的聊天。
class VideoChatView extends StatefulWidget {
  const VideoChatView({super.key, required this.hub, required this.state, this.onBack});

  final VideoHub hub;
  final ChatState state;

  /// 窄窗口里返回会话列表；宽窗口没有。
  final VoidCallback? onBack;

  @override
  State<VideoChatView> createState() => _VideoChatViewState();
}

class _VideoChatViewState extends State<VideoChatView> {
  ChatState get state => widget.state;
  BiliClient get client => widget.hub.client;
  final input = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();
  late final PollWhileVisible _polling = PollWhileVisible(this, chatPoll, () => unawaited(state.poll()));

  @override
  void initState() {
    super.initState();
    if (!state.loaded) scheduleMicrotask(() => unawaited(state.open()));
    _polling;
    // 列表是倒着排的，往上翻就是往后滚
    scroll.addListener(() {
      if (scroll.position.extentAfter < 200 && state.failure == null) unawaited(state.loadOlder());
    });
  }

  @override
  void dispose() {
    _polling.stop();
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _try(String action, Future<void> Function() run) async {
    try {
      await run();
    } catch (error) {
      if (mounted) showBiliActionError(context, client, action, error);
    }
  }

  void _toBottom() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> _sendText() async {
    final text = input.text.trim();
    if (text.isEmpty || state.sending || !state.loaded) return;
    await _try(tr('发送'), () async {
      await state.sendText(text);
      if (!mounted) return;
      // 没发出去就把内容留在输入框里，不用重打
      if (input.text.trim() == text) input.clear();
      _toBottom();
    });
    if (mounted) focus.requestFocus();
  }

  Future<void> _sendPicture() async {
    final files = await pickPictures(many: false);
    if (files.isEmpty || !mounted) return;
    await _try(tr('发送图片'), () async {
      await state.sendPicture(files.first);
      if (mounted) _toBottom();
    });
  }

  Future<void> _recall(ChatMessage message) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('撤回这条消息？')),
        content: Text(tr('对方会看到你撤回了一条消息。')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('撤回'))),
        ],
      ),
    );
    if (sure == true && mounted) await _try(tr('撤回'), () => state.recall(message));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => Column(
      children: [
        _buildTitle(context),
        const Divider(height: 1),
        Expanded(child: _buildMessages(context)),
        _buildInput(context),
      ],
    ),
  );

  Widget _buildTitle(BuildContext context) {
    final session = state.session;
    return Padding(
      padding: const EdgeInsets.all(NekoSpace.sm),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            if (widget.onBack != null)
              IconButton(onPressed: widget.onBack, icon: const Icon(Icons.arrow_back), tooltip: tr('返回')),
            const SizedBox(width: NekoSpace.sm),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => widget.hub.openSpace(context, session.peer, name: session.name, face: session.face),
                child: Text(
                  session.name.isEmpty ? tr('B 站用户') : session.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            IconButton(
              onPressed: () => unawaited(openVideoWeb(context, messageWebPage(session))),
              icon: const Icon(Icons.open_in_new, size: 20),
              tooltip: tr('在网页里看'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessages(BuildContext context) {
    final failure = state.failure;
    final messages = state.messages;
    if (messages.isEmpty) {
      return Center(
        child: failure != null
            ? VideoFailure(failure: failure, client: client, onRetry: () => unawaited(state.open()))
            : state.loaded
            ? Text(
                tr('还没聊过，打个招呼吧'),
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              )
            : const CircularProgressIndicator(),
      );
    }
    final older = state.hasMore || failure != null;
    return ListView.builder(
      controller: scroll,
      reverse: true,
      padding: const EdgeInsets.all(NekoSpace.lg),
      itemCount: messages.length + (older ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == messages.length) {
          return Center(
            child: TextButton(
              onPressed: state.loading ? null : () => unawaited(state.loadOlder()),
              child: Text(
                state.loading
                    ? tr('加载中…')
                    : failure != null
                    ? tr('加载失败，点击重试')
                    : tr('查看更早的消息'),
              ),
            ),
          );
        }
        final at = messages.length - 1 - index;
        final message = messages[at];
        final before = at > 0 ? messages[at - 1] : null;
        return Column(
          key: ValueKey('message-${message.key.isEmpty ? message.seq : message.key}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 隔了五分钟以上才再写一次时间
            if (before == null || message.time - before.time > 300) _Line(formatCommentTime(message.time)),
            _buildBubble(context, message),
          ],
        );
      },
    );
  }

  Widget _buildBubble(BuildContext context, ChatMessage message) {
    final mine = message.sender == client.session.account.mid;
    final content = message.content;
    if (message.recalled) return _Line(mine ? tr('你撤回了一条消息') : tr('对方撤回了一条消息'));
    if (content is ChatTip) return _Line(content.text);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = mine ? colors.onPrimary : colors.onSurface;
    final style = theme.textTheme.bodyMedium?.copyWith(color: foreground, height: 1.5);
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    final (Widget body, VoidCallback? onTap) = switch (content) {
      ChatText(:final text) => (
        Padding(
          padding: padding,
          child: CommentText(message: text, emotes: state.emotes, style: style, collapsible: false),
        ),
        null,
      ),
      ChatPicture(:final picture) => (
        ImageThumbs(urls: [picture.url], aspect: picture.aspect, size: 130),
        null,
      ),
      final ChatCard card => (_Card(card: card, foreground: foreground), _openCard(card)),
      _ => (
        Padding(padding: padding, child: Text(tr('暂不支持的消息，点这里去网页看'), style: style)),
        () => unawaited(openVideoWeb(context, messageWebPage(state.session))),
      ),
    };
    void menu(Offset at) => unawaited(_menu(context, message, at));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onSecondaryTapUp: (details) => menu(details.globalPosition),
            onLongPressStart: (details) => menu(details.globalPosition),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Material(
                color: mine ? colors.primary : colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: onTap == null ? body : InkWell(onTap: onTap, child: body),
              ),
            ),
          ),
          if (message.auto)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                tr('自动回复'),
                style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  VoidCallback? _openCard(ChatCard card) {
    if (card.bvid.isNotEmpty) {
      return () => widget.hub.openVideo(
        context,
        BiliVideo(bvid: card.bvid, aid: 0, title: card.title, cover: card.cover, upName: ''),
      );
    }
    return card.url.isEmpty ? null : () => unawaited(openVideoWeb(context, card.url));
  }

  Future<void> _menu(BuildContext context, ChatMessage message, Offset at) async {
    final content = message.content;
    final items = [
      if (content is ChatText)
        musicMenuItem(context, Icons.copy_outlined, tr('复制'), () => copyMessage(context, content.text)),
      if (state.canRecall(message))
        musicMenuItem(context, Icons.undo, tr('撤回'), () => unawaited(_recall(message))),
    ];
    if (items.isEmpty) return;
    final size = MediaQuery.sizeOf(context);
    final run = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, size.width - at.dx, size.height - at.dy),
      items: items,
    );
    run?.call();
  }

  Widget _buildInput(BuildContext context) {
    final ready = state.loaded && !state.sending;
    return Padding(
      padding: const EdgeInsets.fromLTRB(NekoSpace.sm, NekoSpace.sm, NekoSpace.lg, NekoSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            onPressed: ready ? () => unawaited(_sendPicture()) : null,
            icon: const Icon(Icons.image_outlined),
            tooltip: tr('发图片'),
          ),
          Expanded(
            child: CallbackShortcuts(
              // 回车发送，Shift+回车换行
              bindings: {const SingleActivator(LogicalKeyboardKey.enter): () => unawaited(_sendText())},
              child: TextField(
                controller: input,
                focusNode: focus,
                minLines: 1,
                maxLines: 5,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(hintText: tr('输入消息…'), isDense: true, filled: true),
              ),
            ),
          ),
          const SizedBox(width: NekoSpace.sm),
          FilledButton(
            onPressed: ready && input.text.trim().isNotEmpty ? () => unawaited(_sendText()) : null,
            child: Text(state.sending ? tr('发送中…') : tr('发送')),
          ),
        ],
      ),
    );
  }
}

/// 居中的一行小字：时间、撤回和系统提示。
class _Line extends StatelessWidget {
  const _Line(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: NekoSpace.xl),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.card, required this.foreground});

  final ChatCard card;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final action = card.bvid.isNotEmpty
        ? tr('看视频')
        : card.url.isEmpty
        ? null
        : card.action.isEmpty
        ? tr('在网页里看')
        : card.action;
    return SizedBox(
      width: 280,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (card.cover.isNotEmpty)
            AspectRatio(aspectRatio: 16 / 9, child: VideoCoverImage(url: card.cover, width: 280, still: true)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (card.title.trim().isNotEmpty)
                  Text(
                    card.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(color: foreground),
                  ),
                if (card.text.trim().isNotEmpty)
                  Text(
                    card.text,
                    maxLines: 12,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: foreground),
                  ),
                if (action != null) Text('$action ›', style: text.labelMedium?.copyWith(color: foreground)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
