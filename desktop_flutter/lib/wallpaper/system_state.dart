import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// 系统这时候不该放视频壁纸：开着省电模式，或者前面有别的全屏程序（游戏、放映）把窗口挡住了。
bool systemWantsQuiet() {
  try {
    if (Platform.isWindows) return _windowsSaver() || _windowsFullscreen();
    if (Platform.isLinux) {
      return File('/sys/firmware/acpi/platform_profile').readAsStringSync().trim() == 'low-power';
    }
  } on Object {
    // 有的电脑没有这一项
  }
  return false;
}

/// SYSTEM_POWER_STATUS 共 12 字节，第 4 个字节是 1 时省电模式开着。
bool _windowsSaver() => using((arena) {
  final status = arena<Uint8>(12);
  final read = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GetSystemPowerStatus');
  return read(status) != 0 && status[3] == 1;
});

/// 2 是有全屏程序，3 是全屏游戏。
bool _windowsFullscreen() => using((arena) {
  final state = arena<Int32>();
  final read = DynamicLibrary.open('shell32.dll')
      .lookupFunction<Int32 Function(Pointer<Int32>), int Function(Pointer<Int32>)>('SHQueryUserNotificationState');
  return read(state) == 0 && (state.value == 2 || state.value == 3);
});
