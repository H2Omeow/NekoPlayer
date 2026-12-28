import 'dart:ffi' show Abi;

/// 当前程序的 CPU 架构，枚举名就是发布包文件名里的写法。
///
/// 按程序本身算，不跟着系统变：ARM 版 Windows 上模拟运行的 x64 安装仍然是 [x64]。
enum CpuArchitecture {
  x64('amd64'),
  arm64('aarch64'),
  x86('i686'),
  arm('armv7l');

  const CpuArchitecture(this.machine);

  /// 系统里常见的写法，如 `aarch64`。
  final String machine;

  static CpuArchitecture of(Abi abi) => switch (abi) {
    Abi.windowsArm64 || Abi.linuxArm64 || Abi.macosArm64 => arm64,
    Abi.windowsIA32 || Abi.linuxIA32 => x86,
    // Dart 没有 windowsArm 这个常量，32 位 ARM 的 Windows 移植版沿用 linuxArm 的编号。
    Abi.linuxArm => arm,
    _ => x64,
  };

  static final CpuArchitecture current = of(Abi.current());
}
