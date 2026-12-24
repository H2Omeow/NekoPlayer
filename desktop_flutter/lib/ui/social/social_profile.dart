import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/social_repository.dart';
import '../../domain/library.dart';
import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import 'social_widgets.dart';

/// 打开 [userId] 的主页。粉丝、关注的人、歌单都在同一个窗口里一层层打开，可以返回。
///
/// [onChat] 负责把聊天显示出来；已经在社区页面里时不用给。
Future<void> showSocialProfile(
  BuildContext context,
  SocialController social,
  String userId, {
  void Function(String userId)? onChat,
}) => _showWindow(context, _ProfilePage(social: social, userId: userId, onChat: onChat));

/// 直接打开一个公开的歌单。
Future<void> showSocialPlaylist(
  BuildContext context,
  SocialController social,
  String playlistId, {
  void Function(String userId)? onChat,
}) => _showWindow(context, _PlaylistPage(social: social, playlistId: playlistId, onChat: onChat));

Future<void> _showWindow(BuildContext context, Widget first) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: 480,
      height: math.min(720, MediaQuery.sizeOf(context).height - 96),
      child: Navigator(onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => first)),
    ),
  ),
);

/// 窗口里的一页：标题栏（能返回时有返回）和内容。
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).dialogTheme.backgroundColor,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(NekoSpace.sm),
          child: Row(
            children: [
              if (Navigator.of(context).canPop()) const BackButton() else const SizedBox(width: NekoSpace.sm),
              const SizedBox(width: NekoSpace.xs),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              CloseButton(onPressed: () => Navigator.of(context, rootNavigator: true).pop()),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

/// 读一份数据来显示。没读出来时说原因、可以重试；重读时先留着旧的。
class _Loaded<T> extends StatefulWidget {
  const _Loaded({required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T value, VoidCallback reload) builder;

  @override
  State<_Loaded<T>> createState() => _LoadedState<T>();
}

class _LoadedState<T> extends State<_Loaded<T>> {
  T? value;
  String? error;
  int request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    final current = ++request;
    T? next;
    String? failure;
    try {
      next = await widget.load();
    } catch (error) {
      failure = socialFailure(error);
    }
    if (!mounted || current != request) return;
    setState(() {
      value = next ?? value;
      error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loaded = value;
    if (loaded != null) return widget.builder(context, loaded, () => unawaited(load()));
    if (error == null) return const Center(child: CircularProgressIndicator());
    return SocialNotice.failed(
      error!,
      onRetry: () {
        setState(() => error = null);
        unawaited(load());
      },
    );
  }
}

/// 用户主页：资料、正在听、公开歌单、最近在听、听得最多、动态。
class _ProfilePage extends StatelessWidget {
  const _ProfilePage({required this.social, required this.userId, this.onChat});
  final SocialController social;
  final String userId;
  final void Function(String userId)? onChat;

  @override
  Widget build(BuildContext context) => _Page(
    title: tr('个人主页'),
    child: _Loaded(
      load: () => social.loadProfile(userId),
      builder: (context, profile, reload) => ListenableBuilder(
        listenable: social,
        builder: (context, _) => _content(context, profile, reload),
      ),
    ),
  );

  Widget _content(BuildContext context, SocialProfile profile, VoidCallback reload) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    // 看过别的页回来，关注数、公开的内容可能都变了
    Future<void> open(Widget page) async {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
      reload();
    }

    final relation = social.isFollowing(profile) && profile.followsYou
        ? tr('互相关注')
        : profile.followsYou
        ? tr('关注了你')
        : null;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: NekoSpace.lg, bottom: NekoSpace.sm),
      child: Text(title, style: text.titleSmall),
    );
    Widget note(String value) => Padding(
      padding: const EdgeInsets.only(top: NekoSpace.lg),
      child: Text(value, style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
    );
    Widget play(Map<String, dynamic> song, Track? track, String detail) => Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.sm),
      child: SongLine(
        song: song,
        track: track,
        detail: detail,
        trailing: TextButton(
          onPressed: track == null ? null : () => unawaited(social.playTrack(track)),
          child: Text(tr('播放')),
        ),
      ),
    );
    Widget people(String label, {required bool followers}) => TextButton(
      onPressed: () => unawaited(
        open(_PeoplePage(social: social, person: profile, followers: followers, onChat: onChat)),
      ),
      child: Text(label),
    );
    final listening = profile.listening;
    return ListView(
      // 头像框比头像大一圈，上下要留出地方
      padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.lg, NekoSpace.xl, NekoSpace.xl),
      children: [
        Center(
          child: SocialAvatar(profile: profile, size: 76, frame: profile.isSelf ? social.frame : null),
        ),
        const SizedBox(height: 20),
        Text(profile.displayName, textAlign: TextAlign.center, style: text.titleLarge),
        Text(
          ['@${profile.username}', ?relation].join(' · '),
          textAlign: TextAlign.center,
          style: text.bodySmall,
        ),
        if (profile.bio.isNotEmpty) ...[
          const SizedBox(height: NekoSpace.sm),
          Text(profile.bio, textAlign: TextAlign.center),
        ],
        const SizedBox(height: NekoSpace.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            people(tr('{count} 粉丝', {'count': profile.followers}), followers: true),
            const SizedBox(width: NekoSpace.md),
            people(tr('{count} 关注', {'count': profile.following}), followers: false),
          ],
        ),
        if (profile.isSelf)
          Wrap(
            spacing: NekoSpace.sm,
            runSpacing: NekoSpace.sm,
            alignment: WrapAlignment.center,
            children: [
              if (social.frames.any((name) => avatarFrameLabel(name) != null))
                OutlinedButton.icon(
                  onPressed: () => unawaited(open(_FramePage(social: social, profile: profile))),
                  icon: const Icon(Icons.filter_frames_outlined, size: 18),
                  label: Text(tr('头像框')),
                ),
              OutlinedButton.icon(
                onPressed: () => unawaited(open(_PrivacyPage(social: social))),
                icon: const Icon(Icons.lock_outline_rounded, size: 18),
                label: Text(tr('隐私设置')),
              ),
            ],
          )
        else ...[
          const SizedBox(height: NekoSpace.sm),
          Wrap(
            spacing: NekoSpace.sm,
            runSpacing: NekoSpace.sm,
            alignment: WrapAlignment.center,
            children: [
              FollowButton(social: social, person: profile, onChanged: reload),
              OutlinedButton(
                onPressed: () {
                  Navigator.of(context, rootNavigator: true).pop();
                  onChat != null ? onChat!(profile.id) : unawaited(social.openChat(profile.id));
                },
                child: Text(tr('私信')),
              ),
              OutlinedButton(
                onPressed: () async {
                  await social.toggleBlock(profile);
                  reload();
                },
                style: OutlinedButton.styleFrom(foregroundColor: colors.error),
                child: Text(profile.blockedByMe ? tr('取消拉黑') : tr('拉黑')),
              ),
            ],
          ),
        ],
        if (listening != null) ...[
          section(tr('正在听')),
          if (profile.isSelf)
            SongLine(song: listening.song, track: listening.track)
          else
            ListeningCard(social: social, entry: listening),
        ],
        if (profile.playlists.isNotEmpty) section(tr('公开歌单')),
        for (final playlist in profile.playlists)
          Padding(
            padding: const EdgeInsets.only(bottom: NekoSpace.sm),
            child: PlaylistLine(
              playlist: playlist,
              onOpen: () => unawaited(
                open(_PlaylistPage(social: social, playlistId: playlist.id, onChat: onChat)),
              ),
            ),
          ),
        if (profile.listeningHidden)
          note(tr('对方没有向你公开听歌记录'))
        else ...[
          if (profile.recentSongs.isNotEmpty) section(tr('最近在听')),
          for (final item in profile.recentSongs.take(5)) play(item.song, item.track, shortTime(item.lastAt)),
          if (profile.topSongs.isNotEmpty) section(tr('听得最多')),
          for (final item in profile.topSongs.take(5))
            play(item.song, item.track, tr('{count} 次', {'count': item.count})),
          if (profile.recentSongs.isEmpty && listening == null) note(tr('还没有听歌记录')),
        ],
        if (profile.activities.isNotEmpty) section(tr('动态')),
        for (final item in profile.activities.take(10)) ...[
          play(item.anySong, item.track, '${activityVerb(item.type)} · ${shortTime(item.createdAt)}'),
          if (item.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 56, bottom: NekoSpace.sm),
              child: Text(item.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: text.bodySmall),
            ),
        ],
      ],
    );
  }
}

