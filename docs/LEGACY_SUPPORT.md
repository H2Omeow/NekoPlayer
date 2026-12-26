# 旧系统和 32 位支持

这里写明目标、现状、用法、原因、已知问题和待办，接手的人看这一份就够。
截至 2026-12-27，对应分支 `legacy_support`，基于 `main` 的 df3d324（v2.0.0）。

## 1. 目标和现状

要支持这些系统：

- **Windows 10 ARM32**：目标设备是刷了 Windows 10 build 15035 的小米平板 1。这是 Win10，不是 Windows RT。
- 32 位 x86 的 Windows 和 Linux，ARM32 的 Linux。
- 安卓 5–6 和安卓 4.4。

| 目标 | 代码 | 引擎 | 实际跑过没有 |
|---|---|---|---|
| Windows x86 | 完成 | 编好 | 在 Wine 里跑通：界面、导入、放歌、全屏播放页、退出；显卡渲染和 CPU 渲染都正常 |
| Windows ARM32 | 完成 | 编好 | 在 ARM32 版 Wine 里跑通，只验证了 CPU 渲染；指令测试已在 15035 虚拟机里通过，**程序本身还没上过真系统**，见第 5 节 |
| Linux ARM32 | 完成 | 编好 | 在模拟的 ARM32 Ubuntu 24.04 里跑通：界面、导入、放歌；两种渲染都正常 |
| Linux x86 | 完成 | 编好 | 在 32 位 Ubuntu 18.04 里跑通：界面、导入、放歌、退出；两种渲染都正常（mpv 太旧，测试时补了两个函数，见第 6 节） |
| 安卓 5–6 | 完成 | 不需要 | **没编译过，也没运行过** |
| 安卓 4.4 | 完成 | 不需要 | **没编译过，也没运行过**；字节码改写部分有测试 |

以上都没有在真实设备上试过。

## 2. 分支上的提交

| 提交 | 内容 |
|---|---|
| a5a8caf | 本地库、解码器、产物检查和打包脚本认识四个 32 位目标 |
| 2bf6e30 | 桌面更新器按 CPU 架构选安装包 |
| 47b100b、1fd37fc | 32 位 Windows 的交叉编译脚本，以及跑通所需的修正 |
| 0704ce7 | 安卓 5–6 |
| **166ee05** | **修正 mpv 标志位只分配 1 字节的问题，64 位 Windows 也可能中招，建议尽早合进 `main`** |
| daaecca | 安卓 4.4 专用包 |
| e77246a | 32 位 x86 Windows |
| 9d7d248 | 32 位 Linux |
| ec7ac25 | `tools/engine32`：重编引擎用的补丁和脚本 |
| 28498fe | 在 x64 机器上也能打出其他架构的 rpm |
| 本文件所在的最后一次提交 | 根据 15035 的实测结果，修正显卡判断和内存复制，见第 5 节 |

166ee05 的细节：media_kit 给 `MPV_FORMAT_FLAG` 分配了 1 字节，而 mpv 会读 4 字节。后面 3 字节是堆里的随机内容，
于是 `pause=false` 可能被当成 `true`：界面显示在播放，但没有声音。

## 3. 桌面 32 位

### 原理

Flutter 工具不支持 32 位桌面，但 Dart 的中间代码和资源文件与处理器无关。所以流程是：

1. 先正常编一个 64 位正式版，得到 `app.dill` 和 `data/`；
2. ARM：用引擎包里的 `gen_snapshot` 把 `app.dill` 编成 32 位机器码。
   x86：Dart 没有 x86 的提前编译器，改为从源码编一份 `kernel_blob.bin`，由引擎边跑边编；
3. 用 CMake 编程序外壳、插件和本地库，和引擎包拼到一起，再检查产物。

### 引擎包

现有四个压缩包：`engine-windows-arm.tar.xz`、`engine-windows-x86.tar.xz`、`engine-linux-arm.tar.xz`、`engine-linux-x86.tar.xz`。
以第 10 节的校验值为准，更早发出的同名文件是旧版。
解开后各是一个目录，里面有引擎、头文件、解码器和许可证；Windows 的还有 libmpv、ANGLE 和 C++/WinRT 头文件；ARM 的还有 `gen_snapshot`。
它们没有放进 Git，存放位置还没定。

### 编 Windows 版

在 Linux 或 WSL 上，需要 `cmake ninja-build patch python3`，llvm-mingw 要在 `PATH` 里：

```bash
cd desktop_flutter
python3 tool/prepare_windows.py toolchain
python3 tool/build_windows_32.py windows-arm --engine 引擎包目录 \
  --kernel .dart_tool/flutter_build/<哈希>/app.dill --data build/windows/x64/runner/Release/data
python3 tool/build_windows_32.py windows-x86 --engine 引擎包目录 --data build/windows/x64/runner/Release/data
python3 tool/package_release.py windows-arm --bundle build/windows/arm/runner/Release
python3 tool/package_release.py windows-x86 --bundle build/windows/x86/runner/Release --portable
```

