#ifndef SOFTWARE_VIDEO_FRAME_H_
#define SOFTWARE_VIDEO_FRAME_H_

#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace software_video {

struct Size {
  int64_t width;
  int64_t height;
};

// Fit both axes with the same scale, keeping even tall or very wide videos
// within the software texture's 1080p budget.
inline Size Fit(Size size) {
  if (size.width < 1 || size.height < 1) return {0, 0};
  constexpr int64_t max_width = 1920;
  constexpr int64_t max_height = 1080;
  const double scale = (std::min)(
      {1.0, static_cast<double>(max_width) / size.width,
       static_cast<double>(max_height) / size.height});
  return {std::clamp(static_cast<int64_t>(size.width * scale), int64_t{1},
                     max_width),
          std::clamp(static_cast<int64_t>(size.height * scale), int64_t{1},
                     max_height)};
}

inline size_t Stride(Size size) { return static_cast<size_t>(size.width) * 4; }

// libmpv's rgb0 output leaves the last byte undefined; Flutter consumes RGBA.
inline void MakeOpaque(uint8_t* pixels, size_t bytes) {
  for (size_t offset = 3; offset < bytes; offset += 4) pixels[offset] = 255;
}

}  // namespace software_video

#endif  // SOFTWARE_VIDEO_FRAME_H_
