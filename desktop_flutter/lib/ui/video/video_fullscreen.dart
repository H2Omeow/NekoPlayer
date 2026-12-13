import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 视频全屏。为 true 时外壳只保留内容区（不画侧栏、队列和底部播放条），
/// 窗口本身也切成无边框全屏。
///
/// 以前的「全屏」只是让视频铺满内容区：侧栏和播放条还在，
/// 而且它们会跟着视频帧率每帧重绘一遍。
final videoFullscreen = ValueNotifier<bool>(false);

const _desktop = MethodChannel('top.nekoh2o/desktop');

Future<void> setVideoFullscreen(bool value) async {
  if (videoFullscreen.value == value) return;
  videoFullscreen.value = value;
  try {
    await _desktop.invokeMethod<void>('setFullscreen', value);
  } on MissingPluginException {
    // 没有原生实现（测试环境或旧版启动器）：只在窗口内铺满
  } on PlatformException {
    // 原生端失败同样退回到窗口内铺满
  }
}