/// 粉丝或关注的人，翻到底自动接着读。
class _PeoplePage extends StatefulWidget {
  const _PeoplePage({required this.social, required this.person, required this.followers, this.onChat});
  final SocialController social;
  final SocialProfile person;
  final bool followers;
  final void Function(String userId)? onChat;

  @override
  State<_PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<_PeoplePage> {
  final people = <SocialProfile>[];
  int offset = 0;
  bool more = true;
  bool loading = false;
  String? error;

  SocialController get social => widget.social;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    if (loading) return;
    loading = true;
    try {
      final page = await social.loadPeople(widget.person.id, followers: widget.followers, offset: offset);
      if (!mounted) return;
      offset += SocialRepository.pageSize;
      // 翻页途中有人关注或取关，后一页会和前一页有重复
      final known = {for (final item in people) item.id};
      people.addAll(page.users.where((item) => known.add(item.id)));
      more = page.more;
      error = null;
    } catch (failure) {
      if (!mounted) return;
      error = socialFailure(failure);
    }
    setState(() => loading = false);
  }

  void retry() {
    setState(() => error = null);
    unawaited(load());
  }

  @override
  Widget build(BuildContext context) => _Page(
    title: widget.followers
        ? tr('{name} 的粉丝', {'name': widget.person.displayName})
        : tr('{name} 关注的人', {'name': widget.person.displayName}),
    child: people.isEmpty && !more
        ? SocialNotice(
            icon: Icons.people_outline_rounded,
            title: widget.followers ? tr('还没有粉丝') : tr('还没有关注任何人'),
          )
        : people.isEmpty && error != null
        ? SocialNotice.failed(error!, onRetry: retry)
        : ListenableBuilder(
            listenable: social,
            builder: (context, _) => ListView.builder(
              padding: const EdgeInsets.fromLTRB(NekoSpace.sm, 0, NekoSpace.sm, NekoSpace.lg),
              itemCount: people.length + (more ? 1 : 0),
              itemBuilder: (context, index) => index < people.length ? _row(context, people[index]) : _tail(),
            ),
          ),
  );

