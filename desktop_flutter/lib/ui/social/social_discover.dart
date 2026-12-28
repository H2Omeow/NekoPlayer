import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../social_community.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import '../widgets/horizontal_shelf.dart';
import 'social_profile.dart';
import 'social_widgets.dart';

/// 发现页：上面搜索用户；没在搜的时候是大家在听的歌、热门歌单和最近活跃的人。
class SocialDiscoverView extends StatefulWidget {
  const SocialDiscoverView({super.key, required this.social});
  final SocialController social;

  @override
  State<SocialDiscoverView> createState() => _SocialDiscoverViewState();
}

class _SocialDiscoverViewState extends State<SocialDiscoverView> {
  final search = TextEditingController();

  SocialController get social => widget.social;
  SocialCommunity get community => social.community;

  @override
  void initState() {
    super.initState();
    // 会马上通知「开始读了」，外壳也在听，等这一帧画完再开始
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (search.text.isEmpty) social.clearSearch();
      unawaited(community.discover());
    });
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void find() => unawaited(social.search(search.text));

  void openProfile(String id) => unawaited(showSocialProfile(context, social, id));

  @override
  Widget build(BuildContext context) {
    final searched = social.searching || social.searchNote != null || social.searchResults.isNotEmpty;
    return Column(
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
                    suffixIcon: searched
                        ? IconButton(
                            tooltip: tr('清空'),
                            onPressed: () {
                              search.clear();
                              social.clearSearch();
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          )
                        : null,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    if (value.isEmpty) social.clearSearch();
                  },
                  onSubmitted: (_) => find(),
                ),
              ),
              const SizedBox(width: NekoSpace.sm),
              FilledButton(onPressed: find, child: Text(tr('搜索'))),
            ],
          ),
        ),
        if (social.searching) const LinearProgressIndicator(),
        Expanded(child: searched ? _results(context) : _discovery(context)),
      ],
    );
  }

  Widget _results(BuildContext context) => social.searchResults.isEmpty
      ? social.searching
            ? const SizedBox()
            : SocialNotice(icon: Icons.person_search_rounded, title: social.searchNote ?? tr('没有找到用户'))
      : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md),
          itemCount: social.searchResults.length,
          itemBuilder: (context, index) => _person(context, social.searchResults[index]),
        );

  Widget _person(BuildContext context, SocialProfile person) {
    final recent = person.recent['nm']?.toString() ?? '';
    return ListTile(
      leading: SocialAvatar(profile: person, size: 44),
      title: Text(person.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        recent.isNotEmpty
            ? tr('最近在听 {title}', {'title': recent})
            : person.bio.isNotEmpty
            ? person.bio
            : '@${person.username}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: FollowButton(social: social, person: person),
      onTap: () => openProfile(person.id),
    );
  }

  Widget _discovery(BuildContext context) {
    final found = community.discovery;
    if (found == null) {
      return community.discoveryError == null
          ? const Center(child: CircularProgressIndicator())
          : SocialNotice.failed(community.discoveryError!, onRetry: () => unawaited(community.discover()));
    }
    if (found.isEmpty) {
      return SocialNotice(
        icon: Icons.explore_outlined,
        title: tr('这里还没有内容'),
        description: tr('等大家听歌、公开歌单、发动态以后，这里就会有推荐。你可以先在上面搜索认识的人。'),
      );
    }
    Widget title(String value) => Padding(
      padding: const EdgeInsets.only(top: NekoSpace.md, bottom: NekoSpace.sm),
      child: Text(value, style: Theme.of(context).textTheme.titleSmall),
    );
    final tracks = [for (final song in found.songs) song.track];
    return ListView(
      padding: const EdgeInsets.fromLTRB(NekoSpace.lg, 0, NekoSpace.lg, NekoSpace.lg),
      children: [
        if (found.songs.isNotEmpty) ...[
          title(tr('大家最近在听')),
          _shelf(found.songs.length, (index) {
            final song = found.songs[index];
            return _Tile(
              cover: Artwork(track: song.track, size: _Tile.width),
              title: song.track.title,
              lines: [song.track.artist, tr('{count} 人听过', {'count': song.listeners})],
              onTap: () => unawaited(social.playAll(tracks, index)),
            );
          }),
        ],
        if (found.playlists.isNotEmpty) ...[
          title(tr('热门歌单')),
          _shelf(found.playlists.length, (index) {
            final playlist = found.playlists[index];
            return _Tile(
              cover: Artwork(
                url: playlist.cover,
                size: _Tile.width,
                label: playlist.name,
                icon: Icons.queue_music_rounded,
              ),
              title: playlist.name,
              lines: [
                playlist.owner?.displayName ?? tr('用户'),
                [
                  tr('{count} 首歌曲', {'count': playlist.count}),
                  if (playlist.likes > 0) tr('{count} 个赞', {'count': playlist.likes}),
                ].join(' · '),
              ],
              onTap: () => unawaited(showSocialPlaylist(context, social, playlist.id)),
            );
          }),
        ],
        if (found.people.isNotEmpty) ...[
          title(tr('最近活跃的人')),
          for (final person in found.people) _person(context, person),
        ],
      ],
    );
  }

  Widget _shelf(int count, Widget Function(int index) tile) {
    // 字号放大以后三行字会变高
    final height = _Tile.width + MediaQuery.textScalerOf(context).scale(66) + NekoSpace.lg;
    return HorizontalShelf(
      height: height,
      arrowCenter: _Tile.width / 2,
      spacing: NekoSpace.xs,
      itemCount: count,
      itemBuilder: (context, index) => tile(index),
    );
  }
}

/// 横排里的一格：封面和三行字。
class _Tile extends StatelessWidget {
  const _Tile({required this.cover, required this.title, required this.lines, required this.onTap});
  static const width = 128.0;

  final Widget cover;
  final String title;
  final List<String> lines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      borderRadius: BorderRadius.circular(NekoRadius.control),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(NekoSpace.xs),
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cover,
              const SizedBox(height: NekoSpace.xs),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
              for (final line in lines)
                Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    ),
  );
}
