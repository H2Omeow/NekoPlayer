import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/social_community_repository.dart';
import '../../domain/social.dart';
import '../../domain/social_community.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_controls.dart';
import 'social_item_card.dart';
import 'social_profile.dart';
import 'social_report.dart';
import 'social_widgets.dart';
import 'social_window.dart';

/// 打开一条动态和它的回复。已经有内容的先给 [item]，读新的时候不用等；[reply] 为真时直接开始写回复。
Future<void> showSocialItem(
  BuildContext context,
  SocialController social,
  String id, {
  SocialFeedItem? item,
  bool reply = false,
}) => SocialWindow.open(context, _ItemPage(social: social, id: id, item: item, reply: reply));

class _ItemPage extends StatefulWidget {
  const _ItemPage({required this.social, required this.id, this.item, this.reply = false});
  final SocialController social;
  final String id;
  final SocialFeedItem? item;
  final bool reply;

  @override
  State<_ItemPage> createState() => _ItemPageState();
}

class _ItemPageState extends State<_ItemPage> {
  final input = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();
  late SocialFeedItem? item = widget.item;
  String? error;

  List<SocialReply> replies = const [];
  int cursor = 0;
  bool more = true;
  bool loading = false;
  bool failed = false;

  /// 正在回复哪一条；没有就是回复动态本身。
  SocialReply? replyingTo;
  bool sending = false;