  Widget _row(BuildContext context, SocialProfile person) => ListTile(
    leading: SocialAvatar(profile: person, size: 44),
    title: Text(person.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      person.bio.isNotEmpty ? person.bio : '@${person.username}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: FollowButton(social: social, person: person),
    onTap: () => unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _ProfilePage(social: social, userId: person.id, onChat: widget.onChat),
        ),
      ),
    ),
  );

  Widget _tail() {
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.all(NekoSpace.md),
        child: Center(child: TextButton(onPressed: retry, child: Text(tr('没读出来，点这里重试')))),
      );
    }
    // 露出来了就接着读下一页
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(load());
    });
    return const Padding(
      padding: EdgeInsets.all(NekoSpace.lg),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

/// 别人（或自己）公开的歌单。
class _PlaylistPage extends StatelessWidget {
  const _PlaylistPage({required this.social, required this.playlistId, this.onChat});
  final SocialController social;
  final String playlistId;
  final void Function(String userId)? onChat;

  @override
  Widget build(BuildContext context) => _Page(
    title: tr('公开歌单'),
    child: _Loaded(
      load: () => social.repository.playlist(playlistId),
      builder: (context, playlist, _) => _content(context, playlist),
    ),
  );

  /// 不再公开。本机已经没有这个歌单了，也能在这里取消。
  Future<void> _unpublish(BuildContext context, SocialPlaylist playlist) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('不再公开「{name}」？', {'name': playlist.name})),
        content: Text(tr('别人不能再打开它。你自己的歌单不受影响。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('保持公开'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('取消公开'))),
        ],
      ),
    );
    if (sure != true || !await social.unpublish(playlist) || !context.mounted) return;
    final navigator = Navigator.of(context);
    navigator.canPop() ? navigator.pop() : Navigator.of(context, rootNavigator: true).pop();
  }

  Widget _content(BuildContext context, SocialPlaylist playlist) {
    final text = Theme.of(context).textTheme;
    final tracks = playlist.tracks;
    final owner = playlist.owner;
    final missing = playlist.songs.length - tracks.length;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(NekoSpace.xl, 0, NekoSpace.xl, NekoSpace.md),
          sliver: SliverList.list(
            children: [
              Row(
                children: [
                  Artwork(url: playlist.cover, size: 104, label: playlist.name, icon: Icons.queue_music_rounded),
                  const SizedBox(width: NekoSpace.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(playlist.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleLarge),
                        const SizedBox(height: NekoSpace.xs),
                        if (owner != null)
                          InkWell(
                            onTap: () => unawaited(
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => _ProfilePage(social: social, userId: owner.id, onChat: onChat),
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                SocialAvatar(profile: owner, size: 22),
                                const SizedBox(width: NekoSpace.sm),
                                Flexible(
                                  child: Text(owner.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: NekoSpace.xs),
                        Text(
                          [
                            tr('{count} 首歌曲', {'count': playlist.count}),
                            tr('{time} 更新', {'time': shortTime(playlist.updatedAt)}),
                          ].join(' · '),
                          style: text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (playlist.description.isNotEmpty) ...[
                const SizedBox(height: NekoSpace.md),
                Text(playlist.description),
              ],
              const SizedBox(height: NekoSpace.md),
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                children: [
                  FilledButton.icon(
                    onPressed: tracks.isEmpty ? null : () => unawaited(social.playAll(tracks)),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(tr('播放全部')),
                  ),
                  if (playlist.owned)
                    OutlinedButton(
                      onPressed: () => unawaited(_unpublish(context, playlist)),
                      child: Text(tr('取消公开')),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: tracks.isEmpty ? null : () => social.keepPlaylist(playlist),
                      icon: const Icon(Icons.library_add_outlined, size: 18),
                      label: Text(tr('存到我的歌单')),
                    ),
                ],
              ),
              if (missing > 0)
                Padding(
                  padding: const EdgeInsets.only(top: NekoSpace.sm),
                  child: Text(tr('有 {count} 首歌当前版本放不了，没有列出来。', {'count': missing}), style: text.bodySmall),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(NekoSpace.md, 0, NekoSpace.md, NekoSpace.lg),
          sliver: SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (context, index) {
              final track = tracks[index];
              return ListTile(
                dense: true,
                leading: Artwork(track: track, size: 40),
                title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => unawaited(social.playAll(tracks, index)),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 换头像框，或者摘下来。
class _FramePage extends StatelessWidget {
  const _FramePage({required this.social, required this.profile});
  final SocialController social;
  final SocialProfile profile;

  @override
  Widget build(BuildContext context) => _Page(
    title: tr('头像框'),
    child: ListenableBuilder(
      listenable: social,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(NekoSpace.xl),
        children: [
          Wrap(
            spacing: NekoSpace.md,
            runSpacing: NekoSpace.md,
            alignment: WrapAlignment.center,
            children: [
              for (final name in social.frames)
                if (avatarFrameLabel(name) case final label?) _choice(context, name, label),
              _choice(context, '', tr('不戴')),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _choice(BuildContext context, String name, String label) {
    final colors = Theme.of(context).colorScheme;
    final worn = social.frame == name;
    return Semantics(
      button: true,
      selected: worn,
      child: Material(
        color: colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NekoRadius.card),
          side: worn ? BorderSide(color: colors.primary, width: 2) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: social.savingFrame ? null : () => unawaited(social.wearFrame(name)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 28, 32, NekoSpace.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SocialAvatar(profile: profile, size: 72, frame: name),
                const SizedBox(height: 24),
                Text(label, style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 自己的隐私设置：谁能私信，几类内容分别给谁看。
class _PrivacyPage extends StatefulWidget {
  const _PrivacyPage({required this.social});
  final SocialController social;

  @override
  State<_PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<_PrivacyPage> {
  SocialController get social => widget.social;

  @override
  void initState() {
    super.initState();
    unawaited(social.loadPreferences());
  }

  @override
  Widget build(BuildContext context) => _Page(
    title: tr('隐私设置'),
    child: ListenableBuilder(
      listenable: social,
      builder: (context, _) {
        final prefs = social.preferences;
        if (prefs == null) {
          return social.preferencesError == null
              ? const Center(child: CircularProgressIndicator())
              : SocialNotice.failed(
                  social.preferencesError!,
                  onRetry: () => unawaited(social.loadPreferences()),
                );
        }
        void Function(String)? pick(String key) =>
            social.savingPreferences ? null : (value) => unawaited(social.setPreference(key, value));
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(NekoSpace.xl, 0, NekoSpace.xl, NekoSpace.xl),
          itemCount: socialScopes.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: NekoSpace.lg),
          itemBuilder: (context, index) {
            if (index == 0) {
              return SocialChoice(
                title: tr('私信接收范围'),
                options: [('everyone', tr('所有人')), ('following', tr('我关注的人'))],
                selected: prefs.dmPolicy,
                onSelect: pick('dmPolicy'),
              );
            }
            final scope = socialScopes[index - 1];
            final (title, description) = scopeLabel(scope);
            return SocialChoice(
              title: title,
              description: description,
              options: visibilityChoices(),
              selected: prefs.of(scope),
              onSelect: pick(scope),
            );
          },
        );
      },
    ),
  );
}
