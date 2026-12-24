import './i18n/tr.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/site_client.dart';
import 'domain/online_music.dart';
import 'festival/festival_clock.dart';
import 'festival/new_year.dart';
import 'performance_profile.dart';

enum PlayerBackground { solid, cover, wallpaper }

enum FestivalTheme { auto, on, off }

class AppearanceController extends ChangeNotifier {
  AppearanceController({FestivalClock? festival}) : festival = festival ?? FestivalClock() {
    this.festival.addListener(_festivalChanged);
  }

  ThemeMode theme = ThemeMode.dark;
  FestivalTheme festivalTheme = FestivalTheme.auto;

  /// 元旦的倒计时按它走。
  final FestivalClock festival;
  double scale = 1;
  bool wallpaperEnabled = false;
  String? wallpaper;
  double mask = .8;
  double blur = 0;
  double controls = 1;
  PlayerBackground playerBackground = PlayerBackground.cover;
  double playerMask = .85;
  double playerBlur = 12;
  String? downloadDirectory;

  // 界面与动态歌词的渲染性能策略。默认自动，按分辨率、缩放和 GPU 选择。
  PerformanceMode performanceMode = PerformanceMode.auto;
  LyricsQualityMode lyricsQualityMode = LyricsQualityMode.auto;
  double lyricsScale = 1;
  int lyricsFps = 60;
  bool lyricsEffects = true;
  DevicePerformance device = const DevicePerformance(
    physicalWidth: 0,
    physicalHeight: 0,
    devicePixelRatio: 1,
    refreshRate: 60,
  );

  /// Local TTF/OTF chosen by the user; null means the default font stack.
  String? fontPath;

  /// Family name registered for [fontPath], or null while the default is used.
  String? fontFamily;
  String? fontError;
  static const maxFontBytes = 64 * 1024 * 1024;
  int _fontGeneration = 0;
  bool readable = true;
  bool busy = false;
  String? error;
  bool _disposed = false;
  bool _inFestival = false;
  int _wallpaperGeneration = 0;
  HttpClient? _wallpaperClient;
  Future<void> _writes = Future.value();

  bool get performanceUiEnabled => switch (performanceMode) {
    PerformanceMode.on => true,
    PerformanceMode.off => false,
    PerformanceMode.auto => device.shouldReduceUiEffects,
  };

  /// 要不要换成节日的颜色和装饰。
  bool get festive => switch (festivalTheme) {
    FestivalTheme.auto => festival.moment != null,
    FestivalTheme.on => true,
    FestivalTheme.off => false,
  };

  /// 倒计时和当天的活动。不在节日里，或者关了节日主题，就是 null。
  NewYearMoment? get newYear =>
      festivalTheme == FestivalTheme.off ? null : festival.moment;

  LyricsQualityProfile get lyricsProfile => switch (lyricsQualityMode) {
    LyricsQualityMode.auto => device.recommendedLyricsTier.profile,
    LyricsQualityMode.high => LyricsQualityTier.high.profile,
    LyricsQualityMode.balanced => LyricsQualityTier.balanced.profile,
    LyricsQualityMode.power => LyricsQualityTier.power.profile,
    LyricsQualityMode.extreme => LyricsQualityTier.extreme.profile,
    LyricsQualityMode.custom => LyricsQualityProfile(
      scale: lyricsScale.clamp(.25, 1.5),
      fps: lyricsFps == 0 ? 0 : lyricsFps.clamp(30, 240),
      effects: lyricsEffects,
    ),
  };

  /// Caps the physical blur radius instead of the logical one. At 300% DPI a
  /// logical sigma of 12 becomes a 36px physical kernel and is very expensive.
  double effectiveBlur(double configured, double devicePixelRatio) {
    if (!performanceUiEnabled) return configured;
    return configured.clamp(0, 12 / max(1.0, devicePixelRatio));
  }

  Map<String, String> get lyricsQuery {
    final profile = lyricsProfile;
    return {
      'scale': profile.scale.toStringAsFixed(2),
      'fps': '${profile.fps}',
      'effects': profile.effects ? '1' : '0',
    };
  }

