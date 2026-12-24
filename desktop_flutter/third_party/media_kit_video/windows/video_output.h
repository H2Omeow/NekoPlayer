// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#ifndef VIDEO_OUTPUT_H_
#define VIDEO_OUTPUT_H_

#include <array>
#include <atomic>
#include <mutex>
#include <optional>
#include <vector>

#include <client.h>
#include <render.h>
#include <render_gl.h>

#include <future>
#include <memory>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include "angle_surface_manager.h"
#include "software_video_frame.h"
#include "thread_pool.h"

typedef struct _VideoOutputConfiguration {
  std::optional<int64_t> width;
  std::optional<int64_t> height;
  bool enable_hardware_acceleration;
  // NekoPlayer: skip the zero-copy shared texture and hand Flutter RGBA pixels
  // read back from the GPU renderer. Slower; a user-facing escape hatch for
  // drivers where the shared texture shows a black picture.
  bool force_pixel_transfer;

  _VideoOutputConfiguration(std::optional<int64_t> width = std::nullopt,
                            std::optional<int64_t> height = std::nullopt,
                            bool enable_hardware_acceleration = true,
                            bool force_pixel_transfer = false)
      : width(width),
        height(height),
        enable_hardware_acceleration(enable_hardware_acceleration),
        force_pixel_transfer(force_pixel_transfer) {}
} VideoOutputConfiguration;

class VideoOutput {
 public:
  VideoOutput(int64_t handle,
              VideoOutputConfiguration configuration,
              flutter::PluginRegistrarWindows* registrar,
              ThreadPool* thread_pool_ref,
              IDXGIAdapter* flutter_adapter);

  ~VideoOutput();

  void SetTextureUpdateCallback(
      std::function<void(int64_t, int64_t, int64_t)> callback);

  void SetSize(std::optional<int64_t> width, std::optional<int64_t> height);

 private:
  bool StartGpuRenderer(IDXGIAdapter* flutter_adapter);
  bool StartSoftwareRenderer();
  bool StartFrameUpdates();
  void FreeRenderContext();
  void ReleaseTexture();
  bool Resize();
  bool RegisterPixelTexture();
  void FallBackToSoftware(const char* reason);
  void NotifyRender();
  void Render(bool redraw = false);

  std::optional<int64_t> width_ = std::nullopt;
  std::optional<int64_t> height_ = std::nullopt;
  software_video::Size output_size_{0, 0};
  const bool prefer_hardware_;
  const bool force_pixel_transfer_;
  bool readback_ = false;
  bool has_video_size_ = false;
  bool has_rendered_frame_ = false;
  bool report_frame_ = false;

  mpv_handle* handle_ = nullptr;
  mpv_render_context* render_context_ = nullptr;
  int64_t texture_id_ = 0;
  flutter::PluginRegistrarWindows* registrar_ = nullptr;
  ThreadPool* thread_pool_ref_ = nullptr;
  std::atomic<bool> destroyed_{false};
  std::atomic<bool> render_pending_{false};
  std::shared_ptr<flutter::TextureVariant> texture_;
  std::unique_ptr<ANGLESurfaceManager> surface_manager_ = nullptr;

  struct PixelFrame {
    std::vector<uint8_t> pixels;
    FlutterDesktopPixelBuffer descriptor{};
    size_t Prepare(software_video::Size size);
  };

  struct PixelTexture {
    std::shared_ptr<PixelFrame> NextFrame();
    void Publish(std::shared_ptr<PixelFrame> frame);
    const FlutterDesktopPixelBuffer* Acquire();

    std::array<std::shared_ptr<PixelFrame>, 3> frames;
    std::mutex mutex;
    std::shared_ptr<PixelFrame> latest;
  };

  // Flutter may invoke a texture callback until asynchronous unregister ends.
  // Detach the output before freeing it, without waiting for the raster thread.
  struct TextureWakeup {
    std::mutex mutex;
    VideoOutput* output = nullptr;
    // Set when Flutter asks for the picture, cleared when it is told about a
    // new one. While the video is not on screen nobody asks, so frames stop
    // forcing Flutter to repaint the whole window.
    std::atomic<bool> frame_taken{true};
  };

  std::shared_ptr<PixelTexture> pixel_texture_;
  std::shared_ptr<ANGLESurfaceManager::SharedFrame> shared_frame_;
  std::shared_ptr<TextureWakeup> texture_wakeup_ = std::make_shared<TextureWakeup>();

  // Reports the registered texture ID and, once drawn, its visible size.
  std::function<void(int64_t, int64_t, int64_t)> texture_update_callback_ =
      [](int64_t, int64_t, int64_t) {};
};

#endif  // VIDEO_OUTPUT_H_
