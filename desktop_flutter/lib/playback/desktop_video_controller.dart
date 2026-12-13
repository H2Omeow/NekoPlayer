import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../diagnostics/crash_log.dart';

const _windowsDecoders = 'd3d11va,d3d11va-copy';
const _compatKey = 'video_output_compat';

/// Windows「视频兼容模式」。默认关闭：画面走零拷贝共享纹理（GPU 直接交给界面）。
/// 个别显卡驱动下共享纹理会黑屏，打开后改为把画面读回内存再交给界面，
/// 能显示但更耗资源。只影响之后新打开的视频。仍然是硬件解码。
final videoOutputCompat = ValueNotifier<bool>(false);

Future<void> loadVideoOutputCompat() async {
  if (!Platform.isWindows) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    videoOutputCompat.value = prefs.getBool(_compatKey) ?? false;
  } catch (_) {
    // 读不到就用默认值
  }
}

Future<void> setVideoOutputCompat(bool value) async {
  videoOutputCompat.value = value;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(_compatKey, value);
}
const _hardwareSurfaceFailures = {
  'Initializing texture for hardware decoding failed.',
  'Mapping hardware decoded surface failed.',
};

VideoController createDesktopVideoController(
  Player player, {
  required void Function() onOutputError,
}) {
  final controller = VideoController(
    player,
    configuration: Platform.isWindows
        ? VideoControllerConfiguration(
            hwdec: _windowsDecoders,
            forcePixelTransfer: videoOutputCompat.value,
          )
        : const VideoControllerConfiguration(),
  );
  final native = player.platform;
  if (!Platform.isWindows || native is! NativePlayer) return controller;

  void textureChanged() {
    final id = controller.id.value;
    if (id != null && id < 0) onOutputError();
  }

  controller.id.addListener(textureChanged);
  var triedCopyBack = false;
  final logs = player.stream.log.listen((entry) async {
    // mpv can still report a successful render call when the GPU renderer
    // cannot import the decoder's surface. Retry that path once with copy-back.
    if (triedCopyBack || !_hardwareSurfaceFailures.contains(entry.text)) return;
    triedCopyBack = true;
    try {
      if (await native.getProperty('hwdec') == _windowsDecoders) {
        CrashLog.warn('mpv-video', 'Retrying D3D11 decoding with copy-back.');
        await native.setProperty('hwdec', 'd3d11va-copy');
      }
    } catch (error, stack) {
      CrashLog.error(
        'mpv-video',
        'D3D11 copy-back retry failed',
        error: error,
        stack: stack,
      );
    }
  });
  native.release.add(() async {
    controller.id.removeListener(textureChanged);
    await logs.cancel();
  });
  return controller;
}
