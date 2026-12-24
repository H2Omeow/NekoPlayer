import '../i18n/tr.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/native_music_catalog.dart';
import '../desktop_integration.dart' show VideoRemote;
import '../diagnostics/crash_log.dart';
import '../diagnostics/mpv_logging.dart';
import '../domain/online_music.dart';
import '../playback/desktop_video_controller.dart';
import '../video_search_controller.dart';
import 'neko_theme.dart';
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
          builder: (_) => _VideoPlaybackPage(
            uri: uri,
            resolve: () => widget.catalog.videoUrl(video),
            video: video,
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

class _VideoPlaybackPage extends StatefulWidget {
  const _VideoPlaybackPage({
    required this.uri,
    required this.resolve,
    required this.video,
    required this.volume,
    this.onRemote,
  });
  final Uri uri;

  /// 地址会过期，重试时重新取一个。
  final Future<Uri> Function() resolve;
  final MusicVideo video;
  final double volume;
  final void Function(VideoRemote? mv)? onRemote;
  @override
  State<_VideoPlaybackPage> createState() => _VideoPlaybackPageState();
}

class _VideoPlaybackPageState extends State<_VideoPlaybackPage> {
  late final Player player;
  late final VideoController video;
  late final List<StreamSubscription<void>> subscriptions;
  late Future<void> ready;
  late final remote = _MvRemote(player, widget.video);
  String? error;
  Duration troubleAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'NekoPlayer MV',
        bufferSize: 16 * 1024 * 1024,
        logLevel: mpvLogConfigurationLevel,
      ),
    );
    video = createDesktopVideoController(
      player,
      onOutputError: () => showTrouble(tr('视频解码失败，请检查视频地址与播放依赖。')),
    );
    subscriptions = [
      attachMpvLog(player, 'mpv-video'),
      player.stream.error.listen((message) {
        CrashLog.error('mpv-video', 'playback error: $message');
        showTrouble(tr('视频解码失败，请检查视频地址与播放依赖。'));
      }),
      player.stream.playing.listen((_) => widget.onRemote?.call(remote)),
      // 报过错但还在往前放，就是自己好了
      player.stream.position.listen((position) {
        remote.moved();
        if (error != null && position - troubleAt > const Duration(seconds: 1)) {
          setState(() => error = null);
        }
      }),
    ];
    ready = open();
  }

  void showTrouble(String message) {
    if (!mounted) return;
    setState(() {
      error = message;
      troubleAt = player.state.position;
    });
  }

  Future<void> open({Duration? resumeAt}) async {
    try {
      await video.platform.future;
      final uri = resumeAt == null ? widget.uri : await widget.resolve();
      if (!mounted) return;
      await player.setVolume(widget.volume.clamp(0, 100));
      await player.open(Media('$uri', start: resumeAt));
    } catch (failure, stack) {
      CrashLog.error(
        'mpv-video',
        'Video open failed',
        error: failure,
        stack: stack,
      );
      showTrouble(
        failure is MusicSearchException
            ? failure.message
            : tr('视频无法播放，请稍后重试。'),
      );
    }
  }

  void retry() {
    final at = player.state.position;
    setState(() => error = null);
    ready = ready.then((_) => open(resumeAt: at));
  }

  @override
  void dispose() {
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    // 离开时界面树是锁定的，放到之后再通知
    final onRemote = widget.onRemote;
    scheduleMicrotask(() => onRemote?.call(null));
    // The Video widget is already unmounted here; wait for any pending open
    // before tearing down libmpv and the render context.
    unawaited(
      ready.then((_) => player.dispose()).catchError((
        Object failure,
        StackTrace stack,
      ) {
        CrashLog.error(
          'mpv-video',
          'Video player dispose failed',
          error: failure,
          stack: stack,
        );
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: Text(widget.video.title)),
    body: Stack(
      children: [
        Video(controller: video),
        if (error case final message?)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(NekoSpace.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InlineNotice(message, error: true),
                  const SizedBox(height: NekoSpace.md),
                  FilledButton.tonalIcon(
                    onPressed: retry,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(tr('重试')),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

/// 正在放的 MV，给媒体键和系统媒体面板用。
class _MvRemote extends ChangeNotifier implements VideoRemote {
  _MvRemote(this._player, this._video);

  final Player _player;
  final MusicVideo _video;

  void moved() => notifyListeners();

  @override
  Listenable get progress => this;
  @override
  String get id => 'mv:${_video.key}';
  @override
  String get title => _video.title;
  @override
  String get artist => _video.artist;
  @override
  bool get playing => _player.state.playing;
  @override
  Duration get position => _player.state.position;
  @override
  Duration get duration => _player.state.duration;
  @override
  double get volume => _player.state.volume;
  @override
  double get rate => _player.state.rate;

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> toggle() => _player.playOrPause();
  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  void setVolume(double value) => unawaited(_player.setVolume(value.clamp(0, 100)));
  @override
  void setRate(double value) => unawaited(_player.setRate(value.clamp(0.5, 2)));
}
