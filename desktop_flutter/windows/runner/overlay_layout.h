#ifndef RUNNER_OVERLAY_LAYOUT_H_
#define RUNNER_OVERLAY_LAYOUT_H_

#include <algorithm>

// 悬浮歌词窗口的排版。这里的数字都按 100% 缩放写，取用时统一乘上显示器的
// 缩放：只放大字、不放大行高和按钮的话，高缩放下它们会挤到一起。
struct OverlayLayout {
  struct Box {
    int left;
    int top;
    int right;
    int bottom;
  };

  static constexpr int kButtons = 3;

  int dpi = 96;
  int font_size = 30;
  bool show_title = false;
  bool show_progress = false;
  bool show_controls = false;

  int Px(int value) const { return (value * dpi + 48) / 96; }

  int TitleFont() const { return Px(std::max(11, font_size * 2 / 5)); }
  int PrimaryFont() const { return Px(font_size); }
  int SecondaryFont() const { return Px(font_size * 2 / 3); }
  int SmallFont() const { return Px(12); }

  int Padding() const { return Px(12); }
  int Top() const { return Px(10); }
  int TitleHeight() const { return std::max(Px(22), TitleFont() * 3 / 2); }
  int PrimaryHeight() const { return PrimaryFont() * 3 / 2; }
  int SecondaryHeight() const { return SecondaryFont() * 3 / 2; }
  int ProgressHeight() const { return Px(24); }

  int Width(int available) const { return std::min(Px(760), available); }

  int Height() const {
    int height = Top() + PrimaryHeight() + SecondaryHeight() + Px(10);
    if (show_title) height += TitleHeight();
    if (show_progress) height += ProgressHeight();
    if (show_controls) height += Px(10) + Px(28);
    return std::max(Px(100), height);
  }

  // 上一首、播放 / 暂停、下一首，靠窗口底部居中。
  Box Button(int index, int width, int height) const {
    const int size = Px(72);
    const int gap = Px(12);
    const int left = (width - size * kButtons - gap * (kButtons - 1)) / 2 +
                     index * (size + gap);
    const int bottom = height - Px(10);
    return Box{left, bottom - Px(28), left + size, bottom};
  }

  // 按在哪个按钮上；没按到或者没有显示按钮时返回 -1。
  int ButtonAt(int x, int y, int width, int height) const {
    if (!show_controls) return -1;
    for (int index = 0; index < kButtons; index++) {
      const Box box = Button(index, width, height);
      if (x >= box.left && x < box.right && y >= box.top && y < box.bottom) {
        return index;
      }
    }
    return -1;
  }

  // 把一条边挪回 [low, high] 里；放不下时以左上角为准。
  static int Inside(int start, int length, int low, int high) {
    return std::max(low, std::min(start, high - length));
  }
};

#endif  // RUNNER_OVERLAY_LAYOUT_H_
