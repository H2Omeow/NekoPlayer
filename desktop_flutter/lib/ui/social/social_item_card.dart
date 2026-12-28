import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_controls.dart';
import 'social_images.dart';
import 'social_item_page.dart';
import 'social_profile.dart';
import 'social_report.dart';
import 'social_widgets.dart';
import 'social_window.dart';

/// 动态里的一条：写的动态、分享、收藏、评论或公开的歌单，下面是点赞和回复。
class SocialItemCard extends StatelessWidget {
  const SocialItemCard({super.key, required this.social, required this.item, this.detail = false, this.onReply});
  final SocialController social;
  final SocialFeedItem item;

  /// 是详情里的那条：文字全部显示，点了不再打开详情。
  final bool detail;

  /// 详情里点「回复」时做什么。
  final VoidCallback? onReply;

  String get _text => item.share?.message ?? item.text;

  void _open(BuildContext context, {bool reply = false}) =>
      unawaited(showSocialItem(context, social, item.id, item: item, reply: reply));

  List<SocialAction> _actions(BuildContext context) => [
    if (_text.isNotEmpty) copyAction(_text, social.onSnack),
    if (item.reactable && item.owned && item.type == 'post')
      (icon: Icons.delete_outline_rounded, label: tr('删除'), run: () => unawaited(_delete(context))),
    if (item.reactable && !item.owned)
      (
        icon: Icons.flag_outlined,
        label: tr('举报'),
        run: () => unawaited(showReportDialog(context, social, item.id)),
      ),
  ];

  Future<void> _delete(BuildContext context) async {
    if (!await confirmDelete(context, tr('删除这条动态？'))) return;
    if (await social.community.deletePost(item) && detail && context.mounted) SocialWindow.back(context);
  }

  @override
  Widget build(BuildContext context) {
    final actions = _actions(context);
    return Card(
      margin: const EdgeInsets.only(bottom: NekoSpace.md),
      clipBehavior: Clip.antiAlias,
      child: SocialMenuRegion(
        actions: actions,
        child: InkWell(
          onTap: detail || !item.reactable ? null : () => _open(context),
          child: Padding(
            padding: const EdgeInsets.all(NekoSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _author(context)),
                    if (actions.isNotEmpty) SocialMoreButton(actions: actions),
                  ],
                ),
                ..._content(context),
                if (item.reactable) ...[const SizedBox(height: NekoSpace.xs), _reactions(context)],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _author(BuildContext context) {
    final user = item.user;
    final name = user?.displayName ?? tr('用户');
    final platform = item.share?.platform ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(NekoRadius.control),
      onTap: user == null ? null : () => unawaited(showSocialProfile(context, social, user.id)),
      child: Row(
        children: [
          SocialAvatar(profile: user, size: 32),
          const SizedBox(width: NekoSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.type == 'share' || item.type == 'post' ? name : '$name ${activityVerb(item.type)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  [
                    shortTime(item.createdAt),
                    if (platform.isNotEmpty) tr(platform),
                    if (item.type == 'post' && item.audience != 'everyone') audienceLabel(item.audience),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final share = item.share;
    final playlist = item.playlist;
    final track = item.track;
    const gap = SizedBox(height: NekoSpace.sm);
    return [
      if (_text.isNotEmpty) ...[
        gap,
        if (detail) SelectableText(_text) else Text(_text, maxLines: 8, overflow: TextOverflow.ellipsis),
      ],
      if (item.images.isNotEmpty) ...[gap, SocialImages(images: item.images, size: detail ? 132 : 120)],
      if (playlist != null) ...[
        gap,
        PlaylistLine(
          playlist: playlist,
          onOpen: () => unawaited(showSocialPlaylist(context, social, playlist.id)),
        ),
      ] else if (item.anySong.isNotEmpty) ...[
        gap,
        SongLine(
          song: item.anySong,
          track: track,
          size: share == null ? 44 : 56,
          trailing: TextButton(
            onPressed: track == null ? null : () => unawaited(social.playTrack(track, progress: share?.progress)),
            child: Text(tr('播放')),
          ),
        ),
      ],
      if (share != null) ...[
        if (share.lyricSnippet.isNotEmpty) ...[gap, Text(share.lyricSnippet, style: text.bodySmall)],
        TextButton(onPressed: () => openSharePage(share.token), child: Text(tr('查看分享'))),
      ],
      if (item.hidden) ...[
        gap,
        Text(tr('这条动态被人举报了，管理员看过之前只有你自己看得到。'), style: text.bodySmall),
      ],
    ];
  }

  Widget _reactions(BuildContext context) {
    final marks = social.community.marksOf(item);
    return Row(
      children: [
        _Reaction(
          icon: marks.liked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
          label: marks.liked ? tr('取消点赞') : tr('点赞'),
          count: marks.likes,
          selected: marks.liked,
          onPressed: () => unawaited(social.community.toggleLike(item)),
        ),
        const SizedBox(width: NekoSpace.sm),
        _Reaction(
          icon: Icons.chat_bubble_outline_rounded,
          label: tr('回复'),
          count: marks.replies,
          onPressed: onReply ?? () => _open(context, reply: true),
        ),
      ],
    );
  }
}

/// 点赞、回复按钮，后面是数目，0 不显示。
class _Reaction extends StatelessWidget {
  const _Reaction({
    required this.icon,
    required this.label,
    required this.count,
    required this.onPressed,
    this.selected = false,
  });
  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: TextButton(
      style: TextButton.styleFrom(
        foregroundColor: selected
            ? NekoPalette.of(context).accent
            : Theme.of(context).colorScheme.onSurfaceVariant,
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(44, 36),
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          if (count > 0) ...[const SizedBox(width: 6), Text('$count')],
        ],
      ),
    ),
  );
}
