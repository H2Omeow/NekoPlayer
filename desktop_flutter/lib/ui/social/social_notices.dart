import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/social_community.dart';
import '../../i18n/tr.dart';
import '../../social_community.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import 'social_item_page.dart';
import 'social_profile.dart';
import 'social_widgets.dart';
import 'social_window.dart';

/// 打开通知列表，打开后就都算看过了。
///
/// [onChat] 负责把聊天显示出来；已经在社区页面里时不用给。
Future<void> showSocialNotices(
  BuildContext context,
  SocialController social, {
  void Function(String userId)? onChat,
}) => SocialWindow.open(context, _NoticesPage(social: social), onChat: onChat);

/// 标题栏上的铃铛，有没看的通知时带数字。
class NoticesButton extends StatelessWidget {
  const NoticesButton({super.key, required this.social});
  final SocialController social;

  @override
  Widget build(BuildContext context) {
    final unread = social.community.unread;
    return IconButton(
      tooltip: unread > 0 ? tr('通知，{count} 条没看', {'count': unread}) : tr('通知'),
      onPressed: () => unawaited(showSocialNotices(context, social)),
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 99 ? '99+' : '$unread'),
        child: const Icon(Icons.notifications_none_rounded),
      ),
    );
  }
}

class _NoticesPage extends StatefulWidget {
  const _NoticesPage({required this.social});
  final SocialController social;

  @override
  State<_NoticesPage> createState() => _NoticesPageState();
}

class _NoticesPageState extends State<_NoticesPage> {
  late final AppLifecycleListener window;
  bool uncovered = true;
  bool windowShown = true;

  SocialController get social => widget.social;
  SocialCommunity get community => social.community;

  @override
  void initState() {
    super.initState();
    window = AppLifecycleListener(
      onShow: () => report(window: true),
      onHide: () => report(window: false),
    );
    // 会马上通知「开始读了」，外面的页面也在听，等这一帧画完再开始
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(community.loadNotices());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 往里走了一层（比如点开了一条动态），这里就不算在眼前了
    report(page: TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    window.dispose();
    community.watching = false;
    super.dispose();
  }

  void report({bool? page, bool? window}) {
    uncovered = page ?? uncovered;
    windowShown = window ?? windowShown;
    community.watching = uncovered && windowShown;
  }

  /// 点了去哪；没有地方可去是 null。
  VoidCallback? _target(CommunityNotice notice) {
    final about = notice.about;
    switch (notice.kind) {
      case 'like' || 'reply' when about != null:
        return () => unawaited(showSocialItem(context, social, notice.target));
      case 'follow' when notice.actor != null:
        return () => unawaited(showSocialProfile(context, social, notice.actor!.id));
      case 'commentLike' || 'commentReply':
        final song = about?.track?.online;
        final open = social.onOpenComments;
        if (song == null || open == null) return null;
        return () {
          SocialWindow.close(context);
          open(song);
        };
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => SocialWindowPage(
    title: tr('通知'),
    child: ListenableBuilder(
      listenable: social,
      builder: (context, _) {
        final notices = community.notices;
        if (notices.isEmpty && !community.moreNotices) {
          if (community.noticesError case final error?) {
            return SocialNotice.failed(error, onRetry: () => unawaited(community.loadNotices()));
          }
          if (!community.noticesLoaded) return const Center(child: CircularProgressIndicator());
          return SocialNotice(
            icon: Icons.notifications_none_rounded,
            title: tr('还没有通知'),
            description: tr('有人赞了你、回复你或者关注你时，会显示在这里。'),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(NekoSpace.sm, 0, NekoSpace.sm, NekoSpace.lg),
          itemCount: notices.length + (community.moreNotices ? 1 : 0),
          itemBuilder: (context, index) => index < notices.length
              ? _row(context, notices[index])
              : SocialTail(
                  failed: community.noticesError != null,
                  onLoad: () => unawaited(community.loadNotices(more: true)),
                ),
        );
      },
    ),
  );

  Widget _row(BuildContext context, CommunityNotice notice) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final about = notice.about;
    final summary = about?.summary ?? '';
    final (actor, open) = (notice.actor, _target(notice));
    final picture = (about?.image ?? '').isNotEmpty || about?.track != null;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(NekoSpace.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (actor == null)
                CircleAvatar(
                  radius: 20,
                  child: Icon(notice.kind == 'reportDone' ? Icons.flag_outlined : Icons.shield_outlined, size: 20),
                )
              else
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => unawaited(showSocialProfile(context, social, actor.id)),
                  child: Semantics(
                    label: actor.displayName,
                    child: SocialAvatar(profile: actor, size: 40),
                  ),
                ),
              const SizedBox(width: NekoSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(notice.title, style: notice.read ? null : text.titleSmall),
                    if (notice.detail.isNotEmpty)
                      Text(notice.detail, maxLines: 5, overflow: TextOverflow.ellipsis),
                    if (summary.isNotEmpty)
                      Text(
                        summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    const SizedBox(height: 2),
                    Text(shortTime(notice.createdAt), style: text.labelSmall),
                  ],
                ),
              ),
              if (picture) ...[
                const SizedBox(width: NekoSpace.md),
                Artwork(
                  size: 44,
                  url: (about?.image ?? '').isEmpty ? null : about!.image,
                  track: about?.track,
                  label: summary,
                ),
              ],
              if (!notice.read)
                Padding(
                  padding: const EdgeInsets.only(left: NekoSpace.sm, top: 6),
                  child: Semantics(
                    label: tr('没看过'),
                    child: CircleAvatar(radius: 4, backgroundColor: colors.primary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