- `app.dill` 必须来自 **Windows** 的 64 位正式版，`flutter_build` 下可能有几个哈希目录，取最新的那个。
- x86 不用给 `--kernel`，脚本会用 `PATH` 里的 Flutter SDK 自己编；`.dart_tool` 必须是同一次 64 位构建留下的。
- 在 Windows 上编过之后把工程拿到 WSL 里用时，`.flutter-plugins-dependencies` 和 `package_config.json` 里是 Windows 路径，需要在 WSL 里重新 `flutter pub get`。
- 脚本也写了在 Windows 本机运行的分支，**没有试过**。
- ARM32 只出 ZIP，因为 Inno Setup 的安装程序是 x86 的。x86 的安装包分支（不加 `--portable`）没有试过。

### 编 Linux 版

在 64 位 Linux 上，需要 `clang lld llvm cmake ninja-build pkg-config`：

```bash
python3 tool/linux_sysroot.py linux-arm ~/sysroots/linux-arm
python3 tool/build_linux_32.py linux-arm --engine 引擎包目录 --sysroot ~/sysroots/linux-arm \
  --kernel .dart_tool/flutter_build/<哈希>/app.dill --data build/linux/x64/release/bundle/data
python3 tool/package_release.py linux-arm --bundle build/linux/arm/release/bundle
```

- 这里的 `app.dill` 必须来自 **Linux** 的 64 位正式版，和 Windows 的不能混用。
- `linux_sysroot.py` 只下载解包 Ubuntu 18.04 的开发库，不需要 root 和模拟器，几十 MB。
- x86 把 `linux-arm` 换成 `linux-x86`，不用给 `--kernel`。
- 成品要求 glibc 2.27 和 mpv 0.29 以上，也就是 Debian 10、Ubuntu 20.04 或更新。Ubuntu 18.04 的 mpv 是 0.27，窗口出不来。ARM 版要求 ARMv7 加 NEON（树莓派 2 及以后）。
- 解码器：`tool/build_decoder.py linux-arm --linux-sysroot ~/sysroots/linux-arm`。引擎包里已经带了编好的。
- deb、rpm 和 tar.gz 都能打出来，但没有实际安装过。`.deb` 依赖里的 `libgtk-layer-shell0` 在 Debian 10 上没有，那里只能用 tar.gz。

### 运行时开关

| 环境变量 | 作用 |
|---|---|
| `NEKOPLAYER_SOFTWARE_RENDERING`（Windows） | `0` 强制用显卡，其他值强制用 CPU。不设时自动判断：系统默认给的 Direct3D 11 设备是 `Microsoft Basic Render Driver`，或者建不出设备，就用 CPU |
| `FLUTTER_LINUX_RENDERER=software`（Linux） | 用 CPU 渲染。官方引擎这样会崩溃，我们的引擎修好了 |

### 和 64 位版的差别

- 32 位 Windows 版没有内嵌 WebView2，动态歌词会退回用浏览器打开，网页登录窗口不可用。ARM32 的 Windows 没有 WebView2；x86 有，可以考虑接上。
- x86 版首次启动要现场编译代码，启动更慢、内存占用更高，程序目录约 170 MB。

## 4. 安卓

**5–6**：`minSdk` 从 24 降到 21。主要改动是悬浮窗和电池权限在 6.0 以前视为已授予、WebView 错误走旧回调、
替换 API 23/24 的方法，以及给 7.1 及以下补上 Let's Encrypt 的根证书（`LegacyTls.kt`）。普通安装包就包含这些。

**4.4**：单独的包，`./gradlew assembleRelease -Pkitkat`。做法是编译时改写字节码，把 5.0 才有的类和方法换成 `app/src/kitkat` 里的替代，
库的源码不动。原理、限制和升级库以后怎么检查，见 `kitkat/README.md`。不加 `-Pkitkat` 时这些都不参与构建。

已经验证的：改写器的 9 个测试；用它处理真实的 Compose graphics 模块后，剩下引用新接口的类都有版本判断；`-Pkitkat` 的 Gradle 接线在一个精简工程里能用。
没有验证的：整个 App 的编译和运行。之前的环境连不上 Google 的 Maven 仓库。

## 5. Windows ARM32：在 15035 上查到的情况

Dart 生成的是 A32（普通 ARM）指令，而 Windows ARM32 官方只要求支持 Thumb-2，这原本是最大的风险。
给同一台平板做驱动的会话已经帮忙在 15035 上测过，结果如下。

