import '../i18n/tr.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/native_music_catalog.dart';
import '../desktop_integration.dart' show VideoRemote;
import '../domain/online_music.dart';
import '../video_search_controller.dart';
import 'neko_theme.dart';
import 'video/simple_video_page.dart';
import 'widgets/artwork.dart';
import 'widgets/empty_state.dart';
import 'widgets/page_layout.dart';
import 'widgets/settings_list.dart';

class MusicVideosPage extends StatefulWidget {
  const MusicVideosPage({
    super.key,
    required this.catalog,
    required this.pauseMusic,
    this.onOpenBili,
    this.onRemote,
    this.provider = MusicProvider.netease,
    this.volume = 75,
  });
  final NativeMusicCatalog catalog;
  final Future<void> Function() pauseMusic;

  /// B 站的视频用软件自己的视频页播放（清晰度、弹幕、评论都在那里）。
  final void Function(BuildContext context, MusicVideo video)? onOpenBili;
  /// MV 开着时把它交给媒体键和系统媒体面板，否则按一下播放键，音乐会盖着 MV 响起来。
  final void Function(VideoRemote? mv)? onRemote;
  final MusicProvider provider;
  final double volume;
  @override
  State<MusicVideosPage> createState() => _MusicVideosPageState();
}

class _MusicVideosPageState extends State<MusicVideosPage> {
  late final VideoSearchController search = VideoSearchController(
    widget.catalog.searchVideos,
    provider: MusicProvider.official.contains(widget.provider) ? widget.provider : MusicProvider.netease,
  );
  final input = TextEditingController();
  bool resolving = false;
  String? error;

  Future<void> play(MusicVideo video) async {
    if (resolving) return;
    final openBili = widget.onOpenBili;
    if (video.provider == MusicProvider.gatewayBilibili && openBili != null) {
      openBili(context, video);
      return;
    }
    setState(() {
      resolving = true;
      error = null;
    });
    try {
      final uri = await widget.catalog.videoUrl(video);
      if (!mounted) return;
      await widget.pauseMusic();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SimpleVideoPage(
            id: 'mv:${video.key}',
            title: video.title,
            artist: video.artist,
            source: ({required retrying}) async => '${retrying ? await widget.catalog.videoUrl(video) : uri}',
            volume: widget.volume,
            onRemote: widget.onRemote,
          ),
        ),
      );
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = failure is MusicSearchException
              ? failure.message
              : tr('MV 暂时无法播放，请检查网络与播放设备。'),
        );
      }
    } finally {
      if (mounted) setState(() => resolving = false);
    }
  }

  @override
  void dispose() {
    search.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    return Scaffold(
      appBar: AppBar(title:       Text(tr('音乐 MV'))),
      body: ListenableBuilder(
        listenable: search,
        builder: (context, _) => CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: input,
                      maxLength: 200,
                      textInputAction: TextInputAction.search,
                      onSubmitted: search.search,
                      decoration: InputDecoration(
                        hintText: tr('搜索 MV、歌手'),
                        counterText: '',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: IconButton(
                          tooltip: tr('搜索 MV'),
                          onPressed: () => search.search(input.text),
                          icon: const Icon(Icons.arrow_forward_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(height: NekoSpace.md),
                    Wrap(
                      spacing: NekoSpace.sm,
                      runSpacing: NekoSpace.sm,
                      children: [
                        for (final provider in MusicProvider.official)
                          ChoiceChip(
                            label: Text(provider.label),
                            selected: search.provider == provider,
                            onSelected: resolving
                                ? null
                                : (_) => search.selectProvider(provider),
                          ),
                      ],
                    ),
                    const SizedBox(height: NekoSpace.lg),
                    if (search.loading || resolving)
                      const LinearProgressIndicator(),
                    if (error ?? search.error case final message?)
                      InlineNotice(message, error: true),
                    const SizedBox(height: NekoSpace.md),
                  ],
                ),
              ),
            ),
            if (search.videos.isEmpty)
                    SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.smart_display_outlined,
                  title: tr('搜索音乐 MV'),
                  description: tr('网易云、酷狗和 B站 的 MV 都能搜，播放时会暂停音乐。'),
                ),
              )
            else ...[
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 320,
                    mainAxisSpacing: NekoSpace.lg,
                    crossAxisSpacing: NekoSpace.lg,
                    childAspectRatio: 16 / 14,
                  ),
                  itemCount: search.videos.length,
                  itemBuilder: (context, index) => _VideoCard(
                    video: search.videos[index],
                    onTap: resolving ? null : () => play(search.videos[index]),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(NekoSpace.lg),
                  child: search.hasMore
                      ? Center(
                          child: TextButton(
                            onPressed: search.loading ? null : search.loadMore,
                            child:       Text(tr('加载更多')),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.video, this.onTap});
  final MusicVideo video;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final uri = Artwork.safeUri(video.artwork);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(NekoRadius.card),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(NekoRadius.card),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (uri == null)
                    ColoredBox(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    )
                  else
                    Image.network(
                      uri.toString(),
                      fit: BoxFit.cover,
                      cacheWidth: 480,
                      errorBuilder: (context, _, _) => ColoredBox(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHigh,
                      ),
                    ),
                  const Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x73000000),
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(NekoSpace.sm),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: NekoSpace.sm),
          Text(
            video.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            video.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall,
          ),
        ],
      ),
    );
  }
}