  // 时钟每问一次时间都会通知；整个界面只在节日开始、结束时才需要换
  void _festivalChanged() {
    final now = festival.moment != null;
    if (now == _inFestival) return;
    _inFestival = now;
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    try {
      final raw = await SharedPreferencesAsync().getString(
        'nekoplayer.flutter.appearance.v1',
      );
      if (raw != null) {
        final body = jsonDecode(raw) as Map<String, dynamic>;
        if (body['version'] != 1) throw const FormatException();
        theme = ThemeMode.values.byName(body['theme'] as String);
        festivalTheme =
            FestivalTheme.values
                .where((mode) => mode.name == body['festivalTheme'])
                .firstOrNull ??
            FestivalTheme.auto;
        scale = (body['scale'] as num).toDouble().clamp(.85, 1.4);
        mask = (body['mask'] as num).toDouble().clamp(.35, .95);
        blur = (body['blur'] as num).toDouble().clamp(0, 20);
        controls = (body['controls'] as num).toDouble().clamp(.2, 1);
        playerBackground = PlayerBackground.values.byName(
          body['playerBackground'] as String? ?? 'cover',
        );
        playerMask = (body['playerMask'] as num? ?? .85).toDouble().clamp(
          .35,
          .95,
        );
        playerBlur = (body['playerBlur'] as num? ?? 12).toDouble().clamp(0, 20);
        performanceMode =
            PerformanceMode.values
                .where((mode) => mode.name == body['performanceMode'])
                .firstOrNull ??
            PerformanceMode.auto;
        lyricsQualityMode =
            LyricsQualityMode.values
                .where((mode) => mode.name == body['lyricsQualityMode'])
                .firstOrNull ??
            LyricsQualityMode.auto;
        lyricsScale = (body['lyricsScale'] as num? ?? 1).toDouble().clamp(
          .25,
          1.5,
        );
        final savedFps = (body['lyricsFps'] as num?)?.toInt() ?? 60;
        lyricsFps = savedFps == 0 ? 0 : savedFps.clamp(30, 240);
        lyricsEffects = body['lyricsEffects'] as bool? ?? true;
        if ([
          scale,
          mask,
          blur,
          controls,
          playerMask,
          playerBlur,
          lyricsScale,
        ].any((value) => !value.isFinite)) {
          throw const FormatException();
        }
        wallpaper = body['wallpaper'] as String?;
        wallpaperEnabled = body['wallpaperEnabled'] == true;
        downloadDirectory = body['downloadDirectory'] as String?;
        fontPath = body['fontPath'] is String
            ? body['fontPath'] as String
            : null;
      }
    } catch (_) {
      theme = ThemeMode.dark;
      festivalTheme = FestivalTheme.auto;
      scale = 1;
      mask = .8;
      blur = 0;
      controls = 1;
      playerBackground = PlayerBackground.cover;
      playerMask = .85;
      playerBlur = 12;
      performanceMode = PerformanceMode.auto;
      lyricsQualityMode = LyricsQualityMode.auto;
      lyricsScale = 1;
      lyricsFps = 60;
      lyricsEffects = true;
      wallpaper = null;
      wallpaperEnabled = false;
      downloadDirectory = null;
      fontPath = null;
      fontFamily = null;
      fontError = null;
      readable = false;
      error = tr('外观设置读取失败，已保留原数据；本次修改不会覆盖它。');
    }
    unawaited(festival.start());
    device = await DevicePerformance.detect();
    if (fontPath != null) {
      try {
        fontFamily = await _registerFont(File(fontPath!));
        fontError = null;
      } catch (_) {
        fontFamily = null;
        fontError = tr('自定义字体加载失败，已使用默认字体。');
      }
    }
    if (!_disposed) notifyListeners();
  }

  Future<String> _registerFont(File file) async {
    if (!await file.exists()) {
      throw       MusicSearchException(tr('字体文件不存在。'));
    }
    final length = await file.length();
    if (length <= 0 || length > maxFontBytes) {
      throw       MusicSearchException(tr('字体文件不可读或超过 64MB。'));
    }
    final extension = paths.extension(file.path).toLowerCase();
    if (extension != '.ttf' && extension != '.otf') {
      throw       MusicSearchException(tr('请选择 TTF 或 OTF 字体文件。'));
    }
    final bytes = await file.readAsBytes();
    final family = 'NekoCustom${++_fontGeneration}';
    final loader = FontLoader(family);
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    return family;
  }

