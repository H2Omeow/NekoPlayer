import '../cloud/cloud_files_client.dart';
import '../cloud/listen_reporter.dart';
import '../i18n/tr.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../appearance_controller.dart';
import '../data/account_music_repository.dart';
import '../data/catalog_browse_repository.dart';
import '../data/comments_repository.dart';
import '../data/library_store.dart';
import '../data/native_music_catalog.dart';
import '../data/preferences_file.dart';
import '../desktop_integration.dart';
import '../deep_links.dart';
import '../domain/library.dart';
import '../domain/online_music.dart';
import '../dynamic_lyrics.dart';
import '../i18n/app_language.dart';
import '../player_controller.dart';
import '../search_controller.dart' as online;
import '../site_controller.dart';
import '../social_controller.dart';
import '../sync/account_verifier.dart';
import '../sync/cloud_sync_controller.dart';
import '../sync/sync_state_store.dart';
import '../update/update_checker.dart';
import '../update/update_controller.dart';
import 'account_music_page.dart';
import 'app_shortcuts.dart';
import 'catalog_browse_page.dart';
import 'comments_page.dart';
import 'download_quality_dialog.dart';
import 'downloads_page.dart';
import 'festival/festival_host.dart';
import 'library/home_page.dart';
import 'library/library_actions.dart';
import 'library/track_collection_page.dart';
import 'music_videos_page.dart';
import 'video/video_bar.dart';
import '../video/bili_client.dart';
import '../video/bili_music.dart';
import 'video/video_hub.dart';
import 'video/video_music_actions.dart';
import 'video/video_page.dart';
import 'cloud_files_page.dart';
import 'neko_theme.dart';
import 'now_playing/now_playing_page.dart';
import 'player_background.dart';
import 'online_search_page.dart';
import 'playback_error.dart';
import 'plugin_subscriptions_page.dart';
import 'settings/settings_page.dart';
import 'settings/update_dialog.dart';
import 'shell/destinations.dart';
import 'shell/player_bar.dart';
import 'shell/queue_panel.dart';
import 'shell/sidebar.dart';
import 'social/publish_playlist_dialog.dart';
import 'social/social_page.dart';
import 'social/social_profile.dart';
import 'social/song_share_dialog.dart';
import 'toast.dart';
import 'video/video_fullscreen.dart';
import 'widgets/blurred_image.dart';
import 'widgets/settings_list.dart';

export 'now_playing/now_playing_page.dart' show FullPlayer, LyricsView;
export 'shell/player_bar.dart';
export 'widgets/artwork.dart';
export 'widgets/empty_state.dart';

class NekoApp extends StatefulWidget {
  const NekoApp({
    super.key,
    required this.controller,
    required this.language,
    this.deepLinks,
  });

  final PlayerController controller;
  final AppLanguage language;
  final DeepLinkRouter? deepLinks;

  @override
  State<NekoApp> createState() => _NekoAppState();
}

class _NekoAppState extends State<NekoApp> {
  final appearance = AppearanceController();

  /// 盖满整个窗口的页面。
  static final _covers = Listenable.merge([playerCoversWindow, videoFullscreen]);

  /// 关窗口、从托盘退出时，等刚改的内容写进文件再走。
  final _exit = AppLifecycleListener(
    onExitRequested: () async {
      await PreferencesFile.flush().timeout(const Duration(seconds: 2), onTimeout: () {});
      return AppExitResponse.exit;
    },
  );

  @override
  void initState() {
    super.initState();
    unawaited(appearance.initialize());
  }

