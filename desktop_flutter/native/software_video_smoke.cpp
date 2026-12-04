#include "../third_party/media_kit_video/windows/software_video_frame.h"

#include <array>
#include <iostream>

int main() {
  using software_video::Size;
  struct Case {
    Size source;
    Size output;
  };
  for (auto [source, expected] : std::array<Case, 6>{{
           {{640, 360}, {640, 360}},
           {{3840, 2160}, {1920, 1080}},
           {{2560, 1080}, {1920, 810}},
           {{1080, 1920}, {607, 1080}},
           {{2, 10000}, {1, 1080}},
           {{0, 720}, {0, 0}},
       }}) {
    const auto size = software_video::Fit(source);
    if (size.width != expected.width || size.height != expected.height ||
        software_video::Stride(size) != static_cast<size_t>(expected.width) * 4) {
      std::cerr << "Unexpected output size for " << source.width << 'x'
                << source.height << '\n';
      return 1;
    }
  }

  std::array<uint8_t, 8> rgba{1, 2, 3, 0, 4, 5, 6, 128};
  software_video::MakeOpaque(rgba.data(), rgba.size());
  const std::array<uint8_t, 8> expected{1, 2, 3, 255, 4, 5, 6, 255};
  return rgba == expected ? 0 : 1;
}
