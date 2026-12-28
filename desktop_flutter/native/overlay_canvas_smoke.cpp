// 桌面歌词的拼图：颜色顺序、变色边界、补一条、按钮，以及送来坏数据时不能越界。
#include "overlay_canvas.h"

#include <cstdio>
#include <cstdlib>

namespace {
void Check(bool passed, const char* what) {
  if (passed) return;
  std::fprintf(stderr, "%s\n", what);
  std::exit(1);
}

std::vector<uint8_t> Solid(int pixels, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
  std::vector<uint8_t> bytes;
  for (int index = 0; index < pixels; index++) bytes.insert(bytes.end(), {r, g, b, a});
  return bytes;
}
}  // namespace

int main() {
  constexpr uint32_t kBase = 0xFF010203;
  constexpr uint32_t kSung = 0x80405060;
  constexpr uint32_t kStrip = 0xFF070809;
  OverlayCanvas canvas;
  Check(canvas.empty(), "starts with a picture");
  const auto base = Solid(8 * 6, 1, 2, 3, 255);
  const auto sung = Solid(8 * 2, 0x40, 0x50, 0x60, 0x80);
  const auto strip = Solid(8, 7, 8, 9, 255);
  Check(!canvas.SetSung(1, 2, sung.data(), sung.size()), "sung line without a picture");
  Check(!canvas.SetFrame(8, 6, base.data(), base.size() - 4), "accepted a short picture");
  Check(!canvas.SetFrame(0, 6, base.data(), 0), "accepted an empty picture");
  Check(!canvas.SetFrame(1 << 20, 1 << 12, base.data(), base.size()), "accepted a huge picture");
  Check(canvas.SetFrame(8, 6, base.data(), base.size()), "refused a picture");
  Check(canvas.SetSung(1, 2, sung.data(), sung.size()), "refused the sung line");
  Check(!canvas.SetSung(5, 2, sung.data(), sung.size()), "sung line leaves the picture");
  Check(canvas.Patch(5, 1, strip.data(), strip.size()), "refused a strip");
  Check(!canvas.Patch(-1, 1, strip.data(), strip.size()), "accepted a strip above the picture");
  Check(!canvas.Patch(6, 1, strip.data(), strip.size()), "accepted a strip below the picture");

  std::vector<uint32_t> out(8 * 6);
  for (const int fill : {-5, 0, 3, 8, 99}) {
    canvas.SetFill(fill);
    canvas.Compose(out.data());
    const int edge = std::max(0, std::min(fill, 8));
    for (int y = 0; y < 6; y++) {
      for (int x = 0; x < 8; x++) {
        const uint32_t expected = y == 5 ? kStrip : (y == 1 || y == 2) && x < edge ? kSung : kBase;
        Check(out[static_cast<size_t>(y * 8 + x)] == expected, "wrong pixel");
      }
    }
  }

  const int32_t buttons[] = {0, 0, 2, 2, 3, 0, 5, 2};
  canvas.SetButtons(buttons, 8);
  Check(canvas.ButtonAt(1, 1) == 0 && canvas.ButtonAt(4, 1) == 1, "wrong button");
  Check(canvas.ButtonAt(2, 1) == -1 && canvas.ButtonAt(1, 2) == -1, "gap is a button");
  canvas.SetButtons(buttons, 7);
  Check(canvas.ButtonAt(1, 1) == -1, "accepted a broken button list");

  canvas.Clear();
  canvas.Compose(out.data());
  Check(canvas.empty() && canvas.width == 0, "not cleared");

  // 上次停在一台已经拔掉的显示器上，要能回到看得见的地方。
  Check(OverlayCanvas::Inside(3000, 760, 0, 1920) == 1160, "lost on the right");
  Check(OverlayCanvas::Inside(-900, 760, 0, 1920) == 0, "lost on the left");
  Check(OverlayCanvas::Inside(400, 760, 0, 1920) == 400, "moved without need");
  Check(OverlayCanvas::Inside(400, 2000, 0, 1920) == 0, "too wide");
  std::puts("overlay canvas ok");
  return 0;
}