  @override
  void dispose() {
    _exit.dispose();
    appearance.dispose();
    final source = widget.controller.onlineSource;
    if (source is NativeMusicCatalog) source.cache?.dispose();
    if (source is NativeMusicCatalog) source.subscriptions?.dispose();
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([appearance, widget.language]),
    builder: (context, _) {
      final wallpaper =
          appearance.wallpaperEnabled && appearance.wallpaper != null;
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'NekoPlayer',
        locale: widget.language.locale,
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
          Locale('en'),
          Locale('ja'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        localeListResolutionCallback: (locales, supported) =>
            localeForTag(resolveLanguageTag(systemLanguageTag, locales ?? const [])),
        theme: nekoTheme(
          brightness: Brightness.light,
          controlAlpha: appearance.controls,
          wallpaper: wallpaper,
          customFont: appearance.fontFamily,
          reduceMotion: appearance.performanceUiEnabled,
          festive: appearance.festive,
        ),
        darkTheme: nekoTheme(
          controlAlpha: appearance.controls,
          wallpaper: wallpaper,
          customFont: appearance.fontFamily,
          reduceMotion: appearance.performanceUiEnabled,
          festive: appearance.festive,
        ),
        themeMode: appearance.theme,
        builder: (context, child) => AppearanceScope(
          controller: appearance,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(
                MediaQuery.textScalerOf(context).scale(1) * appearance.scale,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (wallpaper)
                  ListenableBuilder(
                    listenable: _covers,
                    builder: (context, wallpaper) => Visibility.maintain(
                      visible: !playerCoversWindow.value && !videoFullscreen.value,
                      child: wallpaper!,
                    ),
                    // 预先算好的模糊图，不再每帧实时模糊（见 BlurredImage）
                    child: BlurredImage(
                      image: ResizeImage(
                        FileImage(File(appearance.wallpaper!)),
                        width: 1920,
                      ),
                      sigma: appearance.effectiveBlur(
                        appearance.blur,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                      overlay: Theme.of(context).colorScheme.surfaceContainerLowest
                          .withValues(alpha: appearance.mask),
                      fallback: ColoredBox(
                        color: Theme.of(context).colorScheme.surface,
                      ),
                    ),
                  ),
                child ?? const SizedBox(),
              ],
            ),
          ),
        ),
        home: PlayerShell(
          controller: widget.controller,
          deepLinks: widget.deepLinks,
          language: widget.language,
          checkForUpdates: true,
        ),
      );
    },
  );
}

/// The main window: sidebar, content panel with its own navigation stack,
/// optional queue panel and the transport bar.
class PlayerShell extends StatefulWidget {
  PlayerShell({
    super.key,
    required this.controller,
    this.deepLinks,
    AppLanguage? language,
    this.checkForUpdates = false,
    this.createVideoHub,
  }) : language = language ?? AppLanguage();

  final PlayerController controller;
  final DeepLinkRouter? deepLinks;
  final AppLanguage language;

  /// 启动后是否在后台自动检查更新（还要看设置里的开关）。只有正式启动的应用打开，
  /// 界面测试里构造的外壳不会联网。
  final bool checkForUpdates;

  /// B 站视频用哪套接口和播放器；测试里换成假的，不联网。
  final VideoHub Function(PlayerController music)? createVideoHub;

  @override
  State<PlayerShell> createState() => _PlayerShellState();
}

class _PlayerShellState extends State<PlayerShell> {
  late final dynamicLyrics = DynamicLyricsServer(
    snapshot: () => dynamicLyricsSnapshot(
      track: controller.current,
      lyrics: controller.lyrics,
      position: controller.position,
      duration: controller.duration,
      playing: controller.playing,
      rate: controller.rate,
      showTranslation: controller.showTranslation,
    ),
  );
  late final NativeMusicCatalog catalog;
  late final online.SearchController onlineSearch;
  late final SiteController site;
  late final ListenReporter listening;
  late final SocialController social;
  late final CloudSyncController cloudSync;
  late final DesktopIntegration integration;
  late final LibraryActions actions;
  late final UpdateController updates;

  /// 正在放的 B 站视频；离开视频页也接着放，由底部播放条接管。
  late final videoHub =
      (widget.createVideoHub?.call(controller) ?? VideoHub(music: controller))
        ..openPlayer = openPlayer
        ..closePlayer = closePlayer;

  /// 自动检查发现新版本时视频正处于全屏，等退出全屏再弹窗。
  ReleaseInfo? pendingUpdate;
  final contentNavigator = GlobalKey<NavigatorState>();
  final toasts = ActionToastObserver();
  final searchFocus = FocusNode();
  int _socialUnread = 0;
  Route<void>? playerRoute;

  Destination destination = const Destination(Section.home);
  bool queueOpen = false;
  bool importing = false;

