# 第三方作品 / Third-party notices

以下部分是别人的作品，各自按原来的许可证使用，不受 [LICENSE](LICENSE) 约束。

| 部分 | 许可证 |
| --- | --- |
| 动态歌词引擎 `shared_assets/assets/lyric_engine/` | 经原作者同意使用。这份同意只给本项目，用在别处请自行联系原作者 |
| media_kit、media_kit_video `desktop_flutter/third_party/`（有修改） | MIT，见各目录的 `LICENSE` |
| 参考了 NeteaseCloudMusicApi、KuGouMusicApi 的部分 | MIT，见 `app/src/main/assets/licenses/` |
| QuickJS-ng `native_plugins/vendor/quickjs-ng/` | MIT，见其 `LICENSE` |
| 插件运行时里的库 | 见 `shared_assets/assets/music_plugins/runtime-LICENSES.txt` |
| 思源黑体（Noto Sans CJK SC）`shared_assets/assets/fonts/` | SIL Open Font License 1.1，见 `OFL.txt` |
| Windows 和 Linux 安装包里的 FFmpeg、Windows 安装包里的 libmpv | GNU LGPL。它们是单独的库文件，可以换成你自己编译的版本，也可以为此研究本软件怎样调用它们 |
| AppImage 开头的运行部分（AppImage 项目的 type2-runtime，原样使用） | MIT；里面带有 libfuse（GNU LGPL 2.1）、squashfuse、zstd、zlib 和 musl，源代码见 [type2-runtime](https://github.com/AppImage/type2-runtime) |
| 按需下载的语音识别模型 SenseVoice（FunAudioLLM / 阿里巴巴通义实验室） | [FunASR 模型许可协议 1.1](https://github.com/modelscope/FunASR/blob/main/MODEL_LICENSE) |
| 按需下载的语音识别模型 Fun-ASR-Nano（FunAudioLLM / 阿里巴巴通义实验室）、Qwen3-ASR（阿里云） | Apache License 2.0 |
| 按需下载的语音识别库 sherpa-onnx、ONNX Runtime 和人声检测模型 Silero VAD | 依次为 Apache License 2.0、MIT、MIT |
| Windows 安装包里的 ANGLE 和 WebView2 加载库，以及 Flutter、Jetpack Compose、Media3 等依赖 | 各自的许可证。桌面版用到的包列在「设置 → 开源许可」 |

软件播放或显示的音乐、视频、歌词和封面归各自的权利人所有。

---

These parts were made by others. They keep their own licenses and are not covered by [LICENSE](LICENSE).

| Part | License |
| --- | --- |
| Dynamic lyrics engine in `shared_assets/assets/lyric_engine/` | Used with permission from its author. The permission is for this project only; to use the engine elsewhere, ask its author. |
| media_kit and media_kit_video in `desktop_flutter/third_party/` (modified) | MIT, see the `LICENSE` file in each folder |
| Based on NeteaseCloudMusicApi and KuGouMusicApi | MIT, see `app/src/main/assets/licenses/` |
| QuickJS-ng in `native_plugins/vendor/quickjs-ng/` | MIT, see its `LICENSE` file |
| Libraries in the plugin runtime | See `shared_assets/assets/music_plugins/runtime-LICENSES.txt` |
| Noto Sans CJK SC in `shared_assets/assets/fonts/` | SIL Open Font License 1.1, see `OFL.txt` |
| FFmpeg in the Windows and Linux packages, libmpv in the Windows packages | GNU LGPL. They are separate library files; you may replace them with your own builds, and examine how the software uses them for that purpose. |
| Runtime at the start of the AppImages (type2-runtime by the AppImage project, unmodified) | MIT. It contains libfuse (GNU LGPL 2.1), squashfuse, zstd, zlib, and musl. The source is at [type2-runtime](https://github.com/AppImage/type2-runtime). |
| SenseVoice speech recognition model by FunAudioLLM / Alibaba Tongyi Lab, downloaded on demand | [FunASR Model License 1.1](https://github.com/modelscope/FunASR/blob/main/MODEL_LICENSE) |
| Fun-ASR-Nano (FunAudioLLM / Alibaba Tongyi Lab) and Qwen3-ASR (Alibaba Cloud) speech recognition models, downloaded on demand | Apache License 2.0 |
| sherpa-onnx and ONNX Runtime speech recognition libraries and the Silero VAD voice detection model, downloaded on demand | Apache License 2.0, MIT, and MIT, in that order |
| ANGLE and the WebView2 loader in the Windows packages, and Flutter, Jetpack Compose, Media3, and the other packages the software depends on | Their own licenses. The desktop app lists its packages under Settings > Open source licenses. |

Music, videos, lyrics, and cover images played or shown by the software belong to their owners.
