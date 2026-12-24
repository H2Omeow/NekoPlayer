// 悬浮歌词窗口在各种缩放、字号和开关组合下，文字、进度条和按钮都不能互相压住。
#include "../windows/runner/overlay_layout.h"

#include <cstdio>
#include <cstdlib>

namespace {
void Check(bool passed, const char* what, const OverlayLayout& layout) {
  if (passed) return;
  std::fprintf(stderr, "%s: dpi=%d font=%d title=%d progress=%d controls=%d\n",
               what, layout.dpi, layout.font_size, layout.show_title,
               layout.show_progress, layout.show_controls);
  std::exit(1);
}

void CheckLayout(const OverlayLayout& layout) {
  // 微软雅黑一行字的高度约是字号的 1.32 倍。
  const auto fits = [](int font, int height) { return font * 133 / 100 <= height; };
  Check(fits(layout.TitleFont(), layout.TitleHeight()), "title is cut", layout);
  Check(fits(layout.PrimaryFont(), layout.PrimaryHeight()), "lyric is cut", layout);
  Check(fits(layout.SecondaryFont(), layout.SecondaryHeight()), "second line is cut", layout);
  Check(fits(layout.SmallFont(), layout.ProgressHeight()), "time is cut", layout);

  const int width = layout.Width(1 << 20);
  const int height = layout.Height();
  int content = layout.Top() + layout.PrimaryHeight() + layout.SecondaryHeight();
  if (layout.show_title) content += layout.TitleHeight();
  if (layout.show_progress) content += layout.ProgressHeight();
  Check(content <= height, "text leaves the window", layout);

  int previous = 0;
  for (int index = 0; index < OverlayLayout::kButtons; index++) {
    const OverlayLayout::Box box = layout.Button(index, width, height);
    Check(box.left >= previous && box.right <= width, "buttons overlap", layout);
    Check(box.bottom < height, "button leaves the window", layout);
    Check(!layout.show_controls || box.top >= content, "button covers the text", layout);
    Check(fits(layout.SmallFont(), box.bottom - box.top), "button is too low", layout);
    const int x = (box.left + box.right) / 2;
    const int y = (box.top + box.bottom) / 2;
    Check(layout.ButtonAt(x, y, width, height) == (layout.show_controls ? index : -1),
          "wrong button", layout);
    Check(layout.ButtonAt(box.right, y, width, height) == -1, "gap is a button", layout);
    previous = box.right;
  }
}
}  // namespace

int main() {
  for (const int dpi : {96, 120, 144, 168, 192, 240, 288}) {
    for (int font = 18; font <= 64; font++) {
      for (int options = 0; options < 8; options++) {
        OverlayLayout layout;
        layout.dpi = dpi;
        layout.font_size = font;
        layout.show_title = (options & 1) != 0;
        layout.show_progress = (options & 2) != 0;
        layout.show_controls = (options & 4) != 0;
        CheckLayout(layout);
        // 放大两倍就是两倍大，不会有哪一部分留在原来的大小。
        OverlayLayout doubled = layout;
        doubled.dpi = dpi * 2;
        Check(std::abs(doubled.Height() - layout.Height() * 2) <= 12, "not scaled", layout);
        Check(std::abs(doubled.Width(1 << 20) - layout.Width(1 << 20) * 2) <= 2, "not scaled", layout);
      }
    }
  }
  // 屏幕比窗口窄时按屏幕宽度来。
  OverlayLayout narrow;
  narrow.dpi = 192;
  Check(narrow.Width(1280) == 1280, "wider than the screen", narrow);
  // 上次停在一台已经拔掉的显示器上，要能回到看得见的地方。
  Check(OverlayLayout::Inside(3000, 760, 0, 1920) == 1160, "lost on the right", narrow);
  Check(OverlayLayout::Inside(-900, 760, 0, 1920) == 0, "lost on the left", narrow);
  Check(OverlayLayout::Inside(400, 760, 0, 1920) == 400, "moved without need", narrow);
  Check(OverlayLayout::Inside(400, 2000, 0, 1920) == 0, "too wide", narrow);
  std::puts("overlay layout ok");
  return 0;
}
