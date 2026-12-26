import 'dart:ffi' show Abi;

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/cpu_architecture.dart';

void main() {
  test('按程序的 ABI 判断架构', () {
    expect(CpuArchitecture.of(Abi.windowsX64), CpuArchitecture.x64);
    expect(CpuArchitecture.of(Abi.windowsArm64), CpuArchitecture.arm64);
    expect(CpuArchitecture.of(Abi.windowsIA32), CpuArchitecture.x86);
    expect(CpuArchitecture.of(Abi.linuxX64), CpuArchitecture.x64);
    expect(CpuArchitecture.of(Abi.linuxArm64), CpuArchitecture.arm64);
    expect(CpuArchitecture.of(Abi.linuxIA32), CpuArchitecture.x86);
    expect(CpuArchitecture.of(Abi.linuxArm), CpuArchitecture.arm);
  });
}
