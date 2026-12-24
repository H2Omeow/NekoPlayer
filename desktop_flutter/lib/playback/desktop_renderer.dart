import 'dart:io';

import 'package:flutter/foundation.dart';

/// Windows 图形渲染器。
///
/// 软件默认用 Skia：Flutter 在 Windows 上用了多年的渲染器，不做多重采样，静态内容会被
/// 缓存。Flutter 3.47 自己默认的 Impeller 每帧都以 4 倍多重采样重绘整个窗口，在
/// i5-6500 上实测 4K 窗口画一帧要 11.9 毫秒，Skia 是 6.7 毫秒，放视频时差得更多。
///
/// 渲染器必须在引擎启动前决定：这里把选择写进 `%LOCALAPPDATA%\NekoPlayer\renderer`
/// （和窗口尺寸放在一起），由原生启动器（windows/runner/main.cpp）在启动时读取，
/// 所以改完要重启才生效。
enum DesktopRenderer { skia, impeller }

/// 下次启动要用的渲染器（设置里的选择）。
final desktopRenderer = ValueNotifier<DesktopRenderer>(DesktopRenderer.skia);

/// 本次启动实际在用的渲染器。
DesktopRenderer runningRenderer = DesktopRenderer.skia;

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
    final renderer = value.startsWith('impeller')
        ? DesktopRenderer.impeller
        : DesktopRenderer.skia;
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
  if (value == DesktopRenderer.impeller) {
    await file.parent.create(recursive: true);
    await file.writeAsString('impeller');
  } else if (await file.exists()) {
    await file.delete();
  }
}