**指令测试通过了。** `a32test.exe` 在没改过的 15035 虚拟机（QEMU）里，单核和四核都是 `RESULT: PASS`：
长时间运算没有错，1000 次访问异常都能恢复，挂起线程时的状态也对。他们看了内核代码，线程切换和异常返回都会保留 A32 状态。
**真机还没跑**，要等机主配合。

**没对齐的地址会报错。** A32 的 `vldr`、`ldrd`、`ldm` 地址不是 4 的倍数时，系统报 `0x80000002`；同样的 Thumb 指令系统会自动修正，`ldr` 不受影响。

- C++ 部分编成 Thumb-2，不受影响，只需要看 Dart 生成的代码。
- Dart 只在复制 8 或 16 字节元素的数组时用 `ldm`，这类数组本来就对齐。写了 `tools/engine32/tests/align.dart` 专门测未对齐的情况，旧编译器也没有触发报错。
- 为保险起见，已经把这里改成 `ldr`/`str`，现在除了栈操作不再有 `ldm`。
- 测试用的 QEMU 默认不检查对齐，已经改成和真系统一样严格，在这个环境里重测了 NekoPlayer，没有问题。

**显卡目前只有软件渲染。** 平板的显卡会出现在列表里，但用户态驱动还没有，在它上面建设备会得到 `0x887A0004`；默认设备是 `Microsoft Basic Render Driver`。
引擎原来按“列表里的第一块显卡”判断，在这台平板上可能判断错，现在改为看默认设备。显卡驱动完成以后会自动改用显卡。

**系统文件**：`ucrtbase.dll`、`d3d11.dll`、`dxgi.dll`、`D3DCompiler_47.dll`、`DWrite.dll`、`msyh.ttc`、`segoeui.ttf` 都有。
没有 `vcruntime140.dll`、`msvcp140.dll`、`opengl32.dll`，我们的程序不依赖这三个。

**声音**：系统提示音能响，但驱动有杂音和卡顿，只有左声道，开始晚约 0.7 秒。在平板上听到这些现象时先别当成播放器的问题。

接下来：在 15035 虚拟机和平板上跑 `arm32-tests.zip`（双击 `run.cmd`，取回 `a32test.log` 和 `dart.log`），再跑 `NekoPlayer-v2.0.0-windows-arm-test.zip`。
打不开时，看 `%APPDATA%\top.nekoh2o\NekoPlayer\logs` 里的日志。

## 6. 已知问题和坑

1. **Linux 版关闭时偶发段错误**。发生在记录“干净退出”之后，不丢数据。64 位正式版 v2.0.0 也会这样，约二十次里出现过一次，不是移植带来的。暂不处理。
2. **安卓 4.4 的包先不要放进普通 Release**。2.0.0 及更早的版本更新时直接取发布里的第一个 `.apk`，会让所有人装上 4.4 专用包。
   等大多数人升到会区分安装包的版本以后再放。
3. **换 Flutter 版本就要重编引擎**。引擎和 `gen_snapshot` 按 Flutter 3.47.7 / Dart 3.13.5 编，快照哈希 `0451907c2eaa8467e848c0067bfe8ed4` 必须一致，否则启动时报快照不兼容。
4. **不要改用别处的 ucrtbase.dll**。测试时在程序目录放过微软的 UCRT，那是给 Wine 用的，不能随包分发，真实的 Windows 10 自带。
5. **libmpv 必须保持 LGPL**。32 位 Windows 的 libmpv 是自己编的，没有 Lua，所以日志里会有 `property not found ytdl` 和 `osc` 两行，不影响使用。
6. **x86 Windows 的 `d3dcompiler_47.dll`** 用系统自带的。缺了它显卡渲染会失败，可用上面的环境变量改用 CPU。
7. **Linux 上 mpv 低于 0.29 会没有窗口**。程序要用 `mpv_hook_add`，缺了它播放器初始化失败，首帧出不来。在 Ubuntu 18.04 测试时用一个小的替代库补上了这个函数和 `mpv_hook_continue`，没有放进包里。
8. `media_kit_video` 里把 `NULL` 当整数用，32 位上编译不过，已改。升级这个库时注意别丢。

## 7. 做过的测试

| 内容 | 结果 |
|---|---|
| 四个平台录下程序输出，测试曲为左 440 Hz、右 660 Hz | 频率正确，杂音占比不超过百万分之二，没有断音 |
| ARM32 Windows 的专业音效引擎，换三种预设 | 声音有变化，没有断音 |
| ARM32 Windows 的 Dart 运行时：27 项功能测试；64 位整数运算和 x64 对比；1001 项未对齐读写和数组复制 | 全过；输出一致 |
| ANGLE 单独测试（ARM32、x86） | 清屏、三角形、插值、`atan`、窗口画面都正确；ARM32 上借助了测试用的着色器编译器代理 |
| 插件虚拟机测试，两个 32 位 Windows 目标 | 全过 |
| `desktop_flutter/tool` 的 Python 测试 | 全过 |
| 新加的 Dart 测试（`cpu_architecture_test`、`update_checker_test` 等）和安卓单元测试 | **没有运行过**，当时没有 Flutter SDK 和 Android SDK |
| 联网功能：搜索、登录、在线播放、视频、下载、更新 | **没有测**，测试环境不能联网 |
| 动态歌词、系统媒体控制、托盘、密钥存储 | **没有测** |

