import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import 'i18n/tr.dart';

import 'playback/playback_engine.dart';
import 'data/library_store.dart';
import 'overlay/overlay_painter.dart';
import 'overlay/overlay_style.dart';
import 'overlay/overlay_window.dart';
import 'player_controller.dart';
import 'ui/bundled_fonts.dart';

/// 正在放的 B 站视频。底部播放条显示它的时候，媒体键、系统媒体面板和托盘控制的是它，不是音乐。
abstract interface class VideoRemote {
  /// 进度走动时通知。
  Listenable get progress;
  String get id;
  String get title;
  String get artist;
  bool get playing;
  Duration get position;
  Duration get duration;
  double get volume;
  double get rate;

  Future<void> play();
  Future<void> pause();
  Future<void> toggle();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(Duration position);
  void setVolume(double value);
  void setRate(double value);
}

class DesktopIntegration extends ChangeNotifier {
  DesktopIntegration(
    this.player, {
    MethodChannel? channel,
    this.settings,
    this.settingsLoader,
  }) : channel = channel ?? const MethodChannel('top.nekoh2o/desktop');
  final PlayerController player;
  final MethodChannel channel;
  LibraryStore? settings;
  final Future<LibraryStore?> Function()? settingsLoader;
  bool mediaAvailable = false;
  bool lyricsAvailable = false;
  bool positioningAvailable = false;
  bool trayAvailable = false;
  bool closeToTray = false;
  bool overlay = false;
  bool locked = false;
  // Saved top-left position of the floating lyrics window. Null means the
  // platform should choose its default (usually centered / bottom-center).
  double? overlayX;
  double? overlayY;
  // Optional pieces of the desktop lyrics window; each can be turned off.
  bool overlayTitle = true;
  bool overlayProgress = true;
  bool overlayControls = true;
  // Optional entries in the system-tray menu.
  bool trayShow = true;
  bool trayPlayback = true;
  bool trayVolume = true;
  bool trayLyrics = true;
  double fontSize = 30;
  double opacity = .9;
  static const maxFontSize = 96.0;

  /// 颜色、描边、背景、字体这些外观。
  OverlayStyle overlayStyle = const OverlayStyle();

  Listenable? _fontEvents;
  String? Function()? _appFont;
  late final OverlayWindow _window = OverlayWindow(
    channel: channel,
    painter: _overlayPainter,
    position: () => _video == null ? player.engine.livePosition : _video!.position,
  );
  String? error;

  /// Receives URLs forwarded by native notifications (or the OS protocol
  /// handler, when the platform can route it through the channel).
  void Function(String uri)? onUri;
  bool _disposed = false;
  bool _sending = false;
  bool _dirty = false;
  String? _signature;
  bool _settingsReadable = true;
  Future<void> _writes = Future.value();
  Timer? _positionSave;
  Future<void> get flushed => _writes;

  Listenable? _videoEvents;
  VideoRemote? Function()? _currentVideo;
  VideoRemote? _video;
  Object? _step;
  bool _connected = false;

  /// [current] 是底部播放条正在显示的视频，显示音乐时是 null；它变了由 [events] 通知。
  void connectVideo(Listenable events, VideoRemote? Function() current) {
    _videoEvents = events..addListener(_videoChanged);
    _currentVideo = current;
    _videoChanged();
  }

  /// 软件现在用的字体，桌面歌词选「跟随软件」时用；换了字体由 [events] 通知。
  void connectFont(Listenable events, String? Function() current) {
    _fontEvents = events..addListener(_changed);
    _appFont = current;
  }

  void _videoChanged() {
    final next = _currentVideo?.call();
    if (!identical(next, _video)) {
      _video?.progress.removeListener(_moved);
      _video = next;
      next?.progress.addListener(_moved);
    }
    _changed();
  }

