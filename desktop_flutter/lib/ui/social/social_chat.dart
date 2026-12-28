import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/library.dart';
import '../../domain/social.dart';
import '../../domain/social_community.dart';
import '../../data/social_community_repository.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../social_controller.dart';
import '../../social_pictures.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import 'social_controls.dart';
import 'social_images.dart';
import 'social_profile.dart';
import 'social_report.dart';
import 'social_widgets.dart';

/// 和一个人写到一半的消息，换到别的聊天再回来还在。
class ChatDraft {
  ChatDraft(SocialController social) : pictures = PictureUploads(social.repository.uploadImage);

  final text = TextEditingController();
  final PictureUploads pictures;

  /// 引用的那条消息。
  SocialMessage? quote;
  bool disposed = false;

  void dispose() {
    disposed = true;
    text.dispose();
    pictures.dispose();
  }
}

/// 打开着的一个聊天。
class SocialChatView extends StatefulWidget {
  const SocialChatView({
    super.key,
    required this.social,
    required this.player,
    required this.conversation,
    required this.draft,
    this.onOpenShare,
  });
  final SocialController social;
  final PlayerController player;
  final SocialConversation conversation;
  final ChatDraft draft;
  final void Function(Track track)? onOpenShare;

  @override
  State<SocialChatView> createState() => _SocialChatViewState();
}

class _SocialChatViewState extends State<SocialChatView> {
  final scroll = ScrollController();
  final focus = FocusNode();
  final _rows = <String, GlobalKey>{};

  /// 刚从引用跳过去的那条，亮一下。
  String? _marked;
  Timer? _markTimer;
  bool _sending = false;

  SocialController get social => widget.social;
  ChatDraft get draft => widget.draft;
  SocialConversation get conversation => widget.conversation;

  @override
  void dispose() {
    _markTimer?.cancel();
    scroll.dispose();
    focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    final draft = this.draft;
    if (_sending) return;
    final body = draft.text.text.trim();
    final quote = draft.quote;
    if (draft.pictures.isEmpty) {
      if (body.isEmpty) return;
      draft.text.clear();
      setState(() => draft.quote = null);
      final sent = await social.sendText(body, replyTo: quote?.id ?? '');
      // 没发出去就放回输入框；这期间又打了字的话，不能盖掉
      if (!sent && !draft.disposed && draft.text.text.isEmpty) {
        draft.text.text = body;
        draft.quote ??= quote;
        _refresh();
      }
      return;
    }
    if (!draft.pictures.ready) {
      social.onSnack?.call(draft.pictures.failed ? tr('有图片没传成，重试或者去掉它才能发送。') : tr('图片还没传完，稍等一下。'));
      return;
    }
    setState(() => _sending = true);
    final sent = await social.sendImages(draft.pictures.keys, text: body, replyTo: quote?.id ?? '');
    _sending = false;
    if (sent && !draft.disposed) {
      draft.pictures.clear();
      draft.text.clear();
      draft.quote = null;
    }
    _refresh();
  }

  Future<void> _pickPictures() async {
    await pickInto(draft.pictures, social.onSnack);
    // 选完直接按回车就能发
    if (mounted) focus.requestFocus();
  }

  Future<void> _sendPlaylist() async {
    final quote = draft.quote;
    final picked = await showDialog<LocalPlaylist>(
      context: context,
      builder: (_) => _PlaylistChoice(social: social, player: widget.player),
    );
    if (picked == null) return;
    final sent = await social.sendPlaylist(picked, replyTo: quote?.id ?? '');
    if (sent && identical(draft.quote, quote)) draft.quote = null;
    _refresh();
  }

  void _quote(SocialMessage message) {
    setState(() => draft.quote = message);
    focus.requestFocus();
  }

