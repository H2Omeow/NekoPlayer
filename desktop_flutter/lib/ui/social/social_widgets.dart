import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/library.dart';
import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import '../../shared_assets.dart';

/// 有图的头像框。别的名字是以后的活动，这个版本还不认识，不画。
const _frames = {'newyear2027': '$sharedAssets/frames/newyear2027.webp'};

/// 头像框的名字；不认识的是 null。
String? avatarFrameLabel(String frame) => switch (frame) {
  'newyear2027' => tr('2027 元旦'),
  _ => null,
};

/// 给 [size] 大的圆头像 [child] 戴上 [frame]。框比头像大一圈，但不多占地方；太小的头像不画。
class AvatarFrame extends StatelessWidget {
  const AvatarFrame({super.key, required this.frame, required this.size, required this.child});
  final String frame;
  final double size;
  final Widget child;

  /// 头像占框的多大一块。
  static const _inner = .72;

  @override
  Widget build(BuildContext context) {
    final asset = _frames[frame];
    if (asset == null || size < 28) return child;
    final outer = size / _inner;
    final edge = (size - outer) / 2;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(
            left: edge,
            top: edge,
            width: outer,
            height: outer,
            child: IgnorePointer(
              child: Image.asset(
                asset,
                cacheWidth: (outer * MediaQuery.devicePixelRatioOf(context)).round(),
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 社区里的头像，没有头像或读不出来时是个小人；[online] 时右下角有个绿点。
///
/// [frame] 不给就戴这个人自己的头像框。
class SocialAvatar extends StatelessWidget {
  const SocialAvatar({
    super.key,
    required this.profile,
    required this.size,
    this.online = false,
    this.frame,
    this.blank,
  });
  final SocialProfile? profile;
  final double size;
  final bool online;
  final String? frame;

  /// 没有头像时画什么。
  final Widget? blank;

  @override
  Widget build(BuildContext context) {
    final url = profile?.avatar ?? '';
    final blank =
        this.blank ??
        CircleAvatar(
          radius: size / 2,
          child: Icon(Icons.person_outline_rounded, size: size * .55),
        );
    final picture = AvatarFrame(
      frame: frame ?? profile?.frame ?? '',
      size: size,
      child: url.isEmpty
          ? blank
          : ClipOval(
              child: Image.network(
                url,
                width: size,
                height: size,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => blank,
              ),
            ),
    );
    if (!online) return picture;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          picture,
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: size * .28,
              height: size * .28,
              decoration: BoxDecoration(
                color: const Color(0xFF4ADE80),
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一首歌：封面、歌名、歌手和可选的说明。
class SongLine extends StatelessWidget {
  const SongLine({super.key, required this.song, this.track, this.detail, this.trailing, this.size = 44});
  final Map<String, dynamic> song;
  final Track? track;
  final String? detail;
  final Widget? trailing;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (track != null) Artwork(track: track, size: size) else SizedBox.square(dimension: size),
      const SizedBox(width: NekoSpace.md),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              song['nm']?.toString() ?? tr('未知歌曲'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              [song['ar']?.toString() ?? tr('未知歌手'), ?detail].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      ?trailing,
    ],
  );
}

/// 一个公开的歌单，点一下打开。
class PlaylistLine extends StatelessWidget {
  const PlaylistLine({super.key, required this.playlist, required this.onOpen});
  final SocialPlaylist playlist;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(NekoRadius.control),
    onTap: onOpen,
    child: Row(
      children: [
        Artwork(url: playlist.cover, size: 56, label: playlist.name, icon: Icons.queue_music_rounded),
        const SizedBox(width: NekoSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                playlist.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                [
                  tr('{count} 首歌曲', {'count': playlist.count}),
                  if (playlist.description.isNotEmpty) playlist.description,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const Icon(Icons.chevron_right_rounded),
      ],
    ),
  );
}

/// 关注的人正在听的歌，点一下一起听。
class ListeningCard extends StatelessWidget {
  const ListeningCard({super.key, required this.social, required this.entry, this.onOpenProfile});
  final SocialController social;
  final SocialListening entry;
  final void Function(String userId)? onOpenProfile;

  @override
  Widget build(BuildContext context) {
    final user = entry.user;
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(NekoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (onOpenProfile != null) ...[
              InkWell(
                onTap: user == null ? null : () => onOpenProfile!(user.id),
                child: Row(
                  children: [
                    SocialAvatar(profile: user, size: 24),
                    const SizedBox(width: NekoSpace.sm),
                    Flexible(
                      child: Text(
                        user?.displayName ?? tr('用户'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: NekoSpace.sm),
            ],
            SongLine(song: entry.song, track: entry.track),
            const SizedBox(height: NekoSpace.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: entry.track == null ? null : () => unawaited(social.listenTogether(entry)),
                icon: const Icon(Icons.headphones_rounded, size: 18),
                label: Text(tr('一起听')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 关注按钮；是自己时写「这是你」。
class FollowButton extends StatelessWidget {
  const FollowButton({super.key, required this.social, required this.person, this.onChanged});
  final SocialController social;
  final SocialProfile person;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    if (person.isSelf) return Text(tr('这是你'));
    final following = social.isFollowing(person);
    Future<void> toggle() async {
      await social.toggleFollow(person);
      onChanged?.call();
    }

    return following
        ? OutlinedButton(onPressed: toggle, child: Text(tr('已关注')))
        : FilledButton.tonal(onPressed: toggle, child: Text(tr('关注')));
  }
}

/// 占满一块地方的说明：图标、标题、一句话，读不出来时带上重试。
class SocialNotice extends StatelessWidget {
  const SocialNotice({super.key, required this.icon, required this.title, this.description, this.onRetry});
  final IconData icon;
  final String title;
  final String? description;
  final VoidCallback? onRetry;

  /// 没读出来：说原因，可以重试。
  const SocialNotice.failed(String reason, {Key? key, required VoidCallback onRetry})
    : this(key: key, icon: Icons.cloud_off_rounded, title: reason, onRetry: onRetry);

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(height: NekoSpace.md),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          if (description != null) ...[
            const SizedBox(height: NekoSpace.xs),
            Text(description!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: NekoSpace.md),
            OutlinedButton(onPressed: onRetry, child: Text(tr('重试'))),
          ],
        ],
      ),
    ),
  );
}

/// 一组单选：标题、可选的说明和几个选项。
class SocialChoice extends StatelessWidget {
  const SocialChoice({
    super.key,
    required this.title,
    this.description,
    required this.options,
    required this.selected,
    required this.onSelect,
  });
  final String title;
  final String? description;
  final List<(String, String)> options;
  final String? selected;

  /// 为 null 时不能改（还没读到，或者正在保存）。
  final void Function(String value)? onSelect;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.bodyLarge),
        if (description != null) Text(description!, style: text.bodySmall),
        const SizedBox(height: NekoSpace.xs),
        Wrap(
          spacing: NekoSpace.sm,
          runSpacing: NekoSpace.xs,
          children: [
            for (final (value, label) in options)
              ChoiceChip(
                label: Text(label),
                selected: selected == value,
                onSelected: onSelect == null ? null : (_) => onSelect!(value),
              ),
          ],
        ),
      ],
    );
  }
}

/// 输入框上面的一条：正在回复谁、引用哪条，点叉取消。
class SocialQuoteBar extends StatelessWidget {
  const SocialQuoteBar({
    super.key,
    required this.title,
    required this.text,
    required this.tooltip,
    required this.onCancel,
  });
  final String title;
  final String text;

  /// 叉的说明。
  final String tooltip;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(left: NekoSpace.sm, bottom: NekoSpace.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.labelLarge),
                Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.bodySmall),
              ],
            ),
          ),
          IconButton(tooltip: tooltip, onPressed: onCancel, icon: const Icon(Icons.close_rounded, size: 18)),
        ],
      ),
    );
  }
}

String activityVerb(String type) => switch (type) {
  'favorite' => tr('收藏了'),
  'comment' => tr('评论了'),
  'playlist' => tr('公开了歌单'),
  _ => tr('分享了'),
};

/// [socialScopes] 里每一类的名字和说明。
(String, String) scopeLabel(String scope) => switch (scope) {
  'listening' => (tr('正在听'), tr('你此刻在放的歌，看得到的人可以跟你一起听')),
  'history' => (tr('听歌记录'), tr('主页上的「最近在听」和「听得最多」')),
  'favorites' => (tr('收藏动态'), tr('你收藏了哪首歌')),
  'comments' => (tr('评论动态'), tr('你在哪首歌下发了评论')),
  _ => (tr('公开歌单'), tr('你选择公开的那些歌单')),
};

List<(String, String)> visibilityChoices() => [
  for (final value in const ['none', 'mutual', 'followers', 'everyone']) (value, audienceLabel(value)),
];

String audienceLabel(String audience) => switch (audience) {
  'none' => tr('仅自己'),
  'mutual' => tr('互相关注'),
  'followers' => tr('关注我的人'),
  _ => tr('所有人'),
};

/// 用浏览器打开一条歌曲分享。
void openSharePage(String token) => unawaited(
  launchUrl(
    Uri.parse('https://player.nekoh2o.top/s/${Uri.encodeComponent(token)}'),
    mode: LaunchMode.externalApplication,
  ),
);

String shortTime(int timestamp) {
  if (timestamp <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
  final now = DateTime.now();
  final sameDay = date.year == now.year && date.month == now.month && date.day == now.day;
  String two(int value) => value.toString().padLeft(2, '0');
  final time = '${two(date.hour)}:${two(date.minute)}';
  return sameDay ? time : '${date.month}/${date.day} $time';
}