  SocialController get social => widget.social;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final result = await social.community.loadItem(widget.id);
      if (!mounted) return;
      setState(() {
        item = result;
        error = null;
      });
    } catch (failure) {
      if (mounted) setState(() => error = socialFailure(failure));
    }
  }

  Future<void> loadReplies() async {
    if (loading || !more) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final page = await social.repository.replies(widget.id, after: cursor);
      if (!mounted) return;
      final known = {for (final reply in replies) reply.id};
      // 自己刚发的可能已经排在后面了，按时间放好
      replies = [...replies, ...page.replies.where((reply) => known.add(reply.id))]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      cursor = page.cursor;
      more = page.more;
    } catch (_) {
      if (!mounted) return;
      failed = true;
    }
    setState(() => loading = false);
  }

  void answer(SocialReply? reply) {
    setState(() => replyingTo = reply);
    focus.requestFocus();
  }

  Future<void> send() async {
    final text = input.text.trim();
    if (text.isEmpty || sending) return;
    setState(() => sending = true);
    final sent = await social.community.reply(widget.id, text, to: replyingTo);
    if (!mounted) return;
    setState(() {
      sending = false;
      if (sent == null) return;
      replies = [...replies, sent];
      replyingTo = null;
      input.clear();
    });
    if (sent == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  Future<void> remove(SocialReply reply) async {
    if (!await confirmDelete(context, tr('删除这条回复？'))) return;
    if (!await social.community.deleteReply(widget.id, reply) || !mounted) return;
    setState(() {
      replies = replies.where((other) => other.id != reply.id).toList();
      if (replyingTo?.id == reply.id) replyingTo = null;
    });
  }

  @override
  Widget build(BuildContext context) => SocialWindowPage(
    title: tr('动态详情'),
    child: ListenableBuilder(
      listenable: social,
      builder: (context, _) {
        final item = this.item;
        if (error != null) {
          return SocialNotice.failed(
            error!,
            onRetry: () {
              setState(() => error = null);
              unawaited(load());
            },
          );
        }
        if (item == null) return const Center(child: CircularProgressIndicator());
        return Column(
          children: [
            Expanded(
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md),
                    sliver: SliverToBoxAdapter(child: _head(context, item)),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(NekoSpace.md, 0, NekoSpace.md, NekoSpace.md),
                    sliver: SliverList.builder(
                      itemCount: replies.length + (more ? 1 : 0),
                      itemBuilder: (context, index) => index < replies.length
                          ? _reply(context, item, replies[index])
                          : SocialTail(failed: failed, onLoad: () => unawaited(loadReplies())),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            _input(context),
          ],
        );
      },
    ),
  );

  Widget _head(BuildContext context, SocialFeedItem item) {
    final text = Theme.of(context).textTheme;
    final marks = social.community.marksOf(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SocialItemCard(social: social, item: item, detail: true, onReply: () => answer(null)),
        if (marks.likes > 0)
          TextButton(
            onPressed: () => unawaited(SocialWindow.open(context, _LikersPage(social: social, id: item.id))),
            child: Text(tr('{count} 人赞过', {'count': marks.likes})),
          ),
        Padding(
          padding: const EdgeInsets.all(NekoSpace.sm),
          child: replies.isEmpty && !more
              ? Text(tr('还没有回复'), style: text.bodySmall)
              : Text(tr('回复'), style: text.titleSmall),
        ),
      ],
    );
  }

  Widget _reply(BuildContext context, SocialFeedItem item, SocialReply reply) {
    final text = Theme.of(context).textTheme;
    final user = reply.user;
    final name = user?.displayName ?? tr('用户');
    final quoted = reply.replyTo;
    final actions = <SocialAction>[
      copyAction(reply.text, social.onSnack),
      if (reply.owned || item.owned)
        (icon: Icons.delete_outline_rounded, label: tr('删除'), run: () => unawaited(remove(reply))),
      if (!reply.owned)
        (
          icon: Icons.flag_outlined,
          label: tr('举报'),
          run: () => unawaited(showReportDialog(context, social, 'r${reply.id}')),
        ),
    ];
    return SocialMenuRegion(
      actions: actions,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(NekoRadius.control),
          onTap: () => answer(reply),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.sm, NekoSpace.sm, 0, NekoSpace.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: user == null ? null : () => unawaited(showSocialProfile(context, social, user.id)),
                  child: Semantics(label: name, child: SocialAvatar(profile: user, size: 32)),
                ),
                const SizedBox(width: NekoSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$name · ${shortTime(reply.createdAt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(reply.text),
                      if (quoted != null) ...[
                        const SizedBox(height: NekoSpace.xs),
                        Text(
                          '${quoted.user?.displayName ?? tr('用户')}：'
                          '${quoted.text.isEmpty ? tr('回复已删除') : quoted.text}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall,
                        ),
                      ],
                      if (reply.hidden)
                        Text(tr('这条回复被人举报了，管理员看过之前只有你自己看得到。'), style: text.bodySmall),
                    ],
                  ),
                ),
                SocialMoreButton(actions: actions),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _input(BuildContext context) => Padding(
    padding: const EdgeInsets.all(NekoSpace.sm),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (replyingTo case final reply?)
          SocialQuoteBar(
            title: tr('回复 {name}', {'name': reply.user?.displayName ?? tr('用户')}),
            text: reply.text,
            tooltip: tr('不回复这一条了'),
            onCancel: () => setState(() => replyingTo = null),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: SendOnEnter(
                controller: input,
                onSend: () => unawaited(send()),
                child: TextField(
                  controller: input,
                  focusNode: focus,
                  autofocus: widget.reply,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 500,
                  buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                  decoration: InputDecoration(hintText: tr('写回复…'), border: const OutlineInputBorder()),
                ),
              ),
            ),
            const SizedBox(width: NekoSpace.sm),
            IconButton.filled(
              tooltip: tr('发送'),
              onPressed: sending ? null : () => unawaited(send()),
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ],
    ),
  );
}

/// 谁点了赞。
class _LikersPage extends StatelessWidget {
  const _LikersPage({required this.social, required this.id});
  final SocialController social;
  final String id;

  @override
  Widget build(BuildContext context) => SocialWindowPage(
    title: tr('点赞的人'),
    child: SocialLoaded(
      load: () => social.repository.likers(id),
      builder: (context, people, _) => ListView.builder(
        padding: const EdgeInsets.fromLTRB(NekoSpace.sm, 0, NekoSpace.sm, NekoSpace.lg),
        itemCount: people.length,
        itemBuilder: (context, index) {
          final person = people[index];
          return ListTile(
            leading: SocialAvatar(profile: person, size: 40),
            title: Text(person.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              person.bio.isNotEmpty ? person.bio : '@${person.username}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => unawaited(showSocialProfile(context, social, person.id)),
          );
        },
      ),
    ),
  );
}