  Future<void> _readSettings() async {
    try {
      final raw = await settings?.read();
      if (raw == null || _disposed) return;
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['version'] != 1 ||
          value['overlay'] is! bool ||
          value['locked'] is! bool ||
          value['fontSize'] is! num ||
          value['opacity'] is! num) {
        throw const FormatException();
      }
      final size = (value['fontSize'] as num).toDouble();
      final alpha = (value['opacity'] as num).toDouble();
      if (!size.isFinite || !alpha.isFinite) throw const FormatException();
      overlay = value['overlay'] as bool;
      locked = value['locked'] as bool;
      overlayTitle = value['overlayTitle'] as bool? ?? true;
      overlayProgress = value['overlayProgress'] as bool? ?? true;
      overlayControls = value['overlayControls'] as bool? ?? true;
      trayShow = value['trayShow'] as bool? ?? true;
      trayPlayback = value['trayPlayback'] as bool? ?? true;
      trayVolume = value['trayVolume'] as bool? ?? true;
      trayLyrics = value['trayLyrics'] as bool? ?? true;
      final savedX = value['overlayX'];
      final savedY = value['overlayY'];
      if (savedX is num &&
          savedY is num &&
          savedX.isFinite &&
          savedY.isFinite) {
        overlayX = savedX.toDouble();
        overlayY = savedY.toDouble();
      }
      fontSize = size.clamp(18, maxFontSize);
      opacity = alpha.clamp(.25, 1);
      if (value['style'] == null) {
        // 3.0.0 以前 Linux 按「点」算字号，同一个数字比 Windows 大三分之一；换算过来，更新后大小不变
        if (Platform.isLinux) fontSize = (fontSize * 4 / 3).roundToDouble().clamp(18, maxFontSize);
      } else {
        overlayStyle = OverlayStyle.fromJson(value['style']);
      }
    } catch (_) {
      _settingsReadable = false;
      error = tr('桌面歌词设置读取失败，已保留原数据；本次修改不会覆盖它。');
    }
  }

  void _saveSettings() {
    final store = settings;
    if (store == null || !_settingsReadable || _disposed) return;
    final encoded = jsonEncode({
      'version': 1,
      'overlay': overlay,
      'locked': locked,
      'overlayTitle': overlayTitle,
      'overlayProgress': overlayProgress,
      'overlayControls': overlayControls,
      'trayShow': trayShow,
      'trayPlayback': trayPlayback,
      'trayVolume': trayVolume,
      'trayLyrics': trayLyrics,
      if (overlayX != null && overlayY != null) ...{
        'overlayX': overlayX,
        'overlayY': overlayY,
      },
      'fontSize': fontSize,
      'opacity': opacity,
      'style': overlayStyle.toJson(),
    });
    _writes = _writes.then((_) => store.write(encoded)).catchError((Object _) {
      if (_disposed) return;
      error = tr('桌面歌词设置保存失败，请检查磁盘空间与访问权限。');
      notifyListeners();
    });
  }

  Future<void> initialize() async {
    channel.setMethodCallHandler(_handle);
    try {
      settings ??= await settingsLoader?.call();
    } catch (_) {
      settings = null;
    }
    await _readSettings();
    if (_disposed) return;
    try {
      final result = await channel.invokeMapMethod<String, dynamic>(
        'initialize',
      );
      if (_disposed) return;
      mediaAvailable = result?['media'] == true;
      lyricsAvailable = result?['lyrics'] == true;
      positioningAvailable = result?['positioning'] == true;
      trayAvailable = result?['tray'] == true;
      if (trayAvailable) unawaited(refreshTrayLabels());
      player.addListener(_changed);
      // Position, play state and lyrics advance on the engine, not through
      // PlayerController notifications.
      player.engine.status.addListener(_changed);
      player.engine.addListener(_moved);
      _connected = true;
      _changed();
    } on MissingPluginException {
      error = tr('当前运行环境没有桌面系统集成。');
    } catch (_) {
      error = tr('系统集成初始化失败，不影响普通播放。');
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _handle(MethodCall call) async {
    if (_disposed) return;
    final arguments = call.arguments is Map ? call.arguments as Map : const {};
    final action = arguments['action'];
    if (call.method == 'quit') {
      // 要关了：等各处把刚改的内容存好再答复
      await WidgetsBinding.instance.handleRequestAppExit();
      return;
    }
    if (call.method == 'trayChanged') {
      final wasAvailable = trayAvailable;
      trayAvailable = arguments['available'] == true;
      if (!trayAvailable) closeToTray = false;
      if (trayAvailable && !wasAvailable) {
        unawaited(refreshTrayLabels());
      }
      notifyListeners();
      return;
    }
    if (call.method == 'overlayPosition') {
      final x = arguments['x'];
      final y = arguments['y'];
      if (x is num && y is num && x.isFinite && y.isFinite) {
        overlayX = x.toDouble();
        overlayY = y.toDouble();
        _signature = null;
        _positionSave?.cancel();
        _positionSave = Timer(const Duration(milliseconds: 350), () {
          if (!_disposed) _saveSettings();
        });
      }
      return;
    }
    if (call.method == 'overlayScale') {
      _window.rescaled(arguments);
      return;
    }
    if (call.method == 'overlayClosed') {
      overlay = false;
      _saveSettings();
      _changed();
      notifyListeners();
      return;
    }
    if (call.method == 'deepLink') {
      final uri = arguments['uri'];
      if (uri is String && uri.isNotEmpty) onUri?.call(uri);
      return;
    }
    if (call.method != 'action') return;
    final video = _video;
    if (video != null && action != 'toggleLyrics') {
      await _controlVideo(video, action, arguments['value']);
      return;
    }
    switch (action) {
      case 'play':
        await player.resume();
      case 'pause':
        await player.pause();
      case 'toggle':
        await player.toggle();
      case 'toggleLyrics':
        if (lyricsAvailable) {
          configureOverlay(enabled: !overlay);
        }
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
      case 'stop':
        await player.stop();
      case 'seek':
      case 'seekRelative':
        final value = arguments['value'];
        if (value is! num || !value.isFinite || player.current == null) return;
        final duration = player.duration.inMicroseconds;
        if (duration <= 0) return;
        final target =
            (value +
                    (action == 'seekRelative'
                        ? player.position.inMicroseconds
                        : 0))
                .round()
                .clamp(0, duration);
        await player.seek(Duration(microseconds: target));
      case 'volume':
        final value = arguments['value'];
        if (value is num && value.isFinite) {
          player.setVolume(value.toDouble() * 100);
        }
      case 'rate':
        final value = arguments['value'];
        if (value is num && value.isFinite) player.setRate(value.toDouble());
      case 'loop':
        final mode = switch (arguments['value']) {
          'Track' => RepeatMode.single,
          'Playlist' => RepeatMode.loop,
          'None' => RepeatMode.sequential,
          _ => null,
        };
        if (mode != null) player.setRepeatMode(mode);
      case 'shuffle':
        if (arguments['value'] is bool) {
          player.setRepeatMode(
            arguments['value'] == true
                ? RepeatMode.shuffle
                : RepeatMode.sequential,
          );
        }
    }
  }

  static Future<void> _controlVideo(VideoRemote video, Object? action, Object? value) async {
    final number = value is num && value.isFinite ? value : null;
    switch (action) {
      case 'play':
        await video.play();
      case 'pause' || 'stop':
        await video.pause();
      case 'toggle':
        await video.toggle();
      case 'next':
        await video.next();
      case 'previous':
        await video.previous();
      case 'seek' || 'seekRelative' when number != null && video.duration > Duration.zero:
        final from = action == 'seekRelative' ? video.position.inMicroseconds : 0;
        await video.seek(Duration(microseconds: (from + number).round().clamp(0, video.duration.inMicroseconds)));
      case 'volume' when number != null:
        video.setVolume(number * 100);
      case 'rate' when number != null:
        video.setRate(number.toDouble());
    }
  }

  /// 把窗口显示到最前面，收在托盘里时也行。
  Future<void> showWindow() async {
    if (_disposed) return;
    try {
      await channel.invokeMethod<void>('show');
    } catch (_) {
      // 没有系统集成的环境里窗口也不会收进托盘
    }
  }

  void configureOverlay({
    bool? enabled,
    bool? lock,
    bool? showTitle,
    bool? showProgress,
    bool? showControls,
    double? size,
    double? alpha,
    OverlayStyle? style,
  }) {
    if (!lyricsAvailable || _disposed) return;
    overlay = enabled ?? overlay;
    locked = lock ?? locked;
    overlayTitle = showTitle ?? overlayTitle;
    overlayProgress = showProgress ?? overlayProgress;
    overlayControls = showControls ?? overlayControls;
    if (size != null && size.isFinite) fontSize = size.clamp(18, maxFontSize);
    if (alpha != null && alpha.isFinite) opacity = alpha.clamp(.25, 1);
    overlayStyle = style ?? overlayStyle;
    if (enabled != null ||
        lock != null ||
        showTitle != null ||
        showProgress != null ||
        showControls != null ||
        size != null ||
        alpha != null ||
        style != null) {
      _saveSettings();
    }
    _signature = null;
    _changed();
    notifyListeners();
  }

  /// 把桌面歌词放回一开始的位置。拖到找不着的地方时用。
  Future<void> resetOverlayPosition() async {
    if (_disposed || !positioningAvailable) return;
    overlayX = overlayY = null;
    _positionSave?.cancel();
    _saveSettings();
    try {
      await channel.invokeMethod<void>('overlayReset');
    } catch (_) {
      // 窗口还没开过，下次打开就在默认位置
    }
    if (!_disposed) notifyListeners();
  }

  OverlayPainter _overlayPainter(double width) {
    final content = overlayContent();
    return OverlayPainter(
      content: content,
      style: overlayStyle,
      fontSize: fontSize,
      width: overlayStyle.width.clamp(1, width),
      fontFamily: _appFont?.call() ?? _defaultFont,
      fallback: overlayFallback,
      minimumBackground: locked ? 0 : 1 / 255,
    );
  }

  static final String? _defaultFont = Platform.isLinux ? bundledCjkFamily : null;

  /// 找不到选中的字体时用哪些。
  static const overlayFallback = ['Microsoft YaHei', 'Noto Sans CJK SC', 'PingFang SC', 'sans-serif'];

  /// 桌面歌词现在该显示什么。
  OverlayContent overlayContent() {
    final video = _video;
    if (video != null) {
      return OverlayContent(
        title: video.artist,
        line: video.title,
        second: video.artist,
        position: video.position,
        duration: video.duration,
        playing: video.playing,
        twoLines: player.doubleLyrics,
        showTitle: overlayTitle,
        showProgress: overlayProgress,
        showControls: overlayControls,
      );
    }
    final track = player.current;
    final index = player.lyricIndex;
    final line = index < 0 ? null : player.lyrics[index];
    final next = index + 1 < player.lyrics.length ? player.lyrics[index + 1].text : track?.artist ?? '';
    return OverlayContent(
      title: [track?.title ?? '', track?.artist ?? ''].where((part) => part.isNotEmpty).join(' · '),
      line: line?.text ?? track?.title ?? 'NekoPlayer',
      words: line?.words ?? const [],
      second: player.showTranslation && line != null && line.translation.isNotEmpty ? line.translation : next,
      position: player.position,
      duration: player.duration,
      playing: player.playing,
      twoLines: player.doubleLyrics,
      showTitle: overlayTitle,
      showProgress: overlayProgress,
      showControls: overlayControls,
    );
  }

  /// Shows a system notification. Clicking it forwards [uri] through
  /// [onUri] on platforms where notifications support actions.
  Future<void> notify(String title, String body, String? uri) async {
    if (_disposed) return;
    try {
      await channel.invokeMethod<void>('notify', {
        'title': title,
        'body': body,
        'uri': uri ?? '',
      });
    } catch (_) {
      // Desktop notifications are best effort; a failure must not disturb
      // message handling.
    }
  }

  Map<String, String> _trayLabels() => {
    'tooltip': tr('NekoPlayer — 点击显示播放器'),
    'show': tr('显示播放器'),
    'toggle': tr('播放 / 暂停'),
    'previous': tr('上一首'),
    'next': tr('下一首'),
    'lyrics': tr('桌面歌词'),
    'volume': tr('音量'),
    'quit': tr('退出'),
    'lyricsTitle': tr('NekoPlayer 桌面歌词'),
  };

  Map<String, bool> _trayOptions() => {
    'show': trayShow,
    'playback': trayPlayback,
    'volume': trayVolume,
    'lyrics': trayLyrics,
  };

  Future<void> _sendTrayConfiguration() async {
    if (_disposed || !trayAvailable) return;
    try {
      await channel.invokeMethod<bool>('configureTray', {
        'closeToTray': closeToTray,
        'labels': _trayLabels(),
        'items': _trayOptions(),
      });
    } catch (_) {
      // Labels and menu items are best effort; the previous menu remains.
    }
  }

  /// Re-sends localized tray and lyrics-window labels after a language change.
  Future<void> refreshTrayLabels() async {
    await _sendTrayConfiguration();
  }

  /// Enables or disables individual functions in the system-tray menu.
  Future<void> setTrayOptions({
    bool? show,
    bool? playback,
    bool? volume,
    bool? lyrics,
  }) async {
    if (_disposed) return;
    trayShow = show ?? trayShow;
    trayPlayback = playback ?? trayPlayback;
    trayVolume = volume ?? trayVolume;
    trayLyrics = lyrics ?? trayLyrics;
    _saveSettings();
    await _sendTrayConfiguration();
    notifyListeners();
  }

  Future<void> configureTray(bool enabled) async {
    if (_disposed || (enabled && !trayAvailable)) return;
    try {
      final result = await channel.invokeMethod<bool>('configureTray', {
        'closeToTray': enabled,
        'labels': _trayLabels(),
        'items': _trayOptions(),
      });
      if (_disposed) return;
      closeToTray = enabled && result == true && trayAvailable;
      if (enabled && !closeToTray) error = tr('系统托盘当前不可用，关闭窗口仍会正常退出。');
    } catch (_) {
      if (_disposed) return;
      error = tr('托盘设置失败，未启用关闭到托盘。');
    }
    notifyListeners();
  }

  static String _trackId(String id) => '/top/nekoh2o/track/t${sha256.convert(utf8.encode(id))}';

  Map<String, dynamic> state() => {
    ...switch (_video) {
      null => _musicState(),
      final video => {
        'trackId': _trackId(video.id),
        'title': video.title,
        'artist': video.artist,
        'album': '',
        'playing': video.playing,
        'hasTrack': true,
        'position': video.position.inMicroseconds,
        'duration': video.duration.inMicroseconds,
        'volume': video.volume / 100,
        'rate': video.rate,
        'loop': 'None',
        'shuffle': false,
      },
    },
    'lyricsVisible': overlay,
    'lyricsLocked': locked,
    'lyricsOpacity': opacity,
    if (overlayX != null && overlayY != null) ...{
      'lyricsX': overlayX,
      'lyricsY': overlayY,
    },
  };

  Map<String, dynamic> _musicState() {
    final track = player.current;
    return {
      'trackId': track == null
          ? '/org/mpris/MediaPlayer2/TrackList/NoTrack'
          : _trackId(track.path),
      'title': track?.title ?? 'NekoPlayer',
      'artist': track?.artist ?? '',
      'album': track?.online?.album ?? '',
      'playing': player.playing,
      'hasTrack': track != null,
      'position': player.position.inMicroseconds,
      'duration': player.duration.inMicroseconds,
      'volume': player.volume / 100,
      'rate': player.rate,
      'loop': player.repeat == RepeatMode.single
          ? 'Track'
          : player.repeat == RepeatMode.loop
          ? 'Playlist'
          : 'None',
      'shuffle': player.repeat == RepeatMode.shuffle,
    };
  }

  /// 进度走动每秒通知十几二十次；过了半秒或者换了一句歌词才有必要往外说。
  void _moved() {
    final video = _video;
    final position = video?.position ?? player.position;
    final step = (video, position.inMilliseconds ~/ 500, video == null ? player.lyricIndex : 0);
    if (step == _step) return;
    _step = step;
    _changed();
  }

  void _changed() {
    // 系统那边还没建好时发过去会被丢掉，之后内容没变又不会再发
    if (_disposed || !_connected) return;
    _dirty = true;
    if (!_sending) unawaited(_send());
    _window
      ..show(overlay && lyricsAvailable)
      ..refresh();
  }

  Future<void> _send() async {
    _sending = true;
    try {
      while (_dirty && !_disposed) {
        _dirty = false;
        final current = state();
        final signature = jsonEncode({
          ...current,
          'position': (current['position'] as int) ~/ 500000,
        });
        if (signature == _signature) continue;
        await channel.invokeMethod<void>('state', current);
        _signature = signature;
      }
    } catch (_) {
      if (!_disposed) {
        error = tr('系统控制或桌面歌词更新失败；普通播放仍可用。');
        notifyListeners();
      }
    } finally {
      _sending = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _positionSave?.cancel();
    _window.dispose();
    player.removeListener(_changed);
    player.engine.status.removeListener(_changed);
    player.engine.removeListener(_moved);
    _videoEvents?.removeListener(_videoChanged);
    _fontEvents?.removeListener(_changed);
    _video?.progress.removeListener(_moved);
    channel.setMethodCallHandler(null);
    unawaited(channel.invokeMethod<void>('dispose').catchError((Object _) {}));
    super.dispose();
  }
}
