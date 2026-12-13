import 'dart:io';

import 'package:flutter/foundation.dart';

/// Windows 图形渲染器。
///
/// Flutter 3.47 在 Windows 上默认用 Impeller：没有光栅缓存，每帧都以 4 倍多重采样
/// 重绘整个窗口。播放视频时界面要跟着视频帧率重绘，在核显上显卡负担可能偏高。
/// Skia 是 Flutter 在 Windows 上用了多年的渲染器，不做多重采样，静态内容会被缓存。
///
/// 渲染器必须在引擎启动前决定：这里把选择写进 `%LOCALAPPDATA%\NekoPlayer\renderer`
/// （和窗口尺寸放在一起），由原生启动器（windows/runner/main.cpp）在启动时读取，
/// 所以改完要重启才生效。
enum DesktopRenderer { impeller, skia }

/// 下次启动要用的渲染器（设置里的选择）。
final desktopRenderer = ValueNotifier<DesktopRenderer>(
  DesktopRenderer.impeller,
);

/// 本次启动实际在用的渲染器。
DesktopRenderer runningRenderer = DesktopRenderer.impeller;

File? _preferenceFile() {
  if (!Platform.isWindows) return null;
  final root = Platform.environment['LOCALAPPDATA'];
  if (root == null || root.isEmpty) return null;
  return File('$root\\NekoPlayer\\renderer');
}

Future<void> loadDesktopRenderer() async {
  final file = _preferenceFile();
  if (file == null) return;
  try {
    if (!await file.exists()) return;
    final value = (await file.readAsString()).trim();
    final renderer = value.startsWith('skia')
        ? DesktopRenderer.skia
        : DesktopRenderer.impeller;
    desktopRenderer.value = renderer;
    runningRenderer = renderer;
  } catch (_) {
    // 读不到就按默认处理，和启动器的行为一致
  }
}

Future<void> setDesktopRenderer(DesktopRenderer value) async {
  final file = _preferenceFile();
  if (file == null) return;
  desktopRenderer.value = value;
  if (value == DesktopRenderer.skia) {
    await file.parent.create(recursive: true);
    await file.writeAsString('skia');
  } else if (await file.exists()) {
    await file.delete();
  }
}
