# 两端共用的音效处理

`audio-engine.h` 是均衡、混响、响度和母带，`time-stretch.cpp` 是变速。只有算法，不碰系统接口：

- 安卓从 `app/src/main/cpp/native-audio-effects.cpp` 调用；
- 桌面从 `desktop_flutter/native/pcm_sink.cpp` 调用。

`test/` 里的两个测试怎么跑，见 `docs/AUDIO_EFFECTS_SPEC_PROGRESS.md`。
