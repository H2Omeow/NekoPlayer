import './i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'cloud/cit_source.dart';
import 'data/app_http.dart';
import 'data/audio_cache.dart';

import 'data/generated_lyrics.dart';
import 'data/library_store.dart';
import 'data/lyric_fix_store.dart';
import 'data/shared_lyrics.dart';
import 'diagnostics/crash_guard.dart';
import 'diagnostics/crash_log.dart';
import 'diagnostics/frame_stats.dart';
import 'i18n/app_language.dart';
import 'data/account_store.dart';
import 'data/native_music_catalog.dart';
import 'data/plugin_subscriptions.dart';
import 'data/plugins/plugin_runtime.dart';
import 'data/portable.dart';
import 'data/preferences_file.dart';
import 'asr/speech_licenses.dart';
import 'deep_links.dart';
import 'domain/cpu_architecture.dart';
import 'download_controller.dart';
import 'playback/desktop_renderer.dart';
import 'playback/desktop_video_controller.dart';
import 'playback/effects_playback_engine.dart';
import 'player_controller.dart';
import 'ui/neko_app.dart';
import 'update/hotfix_state.dart';
import 'ui/bundled_fonts.dart';
import 'ui/diagnostics_page.dart';
import 'ui/neko_theme.dart';
import 'ui/other_instance_page.dart';

void main(List<String> arguments) =>
    CrashGuard.run(() => _start(arguments));

/// 占住「只开一个」的位置。对方不回应时先问用户：两个窗口同时开着会互相覆盖设置。
Future<DeepLinkRouter?> _onlyInstance(List<String> arguments) async {
  while (true) {
    final router = await DeepLinkRouter.start(arguments);
    if (router == null || !router.portTaken) return router;
    CrashLog.warn('startup', 'Port ${DeepLinkRouter.defaultPort} is taken and nobody answered');
    if (await askAboutOtherInstance()) return router;
    router.dispose();
  }
}

Future<void> _start(List<String> arguments) async {
  usePortableFolder();
  HttpOverrides.global = AppHttpOverrides();
  final hotfix = HotfixRuntime.current = HotfixRuntime.fromEnvironment(
    '${Platform.isWindows ? 'windows' : 'linux'}-${CpuArchitecture.current.name}',
  );
  final deepLinks = await _onlyInstance(arguments);
  if (deepLinks == null) {
    // 已经开着的窗口接手了
    hotfix?.giveBack();
    exit(0);
  }
  hotfix?.tidy();
  try {
    await PreferencesFile.install();
  } catch (failure, stack) {
    CrashLog.error('settings', 'Settings file unavailable', error: failure, stack: stack);
  }
  final language = AppLanguage();
  await language.initialize();
  await loadVideoOutputCompat();
  await loadDesktopRenderer();
  registerBundledFontLicense();
  registerSpeechLicenses();
  try {
    MediaKit.ensureInitialized();
    final accounts = AccountStore(storage: SecureCredentialStorage());
    await accounts.initialize();
    AudioCache? cache;
    try {
      final directory = await getApplicationCacheDirectory();
      cache = AudioCache(
        directory: Directory('${directory.path}/audio-v1'),
        store: PreferencesCacheStore(SharedPreferencesAsync()),
      );
      await cache.initialize();
    } catch (failure, stack) {
      CrashLog.error(
        'startup',
        'Audio cache unavailable',
        error: failure,
        stack: stack,
      );
    }
    final subscriptions = PluginSubscriptions(
      store: PreferencesPluginStore(SharedPreferencesAsync()),
      runtime: NativePluginRuntime(
        store: PreferencesPluginStorage(SharedPreferencesAsync()),
      ),
    );
    await subscriptions.initialize();
    final lyricFixes = LyricFixStore(
      PreferencesLyricFixStore(SharedPreferencesAsync()),
    );
    await lyricFixes.initialize();
    final generatedLyrics = GeneratedLyrics(
      () async => Directory('${(await getApplicationSupportDirectory()).path}/generated-lyrics'),
    );
    final onlineSource = NativeMusicCatalog(
      generated: generatedLyrics,
      lyricFixes: lyricFixes,
      sharedLyrics: SharedLyrics(token: () => accounts.siteToken),
      cit: CitSource(token: () => accounts.siteToken),
      accounts: accounts,
      cache: cache,
      subscriptions: subscriptions,
    );
    final downloads = DownloadController(
      source: onlineSource,
      store: PreferencesDownloadStore(SharedPreferencesAsync()),
    );
    await downloads.initialize();
    final engine = EffectsPlaybackEngine(onlineSource: onlineSource);
    await engine.initializeEffects();
    final controller = PlayerController(
      engine: engine,
      onlineSource: onlineSource,
      downloads: downloads,
      lyricFixes: lyricFixes,
      generatedLyrics: generatedLyrics,
      store: PreferencesLibraryStore(SharedPreferencesAsync()),
    );
    await controller.initialize();
    FrameStats.start();
    runApp(NekoApp(controller: controller, deepLinks: deepLinks, language: language));
    hotfix?.watch();
  } catch (failure, stack) {
    CrashLog.error(
      'startup',
      'Player core initialization failed',
      error: failure,
      stack: stack,
    );
    runApp(
      MaterialApp(
        theme: nekoTheme(),
        locale: language.locale,
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
          Locale('en'),
          Locale('ja'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        localeListResolutionCallback: (locales, supported) =>
            localeForTag(resolveLanguageTag(systemLanguageTag, locales ?? const [])),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                        SelectableText(
                    tr('播放内核初始化失败。\nLinux 请安装与你的系统架构匹配的 libmpv 和 GTK 3；Windows 请检查安装包中的播放依赖。'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    tr('错误详情已写入日志：{path}', {
                      'path': CrashGuard.logPath ?? defaultLogRoot().path,
                    }),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Builder(
                    builder: (context) => OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DiagnosticsPage(),
                        ),
                      ),
                      icon: const Icon(Icons.bug_report_outlined),
                      label:       Text(tr('查看崩溃日志')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
