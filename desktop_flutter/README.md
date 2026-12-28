[简体中文](README.md) | [English](README.en.md)

# NekoPlayer Flutter 桌面端

1.2.0 起的正式桌面端，面向 Windows / Linux 的 x86_64、ARM64，以及 32 位的 x86 和 ARM。32 位用单独的脚本打包，见 [旧系统和 32 位支持](../docs/LEGACY_SUPPORT.md)。原 `desktop/` Compose 版本已停止功能更新。

已接入本地音乐库、平台账号与系统密钥环、账号音乐库、分类搜索、多音源解析、翻译歌词、评论、MV、下载、音频/歌词离线缓存、手动云同步和旧版备份导入；另有独立播放器背景、原版 C++ DSP、系统媒体控制、桌面歌词与可选托盘。1.2.0 新增私信/关注/动态、歌曲分享链接、`nekoplayer://` 协议注册、单实例链接转发和系统通知；分享链接在未登录时也可播放网易云歌曲。1.2.1 新增实际音质显示、悬浮歌词位置记忆、可配置托盘菜单和播放 / 暂停淡入淡出，并修复 Wayland 悬浮歌词透明与 Linux / Windows 任务栏图标。1.2.2 新增性能与动态歌词画质设置，自动适配 4K / 高缩放设备，并修复 Windows 高缩放下内嵌动态歌词空白。1.2.3 修复动态歌词帧率限制导致画面停在第一帧或空白，并记住主窗口大小和最大化状态。1.2.4 修复窄 / 矮窗口下播放页封面尺寸计算报错，并在「发现」页加入热门搜索和输入建议。1.2.4-fix 修复 Windows 无障碍客户端（读屏、教学白板、自动化工具）接入导致的引擎闪退；默认关闭 Flutter 无障碍桥接，需要读屏时设置 `NEKOPLAYER_ENABLE_ACCESSIBILITY=1`。1.2.4-fix.2 加强 Windows 无障碍请求拦截并加入引擎崩溃兜底，修复 KDE Wayland 托盘 / 任务栏图标与网易云搜索封面缺失。1.2.5 修复 B 站音源在音乐模式下无法播放（为播放与下载请求补上 B 站 CDN 所需的 Range / Referer 头），并为 Android 增加运行日志与诊断导出，双端加入不包含登录凭据和音频文件的应用数据 JSON 导出。

- 🌐 多语言界面：支持简体中文、繁體中文、English、日本語，默认跟随系统，可在「设置」中切换。

Linux 托盘优先使用系统 Ayatana/AppIndicator，缺少可用托盘时不隐藏主窗口。完整实网播放仍需有效账号权益及设备验证，Windows 和 ARM64 尚未实机验收。配置与原版隔离。

使用 Flutter 3.47.7。在仓库根目录运行，`FLUTTER_BIN` 可指定 SDK 路径：

```sh
./deploy/flutter-low-resource.sh pub get
./deploy/flutter-low-resource.sh analyze
./deploy/flutter-low-resource.sh test
./deploy/flutter-low-resource.sh run -d linux
```

Linux 需要 GTK 3、Clang、CMake、Ninja、pkg-config，以及同架构 libmpv、libsecret、libepoxy 的运行库和开发包；账号存储需要可用且已解锁的 Secret Service 密钥环。Windows 需要 Visual Studio C++ 工具链、CMake 3.31+、7-Zip；Windows 音视频插件固定到官方含 ARM64 支持的 Git 提交，勿直接删除覆盖。专业 DSP 另需同架构 FFmpeg / ffprobe；miniaudio 头文件由 CMake 按固定版本和 SHA256 获取。v1.2.5 的四个原生目标已由 CI 构建，本地仍建议通过 `tool/package_release.py` 打包后做启动验收。Wayland 下要让悬浮歌词保存位置，需要 `gtk-layer-shell`；DEB / RPM 已声明该依赖。

生成 Linux 安装包（DEB、RPM、pacman 包、AppImage 和 tar.gz）：

```sh
cd desktop_flutter
python3 tool/package_release.py linux-x64 --bundle build/linux/x64/release/bundle
# 或 linux-arm64
```

需要 `rpm`、`zstd` 和 `squashfs-tools`；AppImage 的运行部分按固定版本和 SHA256 下载（`native/appimage_runtime.json`）。AppImage 不带 GTK 3 和 libmpv，用的是系统里的。

Windows 的安装包和便携版压缩包也用这个脚本生成；加 `--no-installer` 只出压缩包，这时不需要 Windows 和 Inno Setup。安装程序的语言页和译文在 `windows/installer/`。便携版比安装版多一个 `portable.txt`，有它在，数据就放在程序旁边的 `UserData` 里。

DEB / RPM / pacman 包会安装 `.desktop` 文件、注册 `x-scheme-handler/nekoplayer`，并在安装后更新桌面数据库；Windows 安装包在 HKCU 下注册 `nekoplayer://` 协议，卸载时清理。`x-scheme-handler` 的默认关联由桌面环境或 `xdg-mime` 决定，部分环境首次打开链接时会询问处理方式。

Windows ARM64 还必须设置 `NEKO_WINDOWS_ARM64_ANGLE_DIR`，提供同架构 ANGLE 的 `include/`、`lib/` 导入库与根目录 DLL。已核实上游默认 ANGLE 包仍为 x64，构建会明确阻止混用；缺少 ARM64 依赖时不能宣称支持完成。可用 `python3 desktop_flutter/tool/check_artifact.py <目标> <可执行文件及全部动态库>` 检查实际产物。
