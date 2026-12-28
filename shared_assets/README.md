# 两端共用的资源

安卓和桌面都会把 `assets/` 整个打进安装包，只有一端用的不要放这里：

| 只给谁用 | 放在哪里 |
|---|---|
| 安卓 | `app/src/main/assets/`、`app/src/main/res/` |
| 桌面 | `desktop_flutter/assets/` |

| 目录 | 内容 |
|---|---|
| `lyric_engine/` | 动态歌词的网页 |
| `fonts/` | 思源黑体：桌面界面和两端的动态歌词用 |
| `music_plugins/` | 音源脚本的运行环境（由 `tools/plugin_runtime` 生成）和内置音源列表 |
| `frames/` | 头像框 |

`test_data/` 是两端测试共用的数据，不进安装包。

安卓在 `app/build.gradle.kts` 里把 `assets/` 加进资源目录，路径从里面算起，例如 `frames/newyear2027.webp`。
桌面把这个目录当成一个本地包，路径是 `packages/shared_assets/assets/…`，代码里用 `lib/shared_assets.dart` 的 `sharedAssets`。
新加子目录时要写进 `pubspec.yaml`，Flutter 不会自动包含。
