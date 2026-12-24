[简体中文](README.md) | [English](README.en.md)

# NekoPlayer

面向 Android、Windows 与 Linux 的音乐与视频播放器。音乐侧接入网易云、酷狗及聚合音源，视频侧直连 B 站；同时提供账号同步、社区、文件云存储与管理后台。

软件免费，源代码公开，不可二次分发，见 [许可证](#许可证)。

当前版本为 **v1.8.3**（Android `versionCode 49`）。桌面端自 v1.2.0 起使用 Flutter，旧版 Compose 桌面端源码位于 `desktop/`。[v1.8.3 更新说明](docs/RELEASE_v1.8.3.md)

## 下载与安装

| 平台 | 产物 | 说明 |
| --- | --- | --- |
| Android 7.0+（API 24） | `NekoPlayer-vX.Y.Z.apk` | 支持后台播放与系统媒体控制，可覆盖安装旧版官方 APK |
| Windows x64 / ARM64 | `*-windows-*-setup.exe` | 按系统架构选择安装包 |
| Linux x64 / ARM64 | `.deb` / `.rpm` / `.tar.gz` | 需要 GTK 3 和 libmpv |

发布页提供各平台安装包和 `SHA256SUMS` 校验清单。[下载 Android APK](https://github.com/H2Omeow/NekoPlayer/releases/download/v1.8.3/NekoPlayer-v1.8.3.apk) · [v1.8.3 全平台下载](https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.8.3) · [历史版本](https://github.com/H2Omeow/NekoPlayer/releases)

> **v1.8.3 已知问题**
>
> - 带「内置」字样的音源（酷我、QQ、咪咕、汽水等）和 MV 搜索暂时不可用：它们依赖的第三方服务已经停止，正在准备替代方案。网易云、酷狗和 B 站不受影响。
> - Windows 版关闭窗口时会崩溃，不影响播放和使用，程序几秒后自己退出。v2.0.0 会修复，计划元旦前发布。

## v1.8.3 更新

- 社区：关注动态里能看到关注的人正在听什么，点「一起听」从对方的进度开始放；收藏和本站评论也会出现在动态里。
- 个人主页显示正在听、最近在听和听得最多；在评论区点头像或名字可以打开对方的主页。
- 新增社区隐私设置：听歌记录和动态分别选择给谁看，默认只给互相关注的人看。
- 启动时直接显示已保存的登录信息，再在后台核对，不再一开始显示未登录。
- 云存储上传说明里的文件大小改为按服务器的设置显示。

详见 [v1.8.3 发布说明](docs/RELEASE_v1.8.3.md)。上一版的主要变化见 [v1.8.2 发布说明](docs/RELEASE_v1.8.2.md)。

## 功能

### 视频（B 站）

- 独立视频页提供搜索、推荐、热门和分类筛选，支持直接粘贴 BV 号。首页可继续观看；登录后「我的」可查看 B 站历史记录、收藏夹、稍后再看和关注的 UP 主。
- 播放页支持清晰度切换、倍速、全屏、进度记忆、分 P 与合集连播、互动视频和相关推荐；评论可点赞和回复。离开播放页后视频由底部播放条继续控制。
- 视频可以当音乐播放，加入播放列表、歌单和收藏。
- 弹幕支持滚动、顶部和底部三种模式，可调字号、速度、透明度、显示区域、同屏密度、描边、阴影和彩色显示。Android 还支持屏蔽关键词和合并重复弹幕。
- B 站账号支持 App 扫码和 Cookie 导入，Android 还支持应用内网页登录。登录后可发送弹幕和评论、点赞、投币、收藏和关注 UP 主。
- Android 遇到网络播放错误时会重新获取播放地址，并尝试降低清晰度。

### 音乐

- 在线播放网易云与酷狗曲库，支持本地下载、缓存、播放队列、播放模式与倍速。
- 音源分组：酷狗、酷我、网易、QQ、咪咕、B 站可单独切换，歌曲卡片显示来源。
- 歌词：滚动、逐字高亮、翻译、悬浮歌词与桌面歌词。
- 音效：系统音效按设备音频会话能力显示；专业音效为本地 C++ DSP，含 10 段 EQ、混响与 20 组签名母带预设。
- 账户：网易云登录、酷狗验证码与 App 扫码登录，原版/概念版会话独立保存。

### 云存储

- 上传和下载都直连对象存储，不经过服务端；大文件分片传输，可以暂停和断点续传。
- 文件支持搜索、筛选、排序、重命名和批量操作。

| 档位 | 存储 | 每 5 小时下载 | 每周下载 |
| --- | --- | --- | --- |
| 免费 | 5GB | 500MB | 5GB |
| Pro（¥7.99 / 月） | 32.5GB | 1.625GB | 16.25GB |
| Max（¥32.5 / 月） | 106GB | 5.3GB | 53GB |
| Ultra（¥64.8 / 月） | 212GB | 10.6GB | 106GB |

- 免费用户最多 50 份文件；视频 ≤50MB、图片 ≤5MB、音乐 ≤25MB、自定义文件 ≤1GB（占 5 份）。赞赏用户不限份数和单文件大小。
- 额度用完时下载会暂停，可以从每周额度里预支，或使用重置卡立刻恢复。每周任务和赞赏会送重置卡。
- 分享：网页链接（对方登录后下载，用对方的额度）或直接文件链接（免登录，用分享者的额度），可选 1/7/30/365 天有效期和下载次数。
- 云存储需要先绑定森空岛账号，支持扫码、手机验证码、手机密码与网页登录兜底。
- 免费用户连续 180 天未登录会清理上传文件（歌单、收藏、播放记录不受影响），清理前 7 天站内信提醒。

### 社区

- 一对一私信（文字与歌曲卡片）、关注与粉丝、关注动态、用户搜索与公开主页。
- 会话与主页显示在线状态（15 秒心跳，70 秒窗口）。
- 公开歌曲分享页支持网页播放与深链跳转；文件可一键分享给好友。
- 私信接收范围、拉黑、消息推送与未读统计。

### 同步

- 云端同步播放历史、收藏、自建歌单、网易云 Cookie，以及酷狗原版/概念版完整 Cookie 与当前平台。
- 本机已有登录优先；空白设备登录后自动恢复。
- Cookie 与同步数据加密保存到服务端；同步接口使用分区乐观锁，冲突返回 409。

## 构建

### Android

前置：JDK 17、Android SDK、NDK 与 CMake 3.22.1，使用仓库自带 Gradle Wrapper。

```bash
./gradlew assembleDebug
./gradlew assembleRelease   # 需注入签名环境变量
```

签名通过环境变量注入：`KEYSTORE_FILE`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD`；未配置时 release 使用 debug 签名。推送 `v*` 标签会触发 GitHub Actions 全平台构建并发布。

### 桌面端（Flutter）

需要 Flutter SDK、CMake、Ninja、GTK 3 与同架构 libmpv：

```bash
export FLUTTER_BIN=/path/to/flutter
./deploy/flutter-low-resource.sh analyze
./deploy/flutter-low-resource.sh test
./deploy/flutter-low-resource.sh build linux --release
```

打包 DEB/RPM/tar.gz 见 [desktop_flutter/README.md](desktop_flutter/README.md)。

### 测试

```bash
./gradlew :app:testDebugUnitTest :app:lintDebug
node --test deploy/*.test.*
```

设置 `NATIVE_API_SMOKE=1` 可额外运行不发送短信与评论的公开接口联通测试。

## 服务端

账号中心、云同步、社区、云存储与 B 站代理均部署在自有服务器，客户端不内置上游密钥。部署方式、环境变量与校验步骤见 [docs/SERVER_DEPLOY.md](docs/SERVER_DEPLOY.md)。

## 技术栈

Kotlin + Jetpack Compose，Media3 / ExoPlayer，Retrofit + OkHttp，Coil，Coroutines/Flow，DataStore，手动依赖注入；音效为 C++ DSP（JNI）。桌面端为 Flutter + media_kit，服务端为 Node.js 24（`node:sqlite`）。

## 隐私与数据

- 登录账户中心后，播放记录、收藏、歌单与 Cookie 会加密保存到本站服务器，用于跨设备同步。
- 云存储文件保存在对象存储，元数据与额度记录保存在服务端数据库；管理后台的写操作会记录审计日志。
- 社区私信、关注关系与分享记录保存在服务端；公开主页只展示昵称、头像与简介。
- 分享链接按发送时选择的字段公开展示，不包含音频文件；删除分享或撤回消息后链接随即失效。
- 网易云与酷狗 Cookie 加密保存用于多端同步；B 站登录态仅保存在本机。
- 本站不保证数据的绝对安全；如不希望数据上传，请不要登录或使用同步、社区与云存储功能。

## 已知限制

- 未登录 B 站时清晰度上限为 720P；1080P 及以上需要登录。
- 桌面安装包未做 Windows 代码签名。
- 酷狗评论的点赞与删除缺少已验证的接口协议，暂不开放。
- 服务端接口依赖上游站点，可能随时调整；应用保留真实错误信息。

## 致谢

- [Binaryify/NeteaseCloudMusicApi](https://github.com/Binaryify/NeteaseCloudMusicApi)
- [MakcRe/KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)
- [bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect)
- [Material Design 3](https://m3.material.io/)、[Jetpack Compose](https://developer.android.com/jetpack/compose)、[Media3](https://developer.android.com/guide/topics/media/media3)

## 许可证

NekoPlayer 使用 [PolyForm Strict 1.0.0](LICENSE) 许可证：可以免费使用和阅读源代码，**不可二次分发**。

动态歌词引擎、media_kit、FFmpeg、libmpv 等别人的作品按各自的许可证使用，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

官方安装包只在本仓库的 [Releases](https://github.com/H2Omeow/NekoPlayer/releases) 发布。

## 免责声明

本项目仅供学习交流，音乐与视频版权归各平台及原作者所有，请支持正版。

## 贡献

欢迎提交 Issue 与 Pull Request；涉及服务端接口的改动请附验证方式。提交改动即表示允许本项目使用、修改和发布它。
