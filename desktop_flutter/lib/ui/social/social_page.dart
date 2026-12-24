import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/library.dart';
import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../site_controller.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import 'social_profile.dart';
import 'social_widgets.dart';

const _shareBase = 'https://player.nekoh2o.top';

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
  final text = TextEditingController();
  final search = TextEditingController();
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
    text.dispose();
    search.dispose();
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
      if (active != null) return _chat(context, active);
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.md, NekoSpace.lg, 0),
            child: Row(
              children: [
                _TabChip(
                  label: social.unread > 0 ? tr('消息 {count}', {'count': '${social.unread}'}) : tr('消息'),
                  selected: tab == 0,
                  onTap: () => setState(() => tab = 0),
                ),
                const SizedBox(width: NekoSpace.sm),
                _TabChip(
                  label: tr('关注动态'),
                  selected: tab == 1,
                  onTap: () {
                    setState(() => tab = 1);
                    unawaited(social.loadFeed());
                  },
                ),
                const SizedBox(width: NekoSpace.sm),
                _TabChip(
                  label: tr('发现'),
                  selected: tab == 2,
                  onTap: () => setState(() => tab = 2),
                ),
                const Spacer(),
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
              _ => _discover(context),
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
          subtitle: Text(_preview(conversation.lastMessage), maxLines: 1, overflow: TextOverflow.ellipsis),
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

  Widget _chat(BuildContext context, SocialConversation conversation) => Column(
    children: [
      Row(
        children: [
          IconButton(
            tooltip: tr('返回会话列表'),
            onPressed: social.closeChat,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          InkWell(
            onTap: conversation.peer == null ? null : () => openProfile(conversation.peer!.id),
            child: Row(
              children: [
                SocialAvatar(profile: conversation.peer, size: 34),
                const SizedBox(width: NekoSpace.sm),
                Text(
                  conversation.peer?.displayName ?? tr('用户'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
          const Spacer(),
          if (social.live)
            Padding(
              padding: const EdgeInsets.only(right: NekoSpace.lg),
              child: Text(tr('实时'), style: Theme.of(context).textTheme.labelSmall),
            ),
        ],
      ),
      const Divider(height: 1),
      Expanded(
        child: social.messages.isEmpty && social.chatError != null
            ? SocialNotice.failed(
                social.chatError!,
                onRetry: () => unawaited(social.openChat(conversation.peerId, conversation: conversation)),
              )
            : social.messages.isEmpty && social.loadingMessages
            ? const Center(child: CircularProgressIndicator())
            : ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(NekoSpace.md),
                itemCount: social.messages.length,
                itemBuilder: (context, index) {
                  final message = social.messages[social.messages.length - 1 - index];
                  return _MessageBubble(
                    message: message,
                    player: widget.player,
                    onWithdraw: () => unawaited(social.deleteMessage(message)),
                  );
                },
              ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.all(NekoSpace.sm),
        child: Row(
          children: [
            IconButton(
              tooltip: tr('分享当前歌曲'),
              onPressed: () {
                final track = widget.player.current;
                if (track != null) widget.onOpenShare?.call(track);
              },
              icon: const Icon(Icons.music_note_rounded),
            ),
            Expanded(
              child: TextField(
                controller: text,
                minLines: 1,
                maxLines: 4,
                maxLength: 2000,
                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                decoration: InputDecoration(hintText: tr('输入消息…'), border: const OutlineInputBorder()),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: NekoSpace.sm),
            IconButton.filled(
              tooltip: tr('发送'),
              onPressed: _send,
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ),
    ],
  );

  Future<void> _send() async {
    final body = text.text.trim();
    if (body.isEmpty) return;
    text.clear();
    final sent = await social.sendText(body);
    // 没发出去就放回输入框；这期间又打了字的话，不能盖掉
    if (!sent && mounted && text.text.isEmpty) text.text = body;
  }

  Widget _feed(BuildContext context) {
    final feed = social.feed;
    final listening = social.listening;
    if (feed.isEmpty && listening.isEmpty) {
      if (social.loadingFeed) return const Center(child: CircularProgressIndicator());
      if (social.feedError != null) {
        return SocialNotice.failed(social.feedError!, onRetry: () => unawaited(social.loadFeed()));
      }
      return SocialNotice(
        icon: Icons.people_outline_rounded,
        title: tr('还没有关注动态'),
        description: tr('去「发现」关注喜欢的人。他们正在听的歌、分享、收藏和评论都会出现在这里。'),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(NekoSpace.lg),
      children: [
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
        for (final item in feed)
          item.type == 'share' && item.share != null
              ? _shareCard(context, item.share!)
              : _activityCard(context, item),
      ],
    );
  }

  Widget _activityCard(BuildContext context, SocialFeedItem item) {
    final track = item.track;
    final playlist = item.playlist;
    return Card(
      margin: const EdgeInsets.only(bottom: NekoSpace.md),
      child: Padding(
        padding: const EdgeInsets.all(NekoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _personLine(
              context,
              item.user,
              '${item.user?.displayName ?? tr('用户')} ${activityVerb(item.type)}',
              shortTime(item.createdAt),
            ),
            if (item.text.isNotEmpty) ...[
              const SizedBox(height: NekoSpace.sm),
              Text(item.text),
            ],
            const SizedBox(height: NekoSpace.sm),
            if (playlist != null)
              PlaylistLine(
                playlist: playlist,
                onOpen: () => unawaited(showSocialPlaylist(context, social, playlist.id)),
              )
            else
              SongLine(
                song: item.anySong,
                track: track,
                trailing: TextButton(
                  onPressed: track == null ? null : () => unawaited(social.playTrack(track)),
                  child: Text(tr('播放')),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _personLine(BuildContext context, SocialProfile? user, String title, String subtitle) => InkWell(
    onTap: user == null ? null : () => openProfile(user.id),
    child: Row(
      children: [
        SocialAvatar(profile: user, size: 32),
        const SizedBox(width: NekoSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(subtitle, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _shareCard(BuildContext context, SocialShare share) => Card(
    margin: const EdgeInsets.only(bottom: NekoSpace.md),
    child: Padding(
      padding: const EdgeInsets.all(NekoSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _personLine(
            context,
            share.sharer,
            share.sharer?.displayName ?? tr('用户'),
            '${shortTime(share.createdAt)} · ${tr(share.platform)}',
          ),
          const SizedBox(height: NekoSpace.sm),
          SongLine(song: share.song, track: share.track, size: 56),
          if (share.message.isNotEmpty) ...[
            const SizedBox(height: NekoSpace.sm),
            Text(share.message),
          ],
          if (share.lyricSnippet.isNotEmpty) ...[
            const SizedBox(height: NekoSpace.sm),
            Text(share.lyricSnippet, style: Theme.of(context).textTheme.bodySmall),
          ],
          Row(
            children: [
              TextButton(
                onPressed: share.track == null
                    ? null
                    : () => unawaited(social.playTrack(share.track!, progress: share.progress)),
                child: Text(tr('播放')),
              ),
              TextButton(
                onPressed: () => _openSharePage(share.token),
                child: Text(tr('查看分享')),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _discover(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(NekoSpace.md),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: search,
                decoration: InputDecoration(
                  hintText: tr('搜索用户名或昵称'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (value) => unawaited(social.search(value)),
              ),
            ),
            const SizedBox(width: NekoSpace.sm),
            FilledButton(
              onPressed: () => unawaited(social.search(search.text)),
              child: Text(tr('搜索')),
            ),
          ],
        ),
      ),
      if (social.searching) const LinearProgressIndicator(),
      Expanded(
        child: social.searchResults.isEmpty
            ? SocialNotice(
                icon: Icons.person_search_rounded,
                title: social.searchNote ?? tr('发现用户'),
                description: social.searchNote == null ? tr('输入至少 2 个字符，找到朋友后可以关注或私信。') : null,
              )
            : ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md),
                itemCount: social.searchResults.length,
                itemBuilder: (context, index) {
                  final person = social.searchResults[index];
                  return ListTile(
                    leading: SocialAvatar(profile: person, size: 44),
                    title: Text(person.displayName),
                    subtitle: Text(
                      person.bio.isNotEmpty ? person.bio : '@${person.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: FollowButton(social: social, person: person),
                    onTap: () => openProfile(person.id),
                  );
                },
              ),
      ),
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

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.player, required this.onWithdraw});

  final SocialMessage message;
  final PlayerController player;
  final VoidCallback onWithdraw;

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
    final track = message.kind == 'song' ? message.track : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.sm),
      child: Column(
        crossAxisAlignment: message.owned ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: message.owned ? colors.primaryContainer : colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: message.kind != 'song'
                ? SelectableText(message.text)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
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
                                      onPressed: track == null
                                          ? null
                                          : () => unawaited(player.play([track], 0)),
                                      child: Text(tr('播放')),
                                    ),
                                    if ((message.shareToken ?? '').isNotEmpty)
                                      TextButton(
                                        onPressed: () => _openSharePage(message.shareToken!),
                                        child: Text(tr('查看')),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (message.text.isNotEmpty) ...[
                        const SizedBox(height: NekoSpace.xs),
                        SelectableText(message.text),
                      ],
                    ],
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(shortTime(message.createdAt), style: text.labelSmall),
                if (message.owned) ...[
                  const SizedBox(width: NekoSpace.sm),
                  InkWell(
                    onTap: onWithdraw,
                    child: Text(tr('撤回'), style: text.labelSmall?.copyWith(color: colors.primary)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _preview(SocialMessage? message) {
  if (message == null) return tr('开始聊天');
  if (message.deleted) return tr('[消息已撤回]');
  if (message.kind == 'song') {
    return tr('[歌曲] {title}', {'title': message.song['nm'] ?? tr('分享')});
  }
  return message.text.isEmpty ? tr('[消息]') : message.text;
}

void _openSharePage(String token) {
  unawaited(
    launchUrl(
      Uri.parse('$_shareBase/s/${Uri.encodeComponent(token)}'),
      mode: LaunchMode.externalApplication,
    ),
  );
}
