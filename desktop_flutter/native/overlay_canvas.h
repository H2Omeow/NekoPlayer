#ifndef NEKO_OVERLAY_CANVAS_H_
#define NEKO_OVERLAY_CANVAS_H_

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <vector>

// 桌面歌词窗口的画面。字由 Dart 画成图送过来，这里只存图，并在逐字变色时把
// 「唱到了」和「没唱到」两张图按边界拼起来。Windows 和 Linux 共用，不碰任何系统接口。
//
// 收到的是预乘过透明度的 RGBA，存成预乘的 BGRA：GDI 的 32 位位图和 cairo 的
// ARGB32（小端）都是这个顺序。
struct OverlayCanvas {
  static constexpr int kMaxWidth = 16384;
  static constexpr int kMaxHeight = 4096;

  int width = 0;
  int height = 0;

  bool empty() const { return base_.empty(); }

  void Clear() {
    width = height = sung_top_ = sung_height_ = fill_ = 0;
    base_.clear();
    sung_.clear();
    buttons_.clear();
  }

  bool SetFrame(int new_width, int new_height, const uint8_t* rgba, size_t length) {
    if (new_width <= 0 || new_height <= 0 || new_width > kMaxWidth || new_height > kMaxHeight) return false;
    const size_t pixels = static_cast<size_t>(new_width) * static_cast<size_t>(new_height);
    if (rgba == nullptr || length != pixels * 4) return false;
    width = new_width;
    height = new_height;
    base_.resize(pixels);
    Convert(rgba, base_.data(), pixels);
    sung_.clear();
    sung_top_ = sung_height_ = 0;
    return true;
  }

  // 「唱到了」的那一行。没有这一行就整张都用底图。
  bool SetSung(int top, int rows, const uint8_t* rgba, size_t length) {
    if (!Fits(top, rows, rgba, length)) return false;
    sung_.resize(length / 4);
    Convert(rgba, sung_.data(), length / 4);
    sung_top_ = top;
    sung_height_ = rows;
    return true;
  }

  // 换掉底图里的几行。
  bool Patch(int top, int rows, const uint8_t* rgba, size_t length) {
    if (!Fits(top, rows, rgba, length)) return false;
    Convert(rgba, base_.data() + static_cast<size_t>(top) * static_cast<size_t>(width), length / 4);
    return true;
  }

  void SetFill(int fill) { fill_ = std::max(0, std::min(fill, width)); }

  // 每四个数是一个按钮的左、上、右、下。
  void SetButtons(const int32_t* edges, size_t count) {
    buttons_.clear();
    if (edges != nullptr && count % 4 == 0 && count <= 64) buttons_.assign(edges, edges + count);
  }

  int ButtonAt(int x, int y) const {
    for (size_t index = 0; index + 3 < buttons_.size(); index += 4) {
      if (x >= buttons_[index] && y >= buttons_[index + 1] && x < buttons_[index + 2] && y < buttons_[index + 3]) {
        return static_cast<int>(index / 4);
      }
    }
    return -1;
  }

  // out 至少要有 width * height 个像素。
  void Compose(uint32_t* out) const {
    if (out == nullptr || empty()) return;
    std::copy(base_.begin(), base_.end(), out);
    if (sung_.empty() || fill_ <= 0) return;
    const size_t stride = static_cast<size_t>(width);
    for (int row = 0; row < sung_height_; row++) {
      const uint32_t* from = sung_.data() + static_cast<size_t>(row) * stride;
      std::copy(from, from + fill_, out + static_cast<size_t>(sung_top_ + row) * stride);
    }
  }

  // 把一条边挪回 [low, high] 里；放不下时以左上角为准。
  static int Inside(int start, int length, int low, int high) {
    return std::max(low, std::min(start, high - length));
  }

 private:
  bool Fits(int top, int rows, const uint8_t* rgba, size_t length) const {
    return rgba != nullptr && !empty() && top >= 0 && rows > 0 && top < height && rows <= height - top &&
           length == static_cast<size_t>(rows) * static_cast<size_t>(width) * 4;
  }

  static void Convert(const uint8_t* rgba, uint32_t* out, size_t pixels) {
    for (size_t index = 0; index < pixels; index++, rgba += 4) {
      out[index] = static_cast<uint32_t>(rgba[3]) << 24 | static_cast<uint32_t>(rgba[0]) << 16 |
                   static_cast<uint32_t>(rgba[1]) << 8 | static_cast<uint32_t>(rgba[2]);
    }
  }

  std::vector<uint32_t> base_;
  std::vector<uint32_t> sung_;
  std::vector<int32_t> buttons_;
  int sung_top_ = 0;
  int sung_height_ = 0;
  int fill_ = 0;
};

#endif  // NEKO_OVERLAY_CANVAS_H_
