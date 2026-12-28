import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../diagnostics/crash_log.dart';
import '../playback/desktop_video_controller.dart';
import 'system_state.dart';
import 'wallpaper_library.dart';

/// 正在看视频（B 站视频或 MV）。主界面在播放状态变化时更新它。
final watchingVideo = ValueNotifier<bool>(false);

/// 视频壁纸现在能不能动。
///
/// Windows 上任何一处在动都会重画整个窗口，所以看不见、要省电、正在看视频时都停下。
class WallpaperMotion extends ChangeNotifier {
  WallpaperMotion({required this.covers, required this.covered, bool Function()? quiet})
    : _quiet = quiet ?? systemWantsQuiet {
    watchingVideo.addListener(notifyListeners);
    covers.addListener(notifyListeners);
    _window = AppLifecycleListener(onHide: () => _show(false), onShow: () => _show(true));
    _check();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _check());
  }

  /// 有页面盖满了整个窗口，壁纸看不见；变了由 [covers] 通知。
  final bool Function() covered;
  final Listenable covers;
  final bool Function() _quiet;
  late final AppLifecycleListener _window;
  late final Timer _timer;
  bool _shown = true;
  bool _quietNow = false;

  bool get allowed => _shown && !_quietNow && !watchingVideo.value && !covered();

  void _show(bool shown) {
    if (_shown == shown) return;
    _shown = shown;
    if (shown) _check();
    notifyListeners();
  }

  void _check() {
    if (!_shown) return;
    final quiet = _quiet();
    if (quiet == _quietNow) return;
    _quietNow = quiet;
    notifyListeners();
  }

  @override
  void dispose() {
    watchingVideo.removeListener(notifyListeners);
    covers.removeListener(notifyListeners);
    _window.dispose();
    _timer.cancel();
    super.dispose();
  }
}

/// 放视频壁纸的那一个播放器。测试里换成假的。
abstract interface class WallpaperPlayback {
  Widget get view;

  /// 第一帧画出来了。
  Future<void> get started;
  void play();
  void pause();
  void dispose();
}

typedef WallpaperPlaybackFactory =
    WallpaperPlayback Function(
      String path, {
      required Size size,
      required int fps,
      required VoidCallback onFailed,
    });

/// 视频壁纸。[still] 是不能放时显示的静止画面，一直垫在下面。
class VideoWallpaper extends StatefulWidget {
  const VideoWallpaper({
    super.key,
    required this.path,
    required this.width,
    required this.height,
    required this.options,
    required this.covers,
    required this.covered,
    this.quiet = systemWantsQuiet,
    required this.still,
    required this.overlay,
    this.create = _KitPlayback.new,
  });

  final String path;
  final int width;
  final int height;
  final WallpaperVideoOptions options;

  /// 见 [WallpaperMotion]。
  final Listenable covers;
  final bool Function() covered;
  final bool Function() quiet;
  final Widget still;

  /// 盖在视频上的颜色，让上面的文字看得清。[still] 自己已经带了。
  final Color overlay;
  final WallpaperPlaybackFactory create;

  /// 按 [limit] 缩小，不放大；两边都要是偶数。
  static Size fit(int width, int height, int limit) {
    if (width <= 0 || height <= 0) return Size(limit * 16 / 9, limit.toDouble());
    final scale = min(1.0, limit / min(width, height));
    double even(double value) => max(2, (value / 2).round() * 2).toDouble();
    return Size(even(width * scale), even(height * scale));
  }

  @override
  State<VideoWallpaper> createState() => _VideoWallpaperState();
}