  /// Applies [path] and saves it. Throws [MusicSearchException] for unreadable
  /// or unsupported files; the previous font stays in effect in that case.
  Future<void> setCustomFont(String path) async {
    final family = await _registerFont(File(path));
    if (_disposed) return;
    fontPath = path;
    fontFamily = family;
    fontError = null;
    _persist();
    notifyListeners();
  }

  void clearCustomFont() {
    if (_disposed) return;
    fontPath = null;
    fontFamily = null;
    fontError = null;
    _persist();
    notifyListeners();
  }

  void update({
    ThemeMode? themeMode,
    FestivalTheme? festivalMode,
    double? textScale,
    bool? showWallpaper,
    String? wallpaperPath,
    bool clearWallpaper = false,
    double? darkness,
    double? blurRadius,
    double? controlAlpha,
    PlayerBackground? playerMode,
    double? playerDarkness,
    double? playerBlurRadius,
    String? downloads,
    bool resetDownloads = false,
  }) {
    if (_disposed) return;
    if (clearWallpaper || wallpaperPath != null || showWallpaper != null) {
      _wallpaperGeneration++;
      _wallpaperClient?.close(force: true);
    }
    theme = themeMode ?? theme;
    festivalTheme = festivalMode ?? festivalTheme;
    playerBackground = playerMode ?? playerBackground;
    if (playerDarkness != null && playerDarkness.isFinite) {
      playerMask = playerDarkness.clamp(.35, .95);
    }
    if (playerBlurRadius != null && playerBlurRadius.isFinite) {
      playerBlur = playerBlurRadius.clamp(0, 20);
    }
    if (textScale != null && textScale.isFinite) {
      scale = textScale.clamp(.85, 1.4);
    }
    if (darkness != null && darkness.isFinite) mask = darkness.clamp(.35, .95);
    if (blurRadius != null && blurRadius.isFinite) {
      blur = blurRadius.clamp(0, 20);
    }
    if (controlAlpha != null && controlAlpha.isFinite) {
      controls = controlAlpha.clamp(.2, 1);
    }
    wallpaper = clearWallpaper ? null : wallpaperPath ?? wallpaper;
    wallpaperEnabled = clearWallpaper
        ? false
        : showWallpaper ?? wallpaperEnabled;
    downloadDirectory = resetDownloads ? null : downloads ?? downloadDirectory;
    _persist();
    if (!_disposed) notifyListeners();
  }

  void updatePerformance({PerformanceMode? mode}) {
    if (_disposed) return;
    performanceMode = mode ?? performanceMode;
    _persist();
    notifyListeners();
  }

  void updateLyricsQuality({
    LyricsQualityMode? mode,
    double? renderScale,
    int? fps,
    bool? effects,
  }) {
    if (_disposed) return;
    lyricsQualityMode = mode ?? lyricsQualityMode;
    if (renderScale != null && renderScale.isFinite) {
      lyricsScale = renderScale.clamp(.25, 1.5);
    }
    if (fps != null) lyricsFps = fps == 0 ? 0 : fps.clamp(30, 240);
    if (effects != null) lyricsEffects = effects;
    _persist();
    notifyListeners();
  }

  void _persist() {
    if (!readable || _disposed) return;
    final encoded = jsonEncode({
      'version': 1,
      'theme': theme.name,
      'festivalTheme': festivalTheme.name,
      'scale': scale,
      'mask': mask,
      'blur': blur,
      'controls': controls,
      'playerBackground': playerBackground.name,
      'playerMask': playerMask,
      'playerBlur': playerBlur,
      'performanceMode': performanceMode.name,
      'lyricsQualityMode': lyricsQualityMode.name,
      'lyricsScale': lyricsScale,
      'lyricsFps': lyricsFps,
      'lyricsEffects': lyricsEffects,
      'wallpaper': wallpaper,
      'wallpaperEnabled': wallpaperEnabled,
      'downloadDirectory': downloadDirectory,
      'fontPath': fontPath,
    });
    _writes = _writes
        .then(
          (_) => SharedPreferencesAsync().setString(
            'nekoplayer.flutter.appearance.v1',
            encoded,
          ),
        )
        .catchError((Object _) {
          error = tr('设置已应用，但保存失败。');
          if (!_disposed) notifyListeners();
        });
  }

