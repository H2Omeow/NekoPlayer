# 32 位引擎重编套件

Flutter 官方不提供 32 位桌面引擎。这里是编出它们所用的补丁、配置和脚本，对应 Flutter 3.47.7 / Dart 3.13.5。
只是打包 NekoPlayer 的话用不到这里，拿现成的引擎包即可（见 `docs/LEGACY_SUPPORT.md`）。

| 目标 | 引擎产物 | Dart 代码 |
|---|---|---|
| windows-arm | `flutter_windows.dll` + ANGLE + libmpv | 提前编译（AOT） |
| windows-x86 | 同上 | 运行时编译（JIT release） |
| linux-arm | `libflutter_linux_gtk.so` | 提前编译（AOT） |
| linux-x86 | 同上 | 运行时编译（JIT release） |

Dart 没有 x86 的提前编译器，所以 x86 版带的是 `kernel_blob.bin`，由引擎边跑边编。

## 目录

| 路径 | 内容 |
|---|---|
| `patches/` | 对上游源码的改动 |
| `overlay/` | 放进引擎源码树的文件：运行时加载 ANGLE 的代码、几个依赖的 `BUILD.gn` |
| `args/` | 六份 GN 编译配置模板 |
| `toolchain/` | 让 llvm-mingw 编过引擎的参数转换器和头文件垫片 |
| `libmpv/` | 32 位 Windows 的 libmpv（LGPL）编译脚本 |
| `scripts/` | 下面用到的脚本 |
| `tests/` | 小测试程序：A32 指令、Dart 运行时、未对齐读写、ANGLE、Flutter 引擎 |
| `sources.tsv` | 所有源码的仓库和提交号 |

## 重编步骤

在 Linux x64 上做（当时用的是 Ubuntu 24.04，2 核约需几个小时，磁盘约 40 GB）。所有东西放在 `NEKO32_ROOT`，默认 `~/neko32`。

需要的软件包：`clang lld llvm ninja-build generate-ninja meson nasm pkg-config python3 g++-arm-linux-gnueabihf g++-i686-linux-gnu`。

1. **源码**：`scripts/fetch.sh`。另外几样不在清单里，要自己准备：
   - `tc/`：解压 [llvm-mingw](https://github.com/mstorsjo/llvm-mingw/releases) 20261020 的 `ucrt-ubuntu-22.04-x86_64` 包；
   - `$ENGINE/flutter/third_party/vulkan-deps/{glslang,spirv-cross,spirv-headers,spirv-tools,vulkan-headers}/src`：KhronosGroup 的同名仓库，当时用的是 2026-12-26 的主分支；
   - `src/sdk/third_party/perfetto/src`：google/perfetto；
   - `eng/winrt/pkg2/include`：C++/WinRT 头文件。用 NuGet 包 `Microsoft.Windows.CppWinRT` 3.0.260818.1 的 `cppwinrt.exe`，从 windows-rs 自带的 `Windows.winmd` 生成。
2. **准备**：`scripts/setup.sh`，打补丁、建链接、编译参数转换器。
3. **gen_snapshot**（只有 ARM 需要）：
   ```
   python3 scripts/gen_dart.py gensnapshot-windows-arm $NEKO32_ROOT/dart32/out/gen-windows && ninja -C $NEKO32_ROOT/dart32/out/gen-windows
   python3 scripts/gen_dart.py gensnapshot-linux-arm   $NEKO32_ROOT/dart32/out/gen-linux   && ninja -C $NEKO32_ROOT/dart32/out/gen-linux
   ```
   目标后面加 `-winhost` 得到在 Windows 上运行的版本，输出目录相应叫 `gen-windows-winhost`。
4. **核心快照**（只有 x86 需要）：编 `gensnapshot-linux-x64`，然后
   ```
   gen_snapshot --snapshot_kind=core --enable_mirrors=false --snapshot_data=eng/snap/isolate_snapshot.bin \
     --snapshot_text=eng/snap/isolate_snapshot_instructions.bin platform_strong.dill
   ```
   `platform_strong.dill` 在 Flutter SDK 的 `bin/cache/artifacts/engine/common/flutter_patched_sdk_product/`，也要复制一份到 `eng/snap/`。
5. **ANGLE**（Windows）：`scripts/configure.sh angle-arm`，再按提示运行 ninja。x86 同理。
6. **引擎**：`scripts/configure.sh windows-arm`（或另外三个目标），再按提示运行 ninja。
   Linux 目标的系统库在 `$NEKO32_ROOT/u18-armhf` 和 `u18-i386`：debootstrap 装的 Ubuntu 18.04，
   加上 `libgtk-3-dev libepoxy-dev libegl1-mesa-dev libfontconfig1-dev`。里面 `/usr/lib` 下的绝对链接要改成相对链接，
   否则链接器会退回去用静态库。`desktop_flutter/tool/linux_sysroot.py` 生成的目录内容相近，但没试过用它编引擎。
7. **libmpv**（Windows）：`libmpv/build_libmpv.sh arm`，x86 同理。Linux 用发行版自带的 libmpv。
8. **解码器**：`desktop_flutter/tool/build_decoder.py`，`--work-directory $NEKO32_ROOT/w32/decoder`。
9. **打包**：`scripts/package.sh windows-arm 输出目录`。

能访问 googlesource.com 的话，也可以用官方的 `gclient sync` 取源码，再打 `patches/` 里的 flutter、dart-sdk、skia 三个补丁并放入 `overlay/flutter/third_party/angle`。
这条路没有试过；`flutter.patch` 里对 `libjpeg-turbo/BUILD.gn` 的改动只适合清单里的 libjpeg-turbo 2.1.5.1，走这条路要去掉。

## 主要改动和原因

- **Windows ARM32 的 ABI 编号**：`kWindowsArm = kLinuxArm`。两者的类型大小和对齐相同，这样官方的 Dart 前端和平台库不用改。唯一的差别是 `WChar` 是 2 字节。
- **`VFPv3_D16`**：Dart 没有把 D16–D31 记为“调用 C 函数后会失效”，留在里面的小数会被改掉，所以 Windows ARM32 也只用前 16 个浮点寄存器。
- **内存复制不用 `ldm`/`stm`**：Windows 上 A32 的这两条指令地址没对齐就报错，64 位 Linux 内核也可能这样。
- **ANGLE 改为运行时加载**：从程序目录加载 `libEGL.dll` 和 `libGLESv2.dll`。系统默认的 Direct3D 11 设备是微软的软件设备、建不出设备或加载失败时，自动用 CPU 渲染。
  环境变量 `NEKOPLAYER_SOFTWARE_RENDERING`：`0` 强制用显卡，其他值强制用 CPU。
- **Skia 段落高度**：系统没有后备字体时，空文本的高度会变成无穷大，整页空白。
- **x86 要开 SSE2**：Linux 上 Clang 默认不开，`toolchain/linux/clang` 里补上了。
- **x86 的 JIT release**：关闭断言；内核快照直接嵌进引擎库。
- **Linux 软件渲染**：`FLUTTER_LINUX_RENDERER=software` 时关掉 Impeller，否则一画文字就崩溃。
- **snapshot 哈希**：引擎和 gen_snapshot 都必须是 `0451907c2eaa8467e848c0067bfe8ed4`，换 Dart 版本时两边一起改。

## 验证到什么程度

`configure.sh`、`gen_dart.py`、`package.sh` 重跑后和当时的产物一致，补丁都能打到干净源码上，`fetch.sh` 抽了几个仓库试过。
`setup.sh` 是事后按实际目录整理的，还没有从零完整跑过一遍，头一次用时留意报错。
