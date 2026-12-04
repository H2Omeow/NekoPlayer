import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../diagnostics/crash_log.dart';

const _windowsDecoders = 'd3d11va,d3d11va-copy';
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
        ? const VideoControllerConfiguration(hwdec: _windowsDecoders)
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