class _VideoWallpaperState extends State<VideoWallpaper> {
  late final _motion = WallpaperMotion(covers: widget.covers, covered: widget.covered, quiet: widget.quiet);
  WallpaperPlayback? _playback;
  bool _started = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _motion.addListener(_moved);
    _follow();
  }

  void _moved() {
    if (mounted) setState(_follow);
  }

  @override
  void didUpdateWidget(VideoWallpaper old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.options != widget.options) {
      _close();
      _failed = false;
    }
    _follow();
  }

  @override
  void dispose() {
    _motion.dispose();
    _close();
    super.dispose();
  }

  void _close() {
    _playback?.dispose();
    _playback = null;
    _started = false;
  }

  void _follow() {
    if (_failed) return;
    if (!_motion.allowed) return _playback?.pause();
    if (_playback == null) {
      final playback = _playback = widget.create(
        widget.path,
        size: VideoWallpaper.fit(widget.width, widget.height, widget.options.height),
        fps: widget.options.fps,
        onFailed: _fail,
      );
      unawaited(
        playback.started.then((_) {
          if (mounted && identical(_playback, playback)) setState(() => _started = true);
        }, onError: (Object _) {}),
      );
      return;
    }
    _playback!.play();
  }

  void _fail() {
    if (!mounted) return;
    setState(() {
      _failed = true;
      _close();
    });
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.still,
      if (_playback case final playback?)
        // 还没有画面时先藏着，不然会黑一下
        Opacity(
          opacity: _started ? 1 : 0,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(color: widget.overlay),
            child: playback.view,
          ),
        ),
    ],
  );
}

class _KitPlayback implements WallpaperPlayback {
  _KitPlayback(this.path, {required Size size, required this.fps, required this.onFailed}) {
    _controller = VideoController(
      _player,
      configuration: VideoControllerConfiguration(
        // 限帧率在内存里做，要解码后拷回来；画面小，拷得起
        hwdec: Platform.isWindows ? 'd3d11va-copy' : 'auto-copy',
        width: size.width.toInt(),
        height: size.height.toInt(),
        forcePixelTransfer: videoOutputCompat.value,
      ),
    );
    _controller.id.addListener(_textureChanged);
    unawaited(_open().catchError(_broken));
  }

  final String path;
  final int fps;
  final VoidCallback onFailed;
  final _player = Player(configuration: const PlayerConfiguration(muted: true, bufferSize: 8 * 1024 * 1024));
  late final VideoController _controller;
  bool _wanted = true;
  bool _closed = false;
  Timer? _check;

  Future<void> _open() async {
    final native = _player.platform;
    if (native is NativePlayer) {
      for (final (name, value) in [
        ('aid', 'no'),
        ('sid', 'no'),
        ('loop-file', 'inf'),
        // 输出大小已经按比例算好，差一两个像素时不留黑边
        ('keepaspect', 'no'),
        ('vf', 'lavfi=[fps=$fps]'),
      ]) {
        await native.setProperty(name, value);
      }
    }
    if (_closed) return;
    await _player.open(Media(File(path).absolute.path), play: _wanted);
    _check = Timer(const Duration(seconds: 6), () => unawaited(_verify().catchError((Object _) {})));
  }

  /// 帧率没限住就不放了，不然整个窗口会一直满速重画。
  Future<void> _verify() async {
    final native = _player.platform;
    if (_closed || !_wanted || native is! NativePlayer) return;
    final real = double.tryParse(await native.getProperty('estimated-vf-fps')) ?? 0;
    if (real <= fps * 1.5) return;
    CrashLog.warn('wallpaper', 'Frame limit $fps not applied (got $real); showing a still picture.');
    if (!_closed) onFailed();
  }

  void _broken(Object error, StackTrace stack) {
    if (_closed) return;
    CrashLog.error('wallpaper', 'Video wallpaper failed', error: error, stack: stack);
    onFailed();
  }

  void _textureChanged() {
    if ((_controller.id.value ?? 0) < 0 && !_closed) onFailed();
  }

  @override
  Future<void> get started => _controller.waitUntilFirstFrameRendered;

  @override
  Widget get view => IgnorePointer(
    child: Video(
      controller: _controller,
      fit: BoxFit.cover,
      fill: Colors.transparent,
      controls: (_) => const SizedBox.shrink(),
      // 看不见时由 [WallpaperMotion] 管；壁纸不该让屏幕一直亮着
      pauseUponEnteringBackgroundMode: false,
      wakelock: false,
    ),
  );

  @override
  void play() => _set(true);
  @override
  void pause() => _set(false);

  void _set(bool wanted) {
    if (_closed || _wanted == wanted) return;
    _wanted = wanted;
    unawaited((wanted ? _player.play() : _player.pause()).catchError((Object _) {}));
  }

  @override
  void dispose() {
    _closed = true;
    _check?.cancel();
    _controller.id.removeListener(_textureChanged);
    unawaited(_player.dispose().catchError((Object _) {}));
  }
}