  /// 滚到 [id] 那条。列表只搭出看得见的部分，没搭出来的就一屏一屏往上找。
  Future<void> _showMessage(String id) async {
    for (var tries = 0; tries < 200; tries++) {
      final row = _rows[id]?.currentContext;
      if (row != null && row.mounted) {
        await Scrollable.ensureVisible(row, alignment: .5, duration: const Duration(milliseconds: 200));
        break;
      }
      final position = scroll.position;
      if (position.pixels >= position.maxScrollExtent) return;
      scroll.jumpTo((position.pixels + position.viewportDimension * .8).clamp(0, position.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() => _marked = id);
    _markTimer?.cancel();
    _markTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _marked = null);
    });
  }

  List<SocialAction> _actions(SocialMessage message) => [
    (icon: Icons.format_quote_rounded, label: tr('引用'), run: () => _quote(message)),
    if (message.body.isNotEmpty) copyAction(message.body, social.onSnack),
    if (message.owned)
      (icon: Icons.undo_rounded, label: tr('撤回'), run: () => unawaited(social.deleteMessage(message)))
    else
      (
        icon: Icons.flag_outlined,
        label: tr('举报'),
        run: () => unawaited(showReportDialog(context, social, 'm${message.id}')),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final peer = conversation.peer;
    final messages = social.messages;
    final loaded = {for (final message in messages) message.id};
    _rows.removeWhere((id, _) => !loaded.contains(id));
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: tr('返回会话列表'),
              onPressed: social.closeChat,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: InkWell(
                  onTap: peer == null ? null : () => unawaited(showSocialProfile(context, social, peer.id)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SocialAvatar(profile: peer, size: 34),
                      const SizedBox(width: NekoSpace.sm),
                      Flexible(
                        child: Text(
                          peer?.displayName ?? tr('用户'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (social.live)
              Padding(
                padding: const EdgeInsets.only(right: NekoSpace.lg),
                child: Text(tr('实时'), style: Theme.of(context).textTheme.labelSmall),
              ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: messages.isEmpty && social.chatError != null
              ? SocialNotice.failed(
                  social.chatError!,
                  onRetry: () => unawaited(social.openChat(conversation.peerId, conversation: conversation)),
                )
              : messages.isEmpty && social.loadingMessages
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  controller: scroll,
                  reverse: true,
                  padding: const EdgeInsets.all(NekoSpace.md),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[messages.length - 1 - index];
                    final quoted = message.quote?.id;
                    return MessageBubble(
                      key: _rows.putIfAbsent(message.id, GlobalKey.new),
                      message: message,
                      social: social,
                      player: widget.player,
                      marked: _marked == message.id,
                      actions: message.deleted ? const [] : _actions(message),
                      onQuote: quoted != null && loaded.contains(quoted)
                          ? () => unawaited(_showMessage(quoted))
                          : null,
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        _input(context),
      ],
    );
  }

  Widget _input(BuildContext context) => Padding(
    padding: const EdgeInsets.all(NekoSpace.sm),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (draft.quote case final quote?)
          SocialQuoteBar(
            title: tr('引用 {name}', {'name': quote.sender?.displayName ?? tr('用户')}),
            text: quote.preview,
            tooltip: tr('不引用了'),
            onCancel: () => setState(() => draft.quote = null),
          ),
        ListenableBuilder(
          listenable: draft.pictures,
          builder: (context, _) => draft.pictures.isEmpty
              ? const SizedBox()
              : Padding(
                  padding: const EdgeInsets.only(bottom: NekoSpace.sm),
                  child: PictureStrip(
                    pictures: draft.pictures,
                    locked: _sending,
                    onAdd: () => unawaited(_pickPictures()),
                  ),
                ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            PopupMenuButton<VoidCallback>(
              tooltip: tr('发图片、歌单或歌曲'),
              icon: const Icon(Icons.add_circle_outline_rounded),
              onSelected: (run) => run(),
              itemBuilder: (context) => [
                _choice(Icons.image_outlined, tr('发图片'), () => unawaited(_pickPictures())),
                _choice(Icons.queue_music_rounded, tr('发歌单'), () => unawaited(_sendPlaylist())),
                _choice(Icons.music_note_rounded, tr('分享当前歌曲'), () {
                  final track = widget.player.current;
                  if (track == null) {
                    social.onSnack?.call(tr('现在没有在放歌。'));
                  } else {
                    widget.onOpenShare?.call(track);
                  }
                }),
              ],
            ),
            Expanded(
              child: SendOnEnter(
                controller: draft.text,
                onSend: () => unawaited(_send()),
                child: TextField(
                  controller: draft.text,
                  focusNode: focus,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 2000,
                  buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                  decoration: InputDecoration(hintText: tr('输入消息…'), border: const OutlineInputBorder()),
                ),
              ),
            ),
            const SizedBox(width: NekoSpace.sm),
            IconButton.filled(
              tooltip: tr('发送'),
              onPressed: _sending ? null : () => unawaited(_send()),
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ],
    ),
  );

  PopupMenuEntry<VoidCallback> _choice(IconData icon, String label, VoidCallback run) => PopupMenuItem(
    value: run,
    height: 42,
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: NekoSpace.md),
        Flexible(child: Text(label)),
      ],
    ),
  );
}

/// 聊天里的一条消息。右键，或者鼠标移上来点旁边的按钮，打开它的菜单。
class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.social,
    required this.player,
    this.actions = const [],
    this.onQuote,
    this.marked = false,
  });

  final SocialMessage message;
  final SocialController social;
  final PlayerController player;
  final List<SocialAction> actions;

  /// 点了引用的那段；那条没读进来时是 null。
  final VoidCallback? onQuote;
  final bool marked;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  bool active = false;

  SocialMessage get message => widget.message;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (message.deleted) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: NekoSpace.xs),
        child: Center(
          child: Text(message.owned ? tr('你撤回了一条消息') : tr('对方撤回了一条消息'), style: text.labelSmall),
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final own = message.owned;
    final bubble = Flexible(
      child: SocialMenuRegion(
        actions: widget.actions,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: own ? colors.primaryContainer : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: widget.marked ? colors.primary : Colors.transparent, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _content(context),
          ),
        ),
      ),
    );
    // 看不见时也占着地方，不然鼠标移上来气泡会动
    final more = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => setState(() => active = focused),
      child: Opacity(
        opacity: active ? 1 : 0,
        alwaysIncludeSemantics: true,
        child: SocialMoreButton(actions: widget.actions),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.sm),
      child: MouseRegion(
        onEnter: (_) => setState(() => active = true),
        onExit: (_) => setState(() => active = false),
        child: Column(
          crossAxisAlignment: own ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: own ? MainAxisAlignment.end : MainAxisAlignment.start,
              children: own ? [more, bubble] : [bubble, more],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(shortTime(message.createdAt), style: text.labelSmall),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final attachment = message.attachment;
    final playlist = attachment?.playlist;
    const gap = SizedBox(height: NekoSpace.xs);
    return [
      if (message.quote case final quote?) ...[_quoted(context, quote), const SizedBox(height: NekoSpace.sm)],
      if (message.kind == 'song') _song(context),
      if (attachment != null && attachment.images.isNotEmpty) SocialImages(images: attachment.images),
      if (playlist != null)
        PlaylistLine(
          playlist: playlist,
          onOpen: () => unawaited(showMessagePlaylist(context, widget.social, message.id)),
        ),
      if (message.body.isNotEmpty) ...[
        if (message.kind == 'song' || attachment != null) gap,
        SelectableText(message.body, contextMenuBuilder: _textMenu),
      ],
    ];
  }

  /// 字上的右键菜单：选中了几个字时先给「复制」选中的，后面是这条消息自己的菜单。
  Widget _textMenu(BuildContext context, EditableTextState editable) {
    final selected = !editable.textEditingValue.selection.isCollapsed;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editable.contextMenuAnchors,
      buttonItems: [
        if (selected) ...editable.contextMenuButtonItems.where((item) => item.type == ContextMenuButtonType.copy),
        for (final action in widget.actions)
          ContextMenuButtonItem(
            label: action.label,
            onPressed: () {
              editable.hideToolbar();
              action.run();
            },
          ),
      ],
    );
  }

  Widget _quoted(BuildContext context, MessageQuote quote) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface.withValues(alpha: .5),
      borderRadius: BorderRadius.circular(NekoRadius.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onQuote,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                quote.name.isEmpty ? tr('用户') : quote.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelMedium?.copyWith(color: colors.primary),
              ),
              Text(quote.preview, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _song(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final track = message.track;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Artwork(track: track, size: 52),
        const SizedBox(width: NekoSpace.sm),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message.song['nm']?.toString() ?? tr('未知歌曲'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                message.song['ar']?.toString() ?? tr('未知歌手'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: track == null ? null : () => unawaited(widget.player.play([track], 0)),
                    child: Text(tr('播放')),
                  ),
                  if ((message.shareToken ?? '').isNotEmpty)
                    TextButton(
                      onPressed: () => openSharePage(message.shareToken!),
                      child: Text(tr('查看')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 从自己的歌单里选一个发出去。
class _PlaylistChoice extends StatelessWidget {
  const _PlaylistChoice({required this.social, required this.player});
  final SocialController social;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final playlists = player.playlists;
    return AlertDialog(
      title: Text(tr('发哪个歌单？')),
      content: SizedBox(
        width: 420,
        height: playlists.isEmpty ? null : 360,
        child: playlists.isEmpty
            ? Text(tr('你还没有歌单。'))
            : ListView.builder(
                itemCount: playlists.length,
                itemBuilder: (context, index) {
                  final playlist = playlists[index];
                  final songs = social.playlists.songsOf(playlist).length;
                  return ListTile(
                    enabled: songs > 0,
                    leading: Artwork(size: 40, label: playlist.name, icon: Icons.queue_music_rounded),
                    title: Text(playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      songs == 0
                          ? tr('没有别人能放的歌')
                          : songs < playlist.paths.length
                          ? tr('{count} 首在线歌曲，本机的歌不会发出去', {'count': songs})
                          : tr('{count} 首歌曲', {'count': songs}),
                    ),
                    onTap: () => Navigator.of(context).pop(playlist),
                  );
                },
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('取消')))],
    );
  }
}