测试包里的 Dart 部分是用第三方编译的 Dart SDK（dart-musl）生成的，因为当时下载不到官方 SDK。
它只适合测试，**正式发布要用官方 Flutter 编出的 `app.dill` 重新打包**。

## 8. 待办，建议按这个顺序

1. **跑现成的测试**：`cd desktop_flutter && flutter analyze && flutter test`；`python3 -m unittest discover -s tool -p "test_*.py"`；`./gradlew testDebugUnitTest`；`cd kitkat && ../gradlew test`。
2. **编译安卓包**：`./gradlew assembleRelease` 和 `./gradlew assembleRelease -Pkitkat`。4.4 需要 NDK 25.2.9519653。先解决编译问题，再用 `KitKatCheck` 查有没有漏掉的接口。
3. **在模拟器里跑**：API 19、21、23，32 位镜像即可。看能否启动、导入并播放本地歌曲、封面能否加载、登录页、设置页、横竖屏、后台播放和通知栏控制。4.4 重点看 Compose 界面有没有缺图或崩溃，以及 HTTPS 请求。
4. **用官方 Flutter 重新打四个桌面包**，按第 3 节的命令，再在真的 32 位 Windows 10 和树莓派上试。
5. **在 15035 虚拟机和平板上跑 NekoPlayer**，见第 5 节。
6. **决定 166ee05 是否单独合进 `main`**。
7. **发布流程**：引擎包放在哪里、`release.yml` 要不要加 32 位任务、发布哪些文件。文件名用 `NekoPlayer-v版本-windows-x86-setup.exe`、`…-windows-arm.zip`、`…-linux-arm.deb` 等，更新器按这个格式找。ARM32 Windows 的更新器会打开发布页，不会自动装。
8. **确认能用以后再改 README** 的支持列表，现在仍写安卓 7.0+。
9. 可选：给 x86 Windows 接上 WebView2；把 32 位 Linux 的包装到 Debian 或树莓派系统上试。

## 9. 目录索引

| 路径 | 内容 |
|---|---|
| `desktop_flutter/tool/build_windows_32.py`、`build_linux_32.py`、`bundle_32.py` | 32 位打包脚本和共用部分 |
| `desktop_flutter/tool/linux_sysroot.py` | 准备 32 位 Linux 的开发库 |
| `desktop_flutter/native/windows32/`、`linux32/` | 工具链文件、头文件垫片、插件补丁 |
| `tools/engine32/` | 重编引擎用的补丁、配置、脚本和说明 |
| `kitkat/`、`app/src/kitkat/`、`app/src/modern/` | 安卓 4.4 专用包 |
| `app/src/main/java/top/nekoh2o/player/data/net/LegacyTls.kt` | 旧安卓的根证书 |

## 10. 引擎包和测试包

| 文件 | SHA-256 |
|---|---|
| `engine-windows-arm.tar.xz` | `7ff9c3d305b18af45fdf58805eb2cf6866a7c25dc41cc77b6f883b5fe5c3775f` |
| `engine-windows-x86.tar.xz` | `4546b4ce06b217a6c03760ed400e83d538c12fda510c63951a8d2e93010f82a7` |
| `engine-linux-arm.tar.xz` | `8fc10384860f3b8375555a6eb0674c5e4a6728f6f70f8c780cc8bcfe21343b4c` |
| `engine-linux-x86.tar.xz` | `a0354b3813cc96bcbc0e8038e6642a388948aeba18cca22cab7b84c3e5d0584c` |
| `NekoPlayer-v2.0.0-windows-arm-test.zip` | `ee61dfb15e50f99fbb10f842ce14d8ce41ffc9c00fb54dcfb2fc3a03f42bb1ea` |
| `NekoPlayer-v2.0.0-windows-x86-test.zip` | `8abe5fbc679b97a2db5bed450fa667ac6ffb9cf82474526c9ac2a60cbc7443bc` |
| `NekoPlayer-v2.0.0-linux-arm-test.tar.gz` | `2bd6bbeb78f9569d7c32d404e4952d3d975731c969c630967086e777d9db7566` |
| `NekoPlayer-v2.0.0-linux-x86-test.tar.gz` | `aeafd5c4cd3c2a4fe45c7c63ea9246e43b884994cf1c78b0bf1147d205409388` |
| `arm32-tests.zip` | `3c83cfa62df842caefc54022d9124455290ec3b83cba3f22cd389ff5e142a38d` |
