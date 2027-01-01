[简体中文](README.md) | [English](README.en.md)

# NekoPlayer

面向 Android、Windows 与 Linux 的音乐与视频播放器。音乐侧接入网易云、酷狗，视频侧直连 B 站；同时提供账号同步、社区、文件云存储与管理后台。

软件免费，源代码公开，不可二次分发，见 [许可证](#许可证)。

当前版本为 **v3.0.0-fix**（Android `versionCode 52`）。桌面端自 v1.2.0 起使用 Flutter，旧版 Compose 桌面端源码位于 `desktop/`。[v3.0.0-fix 更新说明](docs/RELEASE_v3.0.0-fix.md)

## 下载与安装

| 平台 | 产物 | 说明 |
| --- | --- | --- |
| Android 5.0+（API 21） | `NekoPlayer-vX.Y.Z.apk` | 支持后台播放与系统媒体控制，可覆盖安装旧版官方 APK |
| Android 4.4 | `NekoPlayer-vX.Y.Z-android4.4.apk` | 单独放在名为 `android4.4-vX.Y.Z` 的预发布里 |
| Windows x64 / ARM64 / x86 | `*-windows-*-setup.exe` | 安装版，按系统架构选择 |
| Windows x64 / ARM64 / x86 / ARM32 | `*-windows-*-portable.zip` | 便携版：解压后直接运行，设置和缓存都放在旁边的 `UserData` 里 |
| Linux x64 / ARM64 / x86 / ARMv7 | `.deb` / `.rpm` / `.pkg.tar.zst` / `.AppImage` / `.tar.gz` | 需要 GTK 3 和 libmpv；32 位需要 mpv 0.29 以上。Arch 系用 `sudo pacman -U` 安装 `.pkg.tar.zst` |

发布页提供各平台安装包和 `SHA256SUMS` 校验清单。[下载 Android APK](https://github.com/H2Omeow/NekoPlayer/releases/download/v3.0.0-fix/NekoPlayer-v3.0.0-fix.apk) · [v3.0.0-fix 全平台下载](https://github.com/H2Omeow/NekoPlayer/releases/tag/v3.0.0-fix) · [历史版本](https://github.com/H2Omeow/NekoPlayer/releases)

## v3.0.0 更新

- 更多设备：最低支持降到 Android 5.0，Android 4.4 有单独的安装包；新增 32 位 Windows、32 位 Linux 和 Windows 10 ARM32，以及 Windows 便携版、AppImage 和 pacman 包。
- B 站：看直播、发私信，搜索用户、直播和专栏；弹幕可以选颜色和位置，也能编辑高级弹幕；评论能看动图、带图片。
- 听歌：听歌识曲，封面周围的环形频谱，更细的悬浮歌词外观，听歌和看视频的统计；变速时不再有明显的破音。
- 生成字幕和歌词：没有字幕的视频、没有歌词的歌，可以在本机听声音生成，有三个识别模型可选；下载视频时会一起下载字幕。
- 设置页可以搜索，电脑版的设置分了类。
- 安卓桌面小组件（播放器、歌词、快捷入口、今日统计）和控制中心开关。
- 本地媒体：扫描设备里的音乐和视频，可以加进歌单和收藏；另一台设备上没有的歌能重新找回。
- 存储管理：看每一类、每个文件占多少，设置上限和自动清理。
- 壁纸库：从图库里选，或者用自己的图片和视频；可以随机换、存到云端、生成链接分享。
- 公开文件库：把云存储里的文件公开给所有人搜索和下载，也可以转存别人公开的文件。
- 云存储：文件列表显示缩略图，可以新建公开分类，分享可以永久有效。
- 热更新：小修复在后台下载几 MB 的补丁，下次打开就生效，不用重新安装（Android 10 起、64 位电脑和 32 位 ARM 设备）。

详见 [v3.0.0 发布说明](docs/RELEASE_v3.0.0.md)。上一版的主要变化见 [v2.0.0 发布说明](docs/RELEASE_v2.0.0.md)。

## 功能

### 视频（B 站）

- 独立视频页提供搜索、推荐、热门和分类筛选，支持直接粘贴 BV 号；搜索分视频、直播、用户、专栏、番剧和影视。首页可继续观看；登录后「我的」可查看 B 站历史记录、收藏夹、稍后再看和关注的 UP 主。
- 播放页支持清晰度切换、倍速、全屏、进度记忆、分 P 与合集连播、互动视频和相关推荐；评论可点赞、回复、带图片和举报，也能看动图。离开播放页后视频由底部播放条继续控制。
- 直播：按分区浏览，看关注的主播，收发弹幕，点赞和关注，可切换清晰度和线路。不提供打赏。
- 私信：查看和回复 B 站私信，可以发图片。
- 不感兴趣的视频和 UP 主可以隐藏，视频和直播间都能分享链接。
- 支持 B 站字幕（可选语言）和章节，字幕能存成 SRT 文件，下载视频时也会一起下载；没有字幕的视频可以在本机生成。Android 可以竖屏全屏和小窗播放。
- 视频可以当音乐播放，切换时声音不断，也可以加入播放列表、歌单和收藏。
- 弹幕支持滚动、顶部和底部三种模式，可调字号、速度、透明度、显示区域、同屏密度、描边、阴影和彩色显示。Android 还支持屏蔽关键词和合并重复弹幕。发送时可以选颜色、位置和字号，也可以编辑、预览和发送高级弹幕。
- B 站账号支持 App 扫码和 Cookie 导入，Android 还支持应用内网页登录。登录后可发送弹幕和评论、点赞、投币、收藏和关注 UP 主。
- Android 遇到网络播放错误时会重新获取播放地址，并尝试降低清晰度。

### 音乐

- 在线播放网易云与酷狗曲库，支持本地下载、缓存、播放队列、播放模式与倍速。
- 网易云、酷狗和 B 站可分别搜索，歌曲卡片显示来源；MV 搜索、热搜和联想也直接用它们的官方接口。
- 可以自行导入音源订阅。
- 本地媒体：扫描整台设备或选定的文件夹，本地歌曲能加进歌单和收藏，本地视频可以看，也能当音乐听。文件留在原处，不会自动上传。
- 歌词：滚动、逐字高亮、翻译、悬浮歌词与桌面歌词，颜色、描边、背景、字体和位置都能调。
- 听歌识曲：认出外面或这台设备正在放的歌，直接播放。由 Shazam 识别，只发声纹，不发录音。
- 环形频谱：播放页的封面周围跟着音乐跳动，样式和颜色可选。
- 统计：每周、每月、每年听了多久、听得最多的是哪些，看视频也有一份。记录只存在本机。
- 安卓桌面小组件：播放器、歌词、快捷入口和今日统计；控制中心里有播放、悬浮歌词、定时关闭和听歌识曲的开关。
- 音效：系统音效按设备音频会话能力显示；专业音效为本地 C++ DSP，含 10 段 EQ、混响与 20 组签名母带预设。
- 账户：网易云登录、酷狗验证码与 App 扫码登录，原版/概念版会话独立保存。

### 云存储

- 上传和下载都直连对象存储，不经过服务端；大文件分片传输，可以暂停和断点续传。
- 文件支持搜索、筛选、排序、重命名和批量操作，列表里显示图片、视频、音频、安装包和文档的缩略图。

| 档位 | 存储 | 每 5 小时下载 | 每周下载 |
| --- | --- | --- | --- |
| 免费 | 5GB | 500MB | 5GB |
| Pro（¥7.99 / 月） | 32.5GB | 1.625GB | 16.25GB |
| Max（¥32.5 / 月） | 106GB | 5.3GB | 53GB |
| Ultra（¥64.8 / 月） | 212GB | 10.6GB | 106GB |

- 所有档位都不限文件个数和单个文件大小，只算总空间。
- 额度用完时下载会暂停，可以从每周额度里预支，或使用重置卡立刻恢复。每周任务和赞赏会送重置卡。
- 分享：网页链接（对方登录后下载，用对方的额度）或直接文件链接（免登录，用分享者的额度），有效期可选 1/7/30 天或永不过期，也可以限制下载次数。
- 公开文件库：把自己的文件公开给所有人搜索和下载，不登录也能浏览；转存别人的文件不占自己的空间。随时可以取消公开。
- 云存储需要先绑定森空岛账号，支持扫码、手机验证码、手机密码与网页登录兜底。
- 免费用户连续 180 天未登录会清理上传文件（歌单、收藏、播放记录不受影响），清理前 7 天站内信提醒。

### 壁纸与存储

- 壁纸库：用本站提供的图片，或者自己的图片和视频，横屏和竖屏各一张；可以随机更换，存到云端，或生成链接分享。
- 存储管理：查看缓存、下载和壁纸各占多少，为每一类设置上限和自动清理，单个文件可以标记保留。

### 社区

- 发动态：文字配图片和歌曲，可以选给谁看；动态能点赞和回复，赞、回复和关注都会进通知列表。
- 发现页：大家在听的歌、热门歌单和最近活跃的人；可以设置自己不出现在里面。
- 一对一私信（文字、图片、歌曲和歌单，可以引用回复）、关注与粉丝、用户搜索与公开主页。
- 动态、回复、私信、评论和用户都能举报，由管理员处理。
- 会话与主页显示在线状态（15 秒心跳，70 秒窗口）。
- 公开歌曲分享页支持网页播放与深链跳转；文件可一键分享给好友。
- 关注和粉丝列表、公开歌单；正在听、听歌记录、收藏、评论和公开歌单分别设置给谁看。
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
./deploy/flutter-low-resource.sh build linux --release --no-tree-shake-icons
```

打包 DEB、RPM、pacman 包、AppImage 和 tar.gz 见 [desktop_flutter/README.md](desktop_flutter/README.md)。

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
- 社区动态、回复、私信、关注关系与分享记录保存在服务端，社区里的图片保存在对象存储；个人主页上的动态、听歌记录等按你设置的范围展示。
- 公开文件库里的文件所有人都能看到和下载；取消公开后，别人转存的也会失效。
- 分享链接按发送时选择的字段公开展示，不包含音频文件；删除分享或撤回消息后链接随即失效。
- 网易云与酷狗 Cookie 加密保存用于多端同步；B 站登录态仅保存在本机。
- 本站不保证数据的绝对安全；如不希望数据上传，请不要登录或使用同步、社区与云存储功能。

## 已知限制

- 未登录 B 站时清晰度上限为 720P；1080P 及以上需要登录。
- 桌面安装包未做 Windows 代码签名。
- Android 4.4 没有阴影和动态歌词，也不能生成字幕和歌词；32 位 Windows 版的动态歌词会用浏览器打开。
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
