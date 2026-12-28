import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../diagnostics/mpv_logging.dart';
import '../../playback/desktop_video_controller.dart';

/// 播放器实例和它的画面。
///
/// 播放页只认这三样东西，所以界面测试和截图可以换成假的播放器，不需要本机装有播放内核。
class VideoSurface {
  const VideoSurface({required this.player, required this.ready, required this.view});

  final Player player;

  /// 视频输出就绪（纹理已创建）后完成；初始化失败时以错误结束。
  final Future<void> ready;

  /// 画面本身，不带任何控制条。
  final Widget view;
}

/// 音量面板要用到的几样；点播和直播各有一份。
abstract interface class VolumeOwner {
  double get volume;
  void setVolume(double value);

  /// 开始和结束拖音量滑块。
  void holdVolume();
  void releaseVolume();
}

typedef VideoSurfaceFactory = VideoSurface Function({required VoidCallback onOutputError});

/// 正式使用的播放器：libmpv + 桌面端的视频输出（Windows 默认硬件解码、零拷贝）。
VideoSurface createVideoSurface({required VoidCallback onOutputError}) {
  final player = Player(
    configuration: const PlayerConfiguration(bufferSize: 32 * 1024 * 1024, logLevel: mpvLogConfigurationLevel),
  );
  final controller = createDesktopVideoController(player, onOutputError: onOutputError);
  return VideoSurface(
    player: player,
    ready: controller.platform.future,
    view: Video(controller: controller, fit: BoxFit.contain, controls: (_) => const SizedBox.shrink()),
  );
}