  Future<void> localWallpaper(String path) async {
    final file = File(path);
    if (!await file.exists() || await file.length() > 16 * 1024 * 1024) {
      throw       MusicSearchException(tr('壁纸文件不可读或超过 16MB。'));
    }
    update(wallpaperPath: path, showWallpaper: true);
  }

  Future<void> randomWallpaper({SiteClient? site}) async {
    if (busy || _disposed) return;
    final generation = ++_wallpaperGeneration;
    busy = true;
    error = null;
    notifyListeners();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    _wallpaperClient = client;
    File? downloaded;
    bool timedOut = false;
    final deadline = Timer(const Duration(seconds: 30), () {
      timedOut = true;
      client.close(force: true);
    });
    try {
      final images = await (site ?? SiteClient()).wallpapers().timeout(
        const Duration(seconds: 30),
      );
      if (_disposed || generation != _wallpaperGeneration) return;
      if (timedOut) throw TimeoutException('Wallpaper deadline exceeded');
      if (images.isEmpty) throw       MusicSearchException(tr('本站暂时没有横屏壁纸。'));
      final candidates = List.of(images)..shuffle(Random.secure());
      List<int>? bytes;
      MusicSearchException? rejected;
      for (final uri in candidates.take(3)) {
        try {
          bytes = await _downloadWallpaper(client, uri);
          break;
        } on MusicSearchException catch (failure) {
          rejected = failure;
        }
      }
      if (bytes == null) throw rejected!;
      if (_disposed || generation != _wallpaperGeneration) return;
      if (timedOut) throw TimeoutException('Wallpaper deadline exceeded');
      final cache = await getApplicationCacheDirectory();
      final directory = Directory('${cache.path}/nekoplayer-wallpapers');
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.directory) {
        throw       MusicSearchException(tr('壁纸缓存目录不可用，已保留原背景。'));
      }
      await directory.create(recursive: true);
      final file = File(
        '${directory.path}/wallpaper-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}.image',
      );
      downloaded = file;
      await file.writeAsBytes(bytes, flush: true);
      if (_disposed || generation != _wallpaperGeneration) return;
      if (timedOut) throw TimeoutException('Wallpaper deadline exceeded');
      update(wallpaperPath: file.path, showWallpaper: true);
      await _cleanWallpapers(directory);
    } catch (failure) {
      if (!_disposed && generation == _wallpaperGeneration) {
        error = failure is MusicSearchException
            ? failure.message
            : tr('壁纸加载失败，已保留原背景。');
      }
    } finally {
      deadline.cancel();
      client.close(force: true);
      if (identical(_wallpaperClient, client)) _wallpaperClient = null;
      if (downloaded != null && downloaded.path != wallpaper) {
        try {
          await downloaded.delete();
        } on FileSystemException {
          if (!_disposed) error ??= tr('未使用的壁纸缓存暂时无法清理。');
        }
      }
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<List<int>> _downloadWallpaper(HttpClient client, Uri uri) async {
    const limit = 16 * 1024 * 1024;
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200 ||
        response.contentLength > limit ||
        !(response.headers.contentType?.mimeType.startsWith('image/') ??
            false)) {
      await response.drain<void>().catchError((_) {});
      throw       MusicSearchException(tr('壁纸服务返回的内容无效。'));
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      if (bytes.length + chunk.length > limit) {
        throw       MusicSearchException(tr('壁纸超过 16MB，已停止加载。'));
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  Future<void> _cleanWallpapers(Directory directory) async {
    try {
      var visited = 0;
      await for (final entry in directory.list(followLinks: false)) {
        if (++visited > 128 || _disposed) break;
        final name = entry.uri.pathSegments.last;
        if (entry is File &&
            entry.path != wallpaper &&
            RegExp(r'^wallpaper-\d+-\d+\.image$').hasMatch(name)) {
          await entry.delete();
        }
      }
    } on FileSystemException {
      if (!_disposed) error ??= tr('旧壁纸缓存暂时无法清理，当前背景仍可使用。');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wallpaperGeneration++;
    _wallpaperClient?.close(force: true);
    festival.dispose();
    super.dispose();
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);
  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}
