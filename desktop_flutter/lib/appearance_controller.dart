import './i18n/tr.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:path/path.dart' as paths;
import 'package:shared_preferences/shared_preferences.dart';

import 'domain/online_music.dart';
import 'festival/festival_clock.dart';
import 'festival/new_year.dart';
import 'performance_profile.dart';
import 'spectrum/spectrum_settings.dart';
import 'wallpaper/wallpaper_library.dart';

enum PlayerBackground { solid, cover, wallpaper }

enum FestivalTheme { auto, on, off }

class AppearanceController extends ChangeNotifier {
  AppearanceController({FestivalClock? festival, WallpaperLibrary Function(AppearanceController)? wallpapers})
    : festival = festival ?? FestivalClock() {
    this.wallpapers = wallpapers?.call(this) ?? WallpaperLibrary(enabled: () => wallpaperEnabled, onShow: displayWallpaper);
    this.festival.addListener(_festivalChanged);
  }

  ThemeMode theme = ThemeMode.dark;
  FestivalTheme festivalTheme = FestivalTheme.auto;

  /// 元旦的倒计时按它走。
  final FestivalClock festival;
  double scale = 1;
  bool wallpaperEnabled = false;

  /// 现在显示的那张图；视频壁纸时是它静止的那一帧，[wallpaperVideo] 才是视频。
  String? wallpaper;
  String? wallpaperVideo;

  /// 壁纸库。换图、下载、横竖切换都在里面，换好了通知这里显示。
  late final WallpaperLibrary wallpapers;

  /// 播放页封面周围那圈频谱；设置单独存，改它不牵动整个界面。
  final spectrum = SpectrumController();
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
  String? error;
  bool _disposed = false;
  bool _inFestival = false;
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
    unawaited(spectrum.load());
    unawaited(festival.start());
    if (!_disposed) unawaited(wallpapers.start(previous: wallpaper));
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
    if (showWallpaper != null && showWallpaper != wallpaperEnabled) {
      wallpaperEnabled = showWallpaper;
      wallpapers.toggled(showWallpaper);
    }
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

  /// 壁纸库换好了图。[on] 有值时，壁纸背景跟着打开或关上。
  void displayWallpaper(String? still, String? video, {bool? on}) {
    final enabled = on ?? wallpaperEnabled;
    if (_disposed || (wallpaper == still && wallpaperVideo == video && wallpaperEnabled == enabled)) return;
    wallpaper = still;
    wallpaperVideo = video;
    wallpaperEnabled = enabled;
    _persist();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    wallpapers.dispose();
    spectrum.dispose();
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
