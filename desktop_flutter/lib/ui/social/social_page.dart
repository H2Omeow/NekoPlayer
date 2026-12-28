import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/library.dart';
import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../site_controller.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_chat.dart';
import 'social_discover.dart';
import 'social_item_card.dart';
import 'social_notices.dart';
import 'social_post_dialog.dart';
import 'social_profile.dart';
import 'social_widgets.dart';
import 'social_window.dart';

class SocialPage extends StatefulWidget {
  const SocialPage({
    super.key,
    required this.site,
    required this.social,
    required this.player,
    required this.onLogin,
    this.onOpenShare,
  });

  final SiteController site;
  final SocialController social;
  final PlayerController player;
  final VoidCallback onLogin;
  final void Function(Track track)? onOpenShare;

  @override
  State<SocialPage> createState() => _SocialPageState();
}

class _SocialPageState extends State<SocialPage> {
  int tab = 0;
  final _drafts = <String, ChatDraft>{};
  late final AppLifecycleListener window;
  bool uncovered = true;
  bool windowShown = true;

  SocialController get social => widget.social;

  @override
  void initState() {
    super.initState();
    window = AppLifecycleListener(
      onShow: () => reportVisible(window: true),
      onHide: () => reportVisible(window: false),
    );
    // loadFeed 会立刻通知「开始加载」，外壳也在监听 social；
    // 放在首帧之后，避免外壳在构建过程中 setState。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.site.user != null && social.feed.isEmpty) unawaited(social.loadFeed());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 被整页的界面（比如播放器）盖住时，下面的页面会停掉动画
    reportVisible(page: TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    window.dispose();
    social.pageVisible = false;
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    super.dispose();
  }

  void reportVisible({bool? page, bool? window}) {
    uncovered = page ?? uncovered;
    windowShown = window ?? windowShown;
    social.pageVisible = uncovered && windowShown;
  }

  void openProfile(String id) => unawaited(showSocialProfile(context, social, id));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([social, widget.site]),
    builder: (context, _) {
      if (widget.site.user == null) return _login(context);
      final active = social.active;
      if (active != null) {
        return SocialChatView(
          key: ValueKey(active.id),
          social: social,
          player: widget.player,
          conversation: active,
          draft: _drafts.putIfAbsent(active.id, () => ChatDraft(social)),
          onOpenShare: widget.onOpenShare,
        );
      }
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.md, NekoSpace.lg, 0),
            child: Row(
              children: [
                // 窗口很窄、字又长的时候，标签可以横着拖
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: NekoSpace.sm,
                      children: [
                        _TabChip(
                          label: social.unread > 0
                              ? tr('消息 {count}', {'count': '${social.unread}'})
                              : tr('消息'),
                          selected: tab == 0,
                          onTap: () => setState(() => tab = 0),
                        ),
                        _TabChip(
                          label: tr('动态'),
                          selected: tab == 1,
                          onTap: () {
                            setState(() => tab = 1);
                            unawaited(social.loadFeed());
                          },
                        ),
                        _TabChip(
                          label: tr('发现'),
                          selected: tab == 2,
                          onTap: () => setState(() => tab = 2),
                        ),
                      ],
                    ),
                  ),
                ),
                NoticesButton(social: social),
                TextButton.icon(
                  onPressed: () => openProfile('${widget.site.user!['id']}'),
                  icon: const Icon(Icons.person_outline_rounded, size: 18),
                  label: Text(tr('我的主页')),
                ),
              ],
            ),
          ),
          // 正在新建会话，建好了就进去
          if (social.loadingMessages) const LinearProgressIndicator(),
          Expanded(
            child: switch (tab) {
              0 => _messages(context),
              1 => _feed(context),
              _ => SocialDiscoverView(social: social),
            },
          ),
        ],
      );
    },
  );

  Widget _login(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.forum_outlined, size: 54, color: NekoPalette.of(context).accent),
          const SizedBox(height: NekoSpace.lg),
          Text(tr('登录后使用社区'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: NekoSpace.sm),
          Text(
            tr('关注喜欢的人、发送私信，把正在听的歌分享给朋友。'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: NekoSpace.xl),
          FilledButton(onPressed: widget.onLogin, child: Text(tr('登录 NekoPlayer 账号'))),
        ],
      ),
    ),
  );

  String preview(SocialMessage? message) {
    if (message == null) return tr('开始聊天');
    final text = message.preview;
    return text.isEmpty ? tr('[消息]') : text;
  }

  Widget _messages(BuildContext context) {
    final conversations = social.conversations;
    if (conversations.isEmpty) {
      if (social.conversationsError != null) {
        return SocialNotice.failed(
          social.conversationsError!,
          onRetry: () => unawaited(social.refreshConversations()),
        );
      }
      if (!social.conversationsLoaded) return const Center(child: CircularProgressIndicator());
      return SocialNotice(
        icon: Icons.forum_outlined,
        title: tr('还没有私信'),
        description: tr('在「发现」里找到朋友，开始聊天吧。'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(NekoSpace.lg),
      itemCount: conversations.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final conversation = conversations[index];
        return ListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NekoRadius.control)),
          leading: SocialAvatar(
            profile: conversation.peer,
            size: 44,
            online: social.online.contains(conversation.peerId),
          ),
          title: Text(conversation.peer?.displayName ?? tr('用户')),
          subtitle: Text(preview(conversation.lastMessage), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(shortTime(conversation.updatedAt), style: Theme.of(context).textTheme.labelSmall),
              if (conversation.unread > 0) ...[
                const SizedBox(height: 4),
                Badge(label: Text(conversation.unread > 99 ? '99+' : '${conversation.unread}')),
              ],
            ],
          ),
          onTap: () => unawaited(social.openChat(conversation.peerId, conversation: conversation)),
        );
      },
    );
  }

  Widget _feed(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.md, NekoSpace.lg, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: FilledButton.icon(
                onPressed: () =>
                    unawaited(showPostDialog(context, social: social, player: widget.player)),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: Text(tr('发动态')),
              ),
            ),
            IconButton(
              tooltip: tr('刷新'),
              onPressed: social.loadingFeed ? null : () => unawaited(social.loadFeed()),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      ),
      Expanded(child: _timeline(context)),
    ],
  );

  Widget _timeline(BuildContext context) {
    final feed = [
      for (final item in social.feed)
        if (!social.community.isRemoved(item.id)) item,
    ];
    final listening = social.listening;
    if (feed.isEmpty && listening.isEmpty) {
      if (social.loadingFeed) return const Center(child: CircularProgressIndicator());
      if (social.feedError != null) {
        return SocialNotice.failed(social.feedError!, onRetry: () => unawaited(social.loadFeed()));
      }
      return SocialNotice(
        icon: Icons.people_outline_rounded,
        title: tr('还没有动态'),
        description: tr('去「发现」关注喜欢的人。他们发的动态、正在听的歌、分享、收藏和评论都会出现在这里。'),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(NekoSpace.lg),
      itemCount: feed.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return _listening(context, listening);
        if (index <= feed.length) return SocialItemCard(social: social, item: feed[index - 1]);
        return social.feedMore
            ? SocialTail(
                failed: social.feedMoreError != null,
                onLoad: () => unawaited(social.loadMoreFeed()),
              )
            : const SizedBox();
      },
    );
  }

  Widget _listening(BuildContext context, List<SocialListening> listening) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // 重新读没读出来，下面还是旧的
      if (social.feedError case final error?)
        Padding(
          padding: const EdgeInsets.only(bottom: NekoSpace.md),
          child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      if (listening.isNotEmpty) ...[
        Text(tr('正在听'), style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: NekoSpace.sm),
        Wrap(
          spacing: NekoSpace.md,
          runSpacing: NekoSpace.md,
          children: [
            for (final entry in listening)
              SizedBox(
                width: 260,
                child: ListeningCard(social: social, entry: entry, onOpenProfile: openProfile),
              ),
          ],
        ),
        const SizedBox(height: NekoSpace.lg),
      ],
    ],
  );
}

class _TabChip extends StatelessWidget {
  const _TabChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onTap(),
  );
}
