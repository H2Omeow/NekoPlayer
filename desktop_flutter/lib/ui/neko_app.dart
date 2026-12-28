import '../cloud/cloud_files_client.dart';
import '../cloud/cloud_transfers.dart';
import '../cloud/listen_reporter.dart';
import '../i18n/tr.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../appearance_controller.dart';
import '../asr/asr_models.dart';
import '../asr/lyric_maker.dart';
import '../data/account_music_repository.dart';
import '../data/catalog_browse_repository.dart';
import '../data/comments_repository.dart';
import '../data/generated_lyrics.dart';
import '../data/library_store.dart';
import '../data/native_music_catalog.dart';
import '../data/preferences_file.dart';
import '../desktop_integration.dart';
import '../deep_links.dart';
import '../diagnostics/crash_log.dart';
import '../domain/library.dart';
import '../domain/lyric_source.dart' show LyricChoice;
import '../domain/online_music.dart';
import '../dynamic_lyrics.dart';
import '../extensions/app_extension.dart';
import '../extensions/extension_catalog.dart';
import '../i18n/app_language.dart';
import '../performance_profile.dart';
import '../local/local_library.dart';
import '../player_controller.dart';
import '../search_controller.dart' as online;
import '../site_controller.dart';
import '../social_controller.dart';
import '../recognize/recognize_controller.dart';
import '../recognize/song_recognizer.dart';
import '../spectrum/spectrum_feed.dart';
import '../stats/stats_center.dart';
import '../stats/stats_data.dart' show StatKind;
import '../storage/storage_book.dart';
import '../storage/storage_controller.dart';
import '../storage/storage_shelves.dart';
import '../sync/account_verifier.dart';
import '../sync/cloud_sync_controller.dart';
import '../sync/sync_state_store.dart';
import '../update/update_checker.dart';
import '../update/update_controller.dart';
import '../wallpaper/video_wallpaper.dart';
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
import 'video/live/live_bar.dart';
import 'video/video_bar.dart';
import '../video/bili_client.dart';
import '../video/bili_music.dart';
import 'video/video_hub.dart';
import 'video/video_music_actions.dart';
import 'video/video_page.dart';
import 'cloud_files_page.dart';
import 'cloud_sync_page.dart';
import 'lyric_request.dart';
import 'neko_theme.dart';
import 'now_playing/now_playing_page.dart';
import 'player_background.dart';
import 'online_search_page.dart';
import 'playback_error.dart';
import 'local/local_media_actions.dart';
import 'local/local_media_dialogs.dart';
import 'local/local_media_page.dart';
import 'plugin_subscriptions_page.dart';
import 'recognize_page.dart';
import 'settings/hotfix_prompts.dart';
import 'settings/settings_page.dart';
import 'settings/update_dialog.dart';
import 'shell/destinations.dart';
import 'shell/player_bar.dart';
import 'shell/queue_panel.dart';
import 'shell/sidebar.dart';
import 'social/publish_playlist_dialog.dart';
import 'social/social_page.dart';
import 'social/social_notices.dart';
import 'social/social_profile.dart';
import 'social/social_report.dart';
import 'social/song_share_dialog.dart';
import 'stats/stats_page.dart';
import 'toast.dart';
import 'video/simple_video_page.dart';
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
      await StatsCenter.current?.finish().timeout(const Duration(seconds: 1), onTimeout: () {});
      await PreferencesFile.flush().timeout(const Duration(seconds: 2), onTimeout: () {});
      return AppExitResponse.exit;
    },
  );

  @override
  void initState() {
    super.initState();
    final source = widget.controller.onlineSource;
    if (source is NativeMusicCatalog) appearance.wallpapers.connect(source.accounts);
    unawaited(appearance.initialize());
  }

  /// 横竖两张壁纸按窗口的形状选。
  Size? _window;
  void _resized(Size size) {
    if (size == _window) return;
    _window = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) appearance.wallpapers.reshape(size.width, size.height);
    });
  }

  static bool _covered() => playerCoversWindow.value || videoFullscreen.value;

  /// 壁纸。是视频时，[AppearanceController.wallpaper] 只是它静止的那一帧。
  Widget _wallpaper(BuildContext context) {
    final overlay = Theme.of(context).colorScheme.surfaceContainerLowest.withValues(alpha: appearance.mask);
    // 预先算好的模糊图，不再每帧实时模糊（见 BlurredImage）
    Widget still({required bool blur}) => BlurredImage(
      image: ResizeImage(FileImage(File(appearance.wallpaper!)), width: 1920),
      sigma: blur ? appearance.effectiveBlur(appearance.blur, MediaQuery.devicePixelRatioOf(context)) : 0,
      overlay: overlay,
      fallback: ColoredBox(color: Theme.of(context).colorScheme.surface),
    );
    final video = appearance.wallpaperVideo;
    if (video == null) return still(blur: true);
    final library = appearance.wallpapers;
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        // 用户自己打开了性能模式，就是要省
        if (!library.video.play || appearance.performanceMode == PerformanceMode.on) return still(blur: true);
        return VideoWallpaper(
          path: video,
          width: library.showing?.width ?? 0,
          height: library.showing?.height ?? 0,
          options: library.video,
          covers: _covers,
          covered: _covered,
          // 视频不做模糊，暂停时也不模糊，免得来回变
          still: still(blur: false),
          overlay: overlay,
        );
      },
    );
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
        builder: (context, child) {
          _resized(MediaQuery.sizeOf(context));
          return AppearanceScope(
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
                        visible: !_covered(),
                        child: wallpaper!,
                      ),
                      child: _wallpaper(context),
                    ),
                  child ?? const SizedBox(),
                ],
              ),
            ),
          );
        },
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
    this.localLibrary,
  }) : language = language ?? AppLanguage();

  final PlayerController controller;
  final DeepLinkRouter? deepLinks;
  final AppLanguage language;

  /// 启动后是否在后台自动检查更新（还要看设置里的开关）。只有正式启动的应用打开，
  /// 界面测试里构造的外壳不会联网。
  final bool checkForUpdates;

  /// B 站视频用哪套接口和播放器；测试里换成假的，不联网。
  final VideoHub Function(PlayerController music)? createVideoHub;

  /// 这台电脑上的音乐和视频；测试里换成放好内容的。
  final LocalLibrary? localLibrary;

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
  late final StorageController storage;
  late final StorageWatch storageWatch;
  LyricMaker? lyricMaker;
  AsrModels? asr;
  late final localLibrary = widget.localLibrary ?? LocalLibrary(store: LocalLibraryFile());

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
      onOpenComments: openComments,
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
    if (context.getInheritedWidgetOfExactType<AppearanceScope>()?.notifier case final appearance?) {
      integration.connectFont(appearance, () => appearance.fontFamily);
    }
    videoHub.addListener(watchingChanged);
    unawaited(integration.initialize());
    controller.engine.onNotice = snack;
    controller.onSleep = () => unawaited(videoHub.pause());
    updates = UpdateController(
      store: PreferencesUpdateStore(SharedPreferencesAsync()),
    );
    SpectrumFeed.storedFile = _storedSong;
    if (controller.generatedLyrics case final store?) _openLyricMaker(store);
    if (widget.checkForUpdates) unawaited(StatsCenter.open(controller));
    updates.task.onReady = offerUpdate;
    unawaited(updates.load());
    if (widget.checkForUpdates) {
      final hotfix = HotfixPrompts(
        context: () => mounted ? context : null,
        updates: updates,
        offer: offerUpdate,
        busy: () => videoFullscreen.value,
      );
      unawaited(hotfix.start());
      updates.scheduleAutoCheck((release) => unawaited(hotfix.found(release)));
    }
    _watchStorage();
    widget.language.addListener(languageChanged);
    actions = LibraryActions(
      player: controller,
      onComments: openComments,
      onShare: openShareTrack,
      onDownload: controller.downloads == null
          ? null
          : (song) => unawaited(downloadSong(song)),
      local: LocalMediaActions(
        library: localLibrary,
        onWatch: (track, {start = Duration.zero}) => unawaited(watchLocal(track, start: start)),
        onListen: (track) => unawaited(controller.play([track], 0)),
        onSend: (tracks) => unawaited(sendToCloud(tracks)),
        onFetch: (tracks) => unawaited(fetchFromCloud(tracks)),
        onFindMissing: (tracks) => unawaited(findMissing(tracks)),
      ),
    );
    controller.onCloudApplied = remindMissing;
    unawaited(localLibrary.connect(controller).then((_) => remindMissing()));
    site.addListener(siteChanged);
    social.addListener(socialChanged);
    widget.deepLinks?.addListener(deepLinkChanged);
    widget.deepLinks?.onShow = () => unawaited(integration.showWindow());
    if (site.user != null) social.start('${site.user!['id']}');
    WidgetsBinding.instance.addPostFrameCallback((_) => deepLinkChanged());
  }

  /// 正在看视频时，视频壁纸要停下。
  void watchingChanged() =>
      watchingVideo.value = (videoHub.session?.playing ?? false) || (videoHub.remote?.playing ?? false);

  /// 频谱要读的文件：存着的什么音质都行。正在缓存的先等一会儿，免得又从网上取一遍。
  Future<Uri?> _storedSong(OnlineSong song) async {
    final cache = catalog.cache;
    for (var tries = 0; cache != null && cache.enabled && cache.busy && tries < 40; tries++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return (await cache?.find(song, '', any: true))?.uri;
  }

  void _openLyricMaker(GeneratedLyrics store) {
    AppExtension open(ExtensionSpec? spec) => AppExtension(
      spec: spec,
      root: () async => Directory('${(await getApplicationSupportDirectory()).path}/extensions'),
      sources: () => updates.preferences.sources,
    );
    final models = asr = AsrModels({
      AsrModel.sense: open(asrExtension()),
      for (final MapEntry(:key, :value) in asrMoreModels().entries) key: open(value),
    });
    unawaited(models.load());
    final maker = lyricMaker = LyricMaker.instance = LyricMaker(
      extension: models.base,
      models: models,
      store: store,
      sound: _soundOf,
      saved: catalog.savedLyrics,
    );
    maker.made.listen((made) {
      if (made.outcome == LyricOutcome.done) {
        if (made.job.choose) controller.lyricFixes.setChoice(made.job.key, LyricChoice.generated);
        unawaited(controller.refreshLyrics(made.job.key));
      }
      snack(lyricsMadeMessage(made));
    });
  }

  /// 生成歌词要听的声音：本机有就用本机的，没有就取音质最低的，省流量。
  Future<ResolvedAudio> _soundOf(Track track) async {
    final song = track.online;
    if (song == null) {
      final path = await controller.findFile(track);
      if (path == null) throw const FileSystemException('missing');
      return ResolvedAudio(Uri.file(path), '');
    }
    if (await _storedSong(song) case final stored?) return ResolvedAudio(stored, '');
    try {
      return await catalog.resolveDownload(song, 'standard');
    } catch (_) {
      return catalog.resolve(song);
    }
  }

  void _watchStorage() {
    final appearance = context.getInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
    final cloud = CloudTransfers.of(catalog.accounts);
    final book = StorageBook(PreferencesStorageStore(SharedPreferencesAsync()));
    storage = StorageController(
      book: book,
      cache: catalog.cache,
      shelves: [
        if (catalog.cache case final cache?) MusicShelf(cache: cache, player: controller),
        if (appearance != null) WallpaperShelf(appearance.wallpapers.cache),
        DownloadShelf(book: book, player: controller, videos: videoHub.downloads, cloud: cloud),
        OtherShelf(
          cacheDirectory: getApplicationCacheDirectory,
          logs: CrashLog.current,
          updates: updates,
          cache: catalog.cache,
        ),
        AccountShelf(accounts: catalog.accounts, site: site, bili: BiliSession.instance),
        AppShelf(dataDirectory: getApplicationSupportDirectory, logs: CrashLog.current),
      ],
    );
    storageWatch = StorageWatch(
      storage: storage,
      player: controller,
      cache: catalog.cache,
      wallpapers: appearance?.wallpapers.cache,
      videos: videoHub.downloads,
      cloud: cloud,
      // 只有正式启动的应用才自动清理，界面测试里构造的外壳不动文件
      tidies: widget.checkForUpdates,
    );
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
    if (!mounted || social.badge == _socialUnread) return;
    setState(() => _socialUnread = social.badge);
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
      if (link.notices && site.user != null) {
        unawaited(showSocialNotices(context, social, onChat: openChat));
      }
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
    controller.onCloudApplied = null;
    localLibrary.dispose();
    searchFocus.dispose();
    listening.dispose();
    site.removeListener(siteChanged);
    social.removeListener(socialChanged);
    social.dispose();
    unawaited(dynamicLyrics.dispose());
    videoHub.removeListener(watchingChanged);
    watchingVideo.value = false;
    storageWatch.dispose();
    storage.dispose();
    videoHub.dispose();
    integration.dispose();
    lyricMaker?.dispose();
    asr?.dispose();
    updates.dispose();
    catalog.subscriptions?.removeListener(subscriptionChanged);
    onlineSearch.dispose();
    _recognize?.dispose();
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

  void openLogin() => pushContent(CloudSyncPage(controller: cloudSync, site: site, social: social));

  void openComments(OnlineSong song) => pushContent(
    CommentsPage(
      repository: CommentsRepository(
        catalog,
        onSiteComment: (song, id) =>
            social.recordComment(Track.fromOnline(song), id),
      ),
      song: song,
      onOpenProfile: openProfile,
      onReport: (id) => unawaited(showReportDialog(context, social, 'c$id')),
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

  // ---- 本地媒体 ----

  Future<void> scanFolder() async {
    final String? folder;
    try {
      folder = await getDirectoryPath(confirmButtonText: tr('扫描这个文件夹'));
    } catch (_) {
      snack(tr('文件夹选择未完成，请重试。'));
      return;
    }
    if (folder != null && mounted) await _scan(() => localLibrary.addFolder(folder!));
  }

  Future<void> scanDisk() => _scan(localLibrary.addWholeDisk);
  Future<void> rescan() => _scan(localLibrary.scan);

  Future<void> _scan(Future<ScanResult?> Function() start) async {
    navigate(const Destination(Section.local));
    final result = await start();
    if (result == null || !mounted) return;
    snack(
      [
        result.added == 0 && result.removed == 0
            ? tr('扫描完成，没有变化')
            : tr('扫描完成：新增 {added} 个，移除 {removed} 个', {'added': result.added, 'removed': result.removed}),
        if (result.matched > 0) tr('找回了歌单里的 {count} 首', {'count': result.matched}),
        if (result.unreadable.isNotEmpty) tr('打不开 {path}', {'path': result.unreadable.join('、')}),
      ].join(tr('，')),
    );
  }

  /// 用上云端的歌单以后，有没找到文件的本地歌曲就问一次要不要扫描。
  void remindMissing() {
    // 全屏看视频时不打扰，下次再问
    if (!mounted || videoFullscreen.value || localLibrary.scanning) return;
    final fresh = localLibrary.takeUnasked();
    if (fresh.isNotEmpty) unawaited(findMissing(fresh));
  }

  Future<void> findMissing(List<Track> tracks) async {
    final choice = await askAboutMissing(context, tracks: tracks, scannedBefore: localLibrary.hasSources);
    if (!mounted) return;
    switch (choice) {
      case MissingChoice.folder:
        await scanFolder();
      case MissingChoice.wholeDisk:
        await scanDisk();
      case MissingChoice.rescan:
        await rescan();
      case MissingChoice.cloud:
        await fetchFromCloud(tracks);
      case null:
        break;
    }
  }

  bool _signedIn() {
    if (catalog.accounts.siteToken.isNotEmpty) return true;
    showActionToast(
      context,
      tr('登录后才能用云存储。'),
      label: tr('登录'),
      onPressed: (_) => navigate(const Destination(Section.settings)),
    );
    return false;
  }

  void _cloudToast(String message) => showActionToast(
    context,
    message,
    label: tr('查看'),
    onPressed: (context) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CloudFilesPage(accounts: catalog.accounts, social: social, player: controller),
      ),
    ),
  );

  Future<void> sendToCloud(List<Track> tracks) async {
    if (!_signedIn()) return;
    final count = await localLibrary.sendToCloud(
      CloudTransfers.of(catalog.accounts),
      tracks.map(localLibrary.fileOf).nonNulls,
    );
    if (!mounted) return;
    count > 0 ? _cloudToast(tr('正在把 {count} 个文件传到云存储', {'count': count})) : snack(tr('文件已移动或删除，请重新扫描。'));
  }

  Future<void> fetchFromCloud(List<Track> tracks) async {
    if (!_signedIn()) return;
    final directory =
        AppearanceScope.maybeOf(context)?.downloadDirectory ??
        await getDirectoryPath(confirmButtonText: tr('下载到此文件夹'));
    if (!mounted || directory == null) return;
    final count = localLibrary.fetchFromCloud(CloudTransfers.of(catalog.accounts), tracks, directory);
    if (count > 0) _cloudToast(tr('正在从云存储下载 {count} 个文件', {'count': count}));
  }

  Future<void> watchLocal(Track track, {Duration start = Duration.zero}) async {
    final path = await controller.findFile(track);
    if (!mounted) return;
    if (path == null) {
      snack(tr('这台电脑上没有这个文件。扫描本机找到它以后就能放。'));
      return;
    }
    await controller.pause();
    await videoHub.pause();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(
      contentNavigator.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => SimpleVideoPage(
            id: track.path,
            title: track.title,
            artist: track.artist,
            start: start,
            volume: controller.volume,
            onRemote: videoHub.controlMv,
            track: track,
            source: ({required retrying}) async => path,
            actions: (context, position) => [
              IconButton(
                tooltip: tr('只听声音'),
                onPressed: () {
                  final at = position();
                  Navigator.pop(context);
                  unawaited(controller.playFrom([track], 0, at));
                },
                icon: const Icon(Icons.headphones_rounded),
              ),
              IconButton(
                tooltip: tr('文件信息'),
                onPressed: () => showFileInfo(track),
                icon: const Icon(Icons.info_outline_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void showFileInfo(Track track) =>
      unawaited(showMediaInfo(context, track, path: localLibrary.fileOf(track)?.path));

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
          requiresConfirmation: song.provider.gateway != null && catalog.cit?.handles(song) != true,
          verified: catalog.cit?.handles(song) != true,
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
            onWatchLocal: (track) => unawaited(watchLocal(track, start: controller.position)),
            onFileInfo: showFileInfo,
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

  RecognizeController? _recognize;

  void openRecognize() {
    final recognize = _recognize ??= RecognizeController(hush: _hush)..load();
    pushContent(RecognizePage(controller: recognize, onPlay: playRecognized, onSearch: searchRecognized));
  }

  /// 用麦克风听之前先让自己安静，免得认出来的是自己放的；返回的函数用来接着放。
  VoidCallback? _hush() {
    final video = videoHub.remote;
    if (video != null && video.playing) {
      unawaited(video.pause());
      return () => identical(videoHub.remote, video) ? unawaited(video.play()) : null;
    }
    if (!controller.playing) return null;
    unawaited(controller.pause());
    return () => unawaited(controller.resume());
  }

  Future<bool> playRecognized(RecognizedSong song) async {
    for (final provider in const [MusicProvider.netease, MusicProvider.kugou]) {
      try {
        final match = closestSong((await catalog.search(provider, song.query, 1)).songs, song);
        if (match == null) continue;
        final track = Track.fromOnline(match);
        final (queue, index) = insertIntoQueue(controller.queue, controller.queueIndex, [track], track);
        await controller.play(queue, index);
        return true;
      } catch (_) {
        // 换一家再找
      }
    }
    return false;
  }

  void searchRecognized(RecognizedSong song) {
    navigate(const Destination(Section.discover));
    unawaited(onlineSearch.search(song.query));
  }

  Widget searchPage() => OnlineSearchPage(
    controller: onlineSearch,
    onRecognize: openRecognize,
    focusNode: searchFocus,
    cit: catalog.cit,
    onLogin: openLogin,
    onSponsor: () => pushContent(
      CloudFilesPage(accounts: catalog.accounts, social: social, player: controller, onLogin: openLogin, sponsor: true),
    ),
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
          await videoHub.pause();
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
      storage: storage,
      models: asr,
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
    Section.stats => StatsPage(
      onOpenSongs: (songs, index) => unawaited(controller.play(songs, index)),
      onOpenVideo: (context, item) {
        if (item.playable case final track?) {
          unawaited(watchLocal(track));
        } else {
          videoHub.openVideo(
            context,
            BiliVideo(bvid: item.key.substring(StatKind.video.prefix.length), aid: 0, title: item.name, cover: item.cover, upName: item.artist),
          );
        }
      },
    ),
    Section.local => LocalMediaPage(
      library: localLibrary,
      actions: actions,
      onAddFolder: () => unawaited(scanFolder()),
      onScanDisk: () => unawaited(scanDisk()),
      onRescan: () => unawaited(rescan()),
      onImport: importMusic,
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
            builder: (context, _) => videoHub.showVideo && videoHub.live != null
                ? LiveBar(
                    hub: videoHub,
                    session: videoHub.live!,
                    onOpen: () {
                      final navigator = contentNavigator.currentState;
                      if (navigator != null) videoHub.showLivePage(navigator);
                    },
                  )
                : videoHub.showVideo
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
                        isLabelVisible: section == Section.social && social.badge > 0,
                        label: Text('${social.badge}'),
                        child: Icon(section.icon),
                      ),
                      selectedIcon: Badge(
                        isLabelVisible: section == Section.social && social.badge > 0,
                        label: Text('${social.badge}'),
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
                                socialUnread: social.badge,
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
              (Section.local, null),
              (Section.stats, null),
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