  PlayerController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    videoFullscreen.addListener(videoFullscreenChanged);
    catalog = controller.onlineSource is NativeMusicCatalog
        ? controller.onlineSource as NativeMusicCatalog
        : NativeMusicCatalog();
    onlineSearch = online.SearchController(catalog);
    catalog.subscriptions?.addListener(subscriptionChanged);
    site = SiteController(accounts: catalog.accounts, player: controller);
    listening = ListenReporter(
      engine: controller.engine,
      signedIn: () => catalog.accounts.siteToken.isNotEmpty,
      send: CloudFilesClient(token: () => catalog.accounts.siteToken).listen,
    );
    social = SocialController(
      accounts: catalog.accounts,
      client: site.client,
      player: controller,
      onSnack: snack,
      onNotify: (title, body, uri) =>
          unawaited(integration.notify(title, body, uri)),
    );
    controller.onFavoriteChanged = social.recordFavorite;
    cloudSync = CloudSyncController(
      site: site,
      player: controller,
      store: PreferencesSyncStore(SharedPreferencesAsync()),
      verifier: catalogVerifier(catalog),
    );
    unawaited(cloudSync.start());
    integration = DesktopIntegration(
      controller,
      settingsLoader: () async =>
          PreferencesDesktopStore(SharedPreferencesAsync()),
    );
    integration.onUri = (uri) => widget.deepLinks?.open(uri);
    integration.connectVideo(videoHub, () => videoHub.remote);
    unawaited(integration.initialize());
    controller.engine.onNotice = snack;
    controller.onSleep = () => unawaited(videoHub.session?.pause());
    updates = UpdateController(
      store: PreferencesUpdateStore(SharedPreferencesAsync()),
    );
    updates.task.onReady = offerUpdate;
    unawaited(updates.load());
    if (widget.checkForUpdates) updates.scheduleAutoCheck(offerUpdate);
    widget.language.addListener(languageChanged);
    actions = LibraryActions(
      player: controller,
      onComments: openComments,
      onShare: openShareTrack,
      onDownload: controller.downloads == null
          ? null
          : (song) => unawaited(downloadSong(song)),
    );
    site.addListener(siteChanged);
    social.addListener(socialChanged);
    widget.deepLinks?.addListener(deepLinkChanged);
    widget.deepLinks?.onShow = () => unawaited(integration.showWindow());
    if (site.user != null) social.start('${site.user!['id']}');
    WidgetsBinding.instance.addPostFrameCallback((_) => deepLinkChanged());
  }

  void siteChanged() {
    if (site.user != null) {
      social.start('${site.user!['id']}');
      // A chat/user deep link received before login stays pending; retry it
      // once the account becomes available.
      WidgetsBinding.instance.addPostFrameCallback((_) => deepLinkChanged());
    } else {
      social.stop();
    }
    if (mounted) setState(() {});
  }

  /// 外壳只显示未读数，别的变化社区页面自己会刷新。
  void socialChanged() {
    if (!mounted || social.unread == _socialUnread) return;
    setState(() => _socialUnread = social.unread);
  }

  void openChat(String userId) {
    navigate(const Destination(Section.social));
    unawaited(social.openChat(userId));
  }

  void openProfile(String userId) =>
      unawaited(showSocialProfile(context, social, userId, onChat: openChat));

  void publishPlaylist(LocalPlaylist playlist) {
    if (site.user == null) {
      showActionToast(
        context,
        tr('登录后才能公开歌单。'),
        label: tr('登录'),
        onPressed: (_) => navigate(const Destination(Section.settings)),
      );
      return;
    }
    unawaited(showPublishPlaylistDialog(context, social: social, playlist: playlist));
  }

  void deepLinkChanged() {
    final link = widget.deepLinks?.link;
    if (link == null) return;
    // 点的链接可能是用浏览器打开的，窗口还在后面或者收在托盘里
    unawaited(integration.showWindow());
    if (link.shareToken != null) {
      unawaited(social.openShareToken(link.shareToken!));
      widget.deepLinks?.consume();
      return;
    }
    if (link.cloudToken != null) {
      widget.deepLinks?.consume();
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CloudFilesPage(
            accounts: catalog.accounts,
            social: social,
            player: controller,
            sharedToken: link.cloudToken,
          ),
        ),
      );
      return;
    }
    void openSocial() {
      navigate(const Destination(Section.social));
    }

    openSocial();
    if (link.chatPeer != null) {
      if (site.user != null) {
        unawaited(social.openChat(link.chatPeer!));
        widget.deepLinks?.consume();
      }
    } else if (link.userId != null) {
      if (site.user != null) {
        openProfile(link.userId!);
        widget.deepLinks?.consume();
      }
    } else {
      widget.deepLinks?.consume();
    }
  }

  Future<void> openShareTrack(Track track) async {
    if (track.online == null) {
      snack(tr('本地文件不能生成分享链接。'));
      return;
    }
    final isCurrent = controller.current?.path == track.path;
    final lyric = isCurrent && controller.lyricIndex >= 0 &&
            controller.lyricIndex < controller.lyrics.length
        ? controller.lyrics[controller.lyricIndex].text
        : '';
    await showSongShareDialog(
      context,
      social: social,
      track: track,
      isCurrent: isCurrent,
      lyric: lyric,
      position: controller.position,
      duration: controller.duration,
    );
  }

  void videoFullscreenChanged() {
    if (mounted) setState(() {});
    final pending = pendingUpdate;
    if (pending != null && !videoFullscreen.value) {
      pendingUpdate = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => offerUpdate(pending));
    }
  }

  /// 自动检查发现新版本，或后台下载好了：弹出更新提示（全屏看视频时先不打扰）。
  void offerUpdate(ReleaseInfo release) {
    if (!mounted) return;
    if (videoFullscreen.value) {
      pendingUpdate = release;
      return;
    }
    unawaited(showUpdateDialog(context, controller: updates, release: release));
  }

  @override
  void dispose() {
    videoFullscreen.removeListener(videoFullscreenChanged);
    widget.language.removeListener(languageChanged);
    widget.deepLinks?.removeListener(deepLinkChanged);
    widget.deepLinks?.onShow = null;
    controller.engine.onNotice = null;
    controller.onSleep = null;
    searchFocus.dispose();
    listening.dispose();
    site.removeListener(siteChanged);
    social.removeListener(socialChanged);
    social.dispose();
    unawaited(dynamicLyrics.dispose());
    videoHub.dispose();
    integration.dispose();
    updates.dispose();
    catalog.subscriptions?.removeListener(subscriptionChanged);
    onlineSearch.dispose();
    cloudSync.dispose();
    site.dispose();
    super.dispose();
  }

  void languageChanged() => unawaited(integration.refreshTrayLabels());

  void subscriptionChanged() {
    final selected = onlineSearch.pluginSource;
    if (selected != null &&
        !catalog.subscriptions!.sources.any(
          (source) => source.id == selected.id,
        )) {
      onlineSearch.selectProvider(MusicProvider.netease);
    }
  }

  void navigate(Destination next) {
    if (next == destination) {
      contentNavigator.currentState?.popUntil((route) => route.isFirst);
      return;
    }
    setState(() => destination = next);
  }

  void focusSearch() {
    navigate(const Destination(Section.discover));
    // 页面还没建好也不要紧，输入框一挂上就会拿到焦点
    searchFocus.requestFocus();
  }

  void snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void pushContent(Widget page) => contentNavigator.currentState?.push(
    MaterialPageRoute<void>(builder: (_) => page),
  );

  void openComments(OnlineSong song) => pushContent(
    CommentsPage(
      repository: CommentsRepository(
        catalog,
        onSiteComment: (song, id) =>
            social.recordComment(Track.fromOnline(song), id),
      ),
      song: song,
      onOpenProfile: openProfile,
    ),
  );

  Future<void> importMusic() async {
    if (importing) return;
    setState(() => importing = true);
    try {
      final files = await openFiles(
        acceptedTypeGroups: [
          XTypeGroup(label: tr('音乐文件'), extensions: PlayerController.extensions),
        ],
      );
      if (!mounted) return;
      await controller.importFiles(files.map((file) => file.path).toList());
      if (mounted && files.isNotEmpty) {
        navigate(const Destination(Section.all));
        snack(tr('已导入 {count} 个文件', {'count': files.length}));
      }
    } catch (_) {
      snack(tr('文件选择未完成，请重试。'));
    } finally {
      if (mounted) setState(() => importing = false);
    }
  }

  Future<void> downloadSong(OnlineSong song) async {
    final downloads = controller.downloads;
    if (downloads == null) return;
    try {
      final session = AccountMusicRepository(catalog).sessionKey;
      final siteToken = catalog.accounts.siteToken;
      void checkSession() {
        if (session != AccountMusicRepository(catalog).sessionKey ||
            siteToken != catalog.accounts.siteToken) {
          throw       MusicSearchException(tr('账号已切换，请重新选择歌曲并检查音质。'));
        }
      }

      final quality = await showDialog<String>(
        context: context,
        builder: (context) => DownloadQualityDialog(
          load: (accept) => catalog.downloadable(song, accept: accept),
          requiresConfirmation: song.provider.gateway != null,
        ),
      );
      if (!mounted || quality == null) return;
      checkSession();
      final directory =
          AppearanceScope.maybeOf(context)?.downloadDirectory ??
          await getDirectoryPath(confirmButtonText: tr('下载到此文件夹'));
      if (!mounted || directory == null) return;
      checkSession();
      await downloads.enqueue(song, directory, quality);
      snack(downloads.error ?? tr('已加入下载队列'));
    } on MusicSearchException catch (failure) {
      snack(failure.message);
    } catch (_) {
      snack(tr('无法创建下载任务，请检查目录权限。'));
    }
  }

  Future<void> createPlaylist() async {
    final input = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title:       Text(tr('新建歌单')),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: input,
            autofocus: true,
            maxLength: 80,
            decoration:       InputDecoration(hintText: tr('歌单名称')),
            onSubmitted: (value) {
              if (value.trim().isNotEmpty) Navigator.pop(context, value);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child:       Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () {
              if (input.text.trim().isNotEmpty) {
                Navigator.pop(context, input.text);
              }
            },
            child:       Text(tr('创建')),
          ),
        ],
      ),
    );
    if (result != null) {
      final id = controller.createPlaylist(result);
      if (id != null) navigate(Destination(Section.playlist, id));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
  }

  void closePlayer() {
    final route = playerRoute;
    if (route == null || !route.isActive) return;
    route.isCurrent ? route.navigator?.pop() : route.navigator?.removeRoute(route);
  }

  void openPlayer() {
    if (controller.current == null) return;
    final reduceMotion =
        AppearanceScope.maybeOf(context)?.performanceUiEnabled ?? false;
    unawaited(
      Navigator.of(context).push(
        playerRoute = PageRouteBuilder<void>(
          transitionDuration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 350),
          reverseTransitionDuration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 250),
          pageBuilder: (_, _, _) => FullPlayer(
            controller: controller,
            onShare: openShareTrack,
            onDynamicLyrics: openDynamicLyrics,
            dynamicLyricsUri: dynamicLyrics.start,
            onComments: (song) {
              Navigator.of(context).popUntil((route) => route.isFirst);
              openComments(song);
            },
            onDownload: controller.downloads == null
                ? null
                : (song) => unawaited(downloadSong(song)),
            onWatchVideo: watchVideo,
          ),
          transitionsBuilder: reduceMotion
              ? (_, _, _, child) => child
              : (_, animation, _, child) {
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                    reverseCurve: Curves.easeInCubic,
                  );
                  return FadeTransition(
                    opacity: curved,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.06),
                        end: Offset.zero,
                      ).animate(curved),
                      child: child,
                    ),
                  );
                },
        ),
      ),
    );
  }

  /// 点了底部播放条里的视频：像点歌曲一样打开播放器，声音接着放。
  Future<void> openVideoAsMusic() async {
    if (!await videoHub.continueAsMusic() && mounted && controller.error != null) snack(controller.error!);
  }

  /// 播放器里的「看视频」。
  void watchVideo(OnlineSong song) {
    final navigator = contentNavigator.currentState;
    if (navigator == null) return;
    final (:bvid, :page) = parseBiliMediaId(song.id);
    final position = controller.position;
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(
      videoHub.watchFrom(
        navigator,
        BiliVideo(
          bvid: bvid,
          aid: 0,
          title: song.title,
          cover: song.artwork,
          upName: song.artist,
        ),
        page: page,
        start: position,
      ),
    );
  }

  Future<void> openDynamicLyrics() async {
    try {
      final appearance = AppearanceScope.maybeOf(context);
      final base = await dynamicLyrics.start();
      final uri = lyricsUriWithQuality(
        base,
        appearance?.lyricsQuery ?? const {},
      );
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError(tr('无法打开浏览器'));
      }
    } catch (_) {
      snack(tr('无法打开浏览器，普通歌词仍可使用。'));
    }
  }

  Widget searchPage() => OnlineSearchPage(
    controller: onlineSearch,
    focusNode: searchFocus,
    subscriptions: catalog.subscriptions,
    onSubscriptions: catalog.subscriptions == null
        ? null
        : () => pushContent(
            PluginSubscriptionsPage(subscriptions: catalog.subscriptions!),
          ),
    onEnqueue: (song) => controller.enqueue(Track.fromOnline(song)),
    onFavorite: (song) => controller.toggleFavorite(Track.fromOnline(song)),
    isFavorite: (song) => controller.favorites.contains(song.key),
    actionsFor: (context, song) =>
        actions.actionsFor(context, Track.fromOnline(song)),
    isPlaying: (song) => controller.current?.path == song.key,
    onBrowse: () => pushContent(
      CatalogBrowsePage(
        repository: CatalogBrowseRepository(catalog),
        player: controller,
        onComments: openComments,
        onDownload: controller.downloads == null
            ? null
            : (song) => unawaited(downloadSong(song)),
      ),
    ),
    onAccountLibrary: () => navigate(const Destination(Section.platform)),
    onVideos: () => pushContent(
      MusicVideosPage(
        catalog: catalog,
        provider: onlineSearch.provider,
        volume: controller.volume,
        onRemote: videoHub.controlMv,
        onOpenBili: (context, video) => videoHub.openVideo(
          context,
          BiliVideo(
            bvid: video.id,
            aid: 0,
            title: video.title,
            cover: video.artwork,
            upName: video.artist,
          ),
        ),
        pauseMusic: () async {
          await controller.pause();
          await videoHub.session?.pause();
        },
      ),
    ),
    onPlay: (songs, index) =>
        unawaited(controller.play(songs.map(Track.fromOnline).toList(), index)),
  );

  Widget rootPage() => switch (destination.section) {
    Section.home => HomePage(
      player: controller,
      onOpenPlayer: openPlayer,
      onOpenPlaylist: (id) => navigate(Destination(Section.playlist, id)),
      onCreatePlaylist: createPlaylist,
      onDiscover: () => navigate(const Destination(Section.discover)),
      onImport: importMusic,
      onFavorites: () => navigate(const Destination(Section.favorites)),
      onRecent: () => navigate(const Destination(Section.recent)),
    ),
    Section.discover => searchPage(),
    Section.video => VideoPage(
      hub: videoHub,
      accounts: catalog.accounts,
    ),
    Section.social => SocialPage(
      site: site,
      social: social,
      player: controller,
      onLogin: () => navigate(const Destination(Section.settings)),
      onOpenShare: (track) => unawaited(openShareTrack(track)),
    ),
    Section.library => LibraryOverviewPage(
      player: controller,
      onSelect: (next) => pushContent(collectionPage(next)),
      onCreatePlaylist: createPlaylist,
      showDownloads: controller.downloads != null,
    ),
    Section.settings => SettingsPage(
      player: controller,
      catalog: catalog,
      site: site,
      cloudSync: cloudSync,
      integration: integration,
      language: widget.language,
      social: social,
      updates: updates,
    ),
    _ => collectionPage(destination),
  };

  Widget collectionPage(Destination target) => switch (target.section) {
    Section.favorites => TrackCollectionPage(
      kind: CollectionKind.favorites,
      actions: actions,
    ),
    Section.recent => TrackCollectionPage(
      kind: CollectionKind.recent,
      actions: actions,
    ),
    Section.playlist => ListenableBuilder(
      key: ValueKey('playlist-${target.playlistId}'),
      listenable: social.playlists,
      builder: (context, _) => TrackCollectionPage(
        kind: CollectionKind.playlist,
        playlistId: target.playlistId,
        actions: actions,
        onPlaylistDeleted: () => navigate(const Destination(Section.home)),
        onPublish: publishPlaylist,
        published: social.playlists.published?.containsKey(target.playlistId) ?? false,
      ),
    ),
    Section.downloads when controller.downloads != null => DownloadsPage(
      controller: controller.downloads!,
      videos: videoHub.downloads,
      onImport: (task) => controller.importDownload(task),
      onPlay: (task) => controller.importDownload(task, play: true),
    ),
    Section.platform => AccountMusicPage(
      repository: AccountMusicRepository(catalog),
      player: controller,
      onComments: openComments,
      onDownload: controller.downloads == null
          ? null
          : (song) => unawaited(downloadSong(song)),
    ),
    _ => TrackCollectionPage(
      kind: CollectionKind.local,
      actions: actions,
      importing: importing,
      onImport: importMusic,
    ),
  };

  @override
  Widget build(BuildContext context) => FestivalHost(
    player: controller,
    social: social,
    accounts: catalog.accounts,
    videoHub: videoHub,
    navigator: contentNavigator,
    onLogin: () => navigate(const Destination(Section.settings)),
    onOpenProfile: openProfile,
    child: _shell(),
  );

  Widget _shell() => PlaybackShortcuts(
    onToggle: () => videoHub.remote?.toggle() ?? controller.toggle(),
    onNext: () => videoHub.remote?.next() ?? controller.next(),
    onPrevious: () => videoHub.remote?.previous() ?? controller.previous(),
    others: {
      const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
          unawaited(importMusic()),
      const SingleActivator(LogicalKeyboardKey.keyF, control: true):
          focusSearch,
    },
    child: Focus(
      autofocus: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final compact = width < 720;
          final collapsed = width < 1100;
          final sideQueue = queueOpen && width >= 1100;
          final palette = NekoPalette.of(context);
          final content = _ContentPanel(
            navigatorKey: contentNavigator,
            toasts: toasts,
            destination: destination,
            page: rootPage(),
            player: controller,
          );
          if (videoFullscreen.value) {
            // 视频全屏：只画内容区。内容区的 Navigator 带 GlobalKey，换位置时
            // 播放页不会被重建，视频接着播。
            return ColoredBox(color: Colors.black, child: content);
          }
          final musicBar = PlayerBar(
            controller: controller,
            onOpenPlayer: openPlayer,
            onShare: openShareTrack,
            integration: integration,
            queueOpen: queueOpen,
            onToggleQueue: () {
              if (width >= 1100) {
                setState(() => queueOpen = !queueOpen);
              } else {
                unawaited(
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    constraints: const BoxConstraints(maxWidth: 560),
                    builder: (context) => SizedBox(
                      height: MediaQuery.sizeOf(context).height * 0.75,
                      child: QueuePanel(actions: actions),
                    ),
                  ),
                );
              }
            },
          );
          // 谁最后开始放，底部就显示谁
          final bar = ListenableBuilder(
            listenable: videoHub,
            builder: (context, _) => videoHub.showVideo
                ? VideoBar(
                    hub: videoHub,
                    onOpenPlayer: () => unawaited(openVideoAsMusic()),
                    onOpen: () {
                      final navigator = contentNavigator.currentState;
                      if (navigator != null) videoHub.showPage(navigator);
                    },
                  )
                : musicBar,
          );
          if (compact) {
            return Scaffold(
              backgroundColor: palette.canvas,
              body: SafeArea(
                child: Column(
                  children: [
                    Expanded(child: _Panel(margin: false, child: content)),
                    bar,
                  ],
                ),
              ),
              bottomNavigationBar: NavigationBar(
                selectedIndex: switch (destination.section) {
                  Section.home => 0,
                  Section.discover => 1,
                  Section.video => 2,
                  Section.social => 3,
                  Section.settings => 5,
                  _ => 4,
                },
                onDestinationSelected: (index) => navigate(
                  Destination(
                    [
                      Section.home,
                      Section.discover,
                      Section.video,
                      Section.social,
                      Section.library,
                      Section.settings,
                    ][index],
                  ),
                ),
                destinations: [
                  for (final section in [
                    Section.home,
                    Section.discover,
                    Section.video,
                    Section.social,
                    Section.library,
                    Section.settings,
                  ])
                    NavigationDestination(
                      icon: Badge(
                        isLabelVisible: section == Section.social && social.unread > 0,
                        label: Text('${social.unread}'),
                        child: Icon(section.icon),
                      ),
                      selectedIcon: Badge(
                        isLabelVisible: section == Section.social && social.unread > 0,
                        label: Text('${social.unread}'),
                        child: Icon(section.selectedIcon),
                      ),
                      label: section.label,
                    ),
                ],
              ),
            );
          }
          return Scaffold(
            backgroundColor: palette.canvas,
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        NekoSpace.sm,
                        NekoSpace.sm,
                        NekoSpace.sm,
                        0,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: collapsed ? 72 : 248,
                            child: _Panel(
                              child: Sidebar(
                                player: controller,
                                selected: destination,
                                onSelect: navigate,
                                onCreatePlaylist: createPlaylist,
                                collapsed: collapsed,
                                showDownloads: controller.downloads != null,
                                showPlatform: true,
                                socialUnread: social.unread,
                                accountLabel: site.user == null
                                    ? null
                                    : '${site.user!['nickname'] ?? site.user!['username'] ?? ''}',
                              ),
                            ),
                          ),
                          const SizedBox(width: NekoSpace.sm),
                          Expanded(child: _Panel(child: content)),
                          if (sideQueue) ...[
                            const SizedBox(width: NekoSpace.sm),
                            SizedBox(
                              width: 340,
                              child: _Panel(
                                child: QueuePanel(
                                  actions: actions,
                                  onClose: () =>
                                      setState(() => queueOpen = false),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  bar,
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.margin = true});
  final Widget child;
  final bool margin;

  @override
  Widget build(BuildContext context) => Material(
    color: NekoPalette.of(context).panel,
    borderRadius: margin ? BorderRadius.circular(NekoRadius.panel) : null,
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class _ContentPanel extends StatelessWidget {
  const _ContentPanel({
    required this.navigatorKey,
    required this.toasts,
    required this.destination,
    required this.page,
    required this.player,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final NavigatorObserver toasts;
  final Destination destination;
  final Widget page;
  final PlayerController player;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      PlaybackErrorNotice(player: player),
      Expanded(
        child: HeroControllerScope.none(
          child: Navigator(
            key: navigatorKey,
            observers: [toasts],
            pages: [
              MaterialPage<void>(key: ValueKey(destination), child: page),
            ],
            onDidRemovePage: (_) {},
          ),
        ),
      ),
    ],
  );
}

/// The library tab on narrow windows, where the sidebar is not shown.
class LibraryOverviewPage extends StatelessWidget {
  const LibraryOverviewPage({
    super.key,
    required this.player,
    required this.onSelect,
    required this.onCreatePlaylist,
    this.showDownloads = false,
  });

  final PlayerController player;
  final ValueChanged<Destination> onSelect;
  final VoidCallback onCreatePlaylist;
  final bool showDownloads;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) => ListView(
      padding: const EdgeInsets.all(NekoSpace.lg),
      children: [
        Text(tr('音乐库'), style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: NekoSpace.lg),
        SettingsSection(
          children: [
            for (final (section, count) in [
              (Section.favorites, '${player.favorites.length}'),
              (Section.recent, null),
              (Section.all, '${player.tracks.length}'),
              if (showDownloads) (Section.downloads, null),
              (Section.platform, null),
            ])
              SettingsTile(
                icon: section.icon,
                title: section.label,
                value: count,
                onTap: () => onSelect(Destination(section)),
              ),
          ],
        ),
        SettingsSection(
          title: tr('歌单'),
          children: [
            for (final playlist in player.playlists)
              SettingsTile(
                icon: Icons.queue_music_rounded,
                title: playlist.name,
                value: tr('{count} 首', {'count': playlist.paths.length}),
                onTap: () =>
                    onSelect(Destination(Section.playlist, playlist.id)),
              ),
            SettingsTile(
              icon: Icons.add_rounded,
              title: tr('新建歌单'),
              onTap: onCreatePlaylist,
            ),
          ],
        ),
      ],
    ),
  );
}
