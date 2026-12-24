// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "video_output.h"

#include <utility>

namespace {
bool SetStringProperty(mpv_handle* handle, const char* name, const char* value) {
  const int status = mpv_set_property_async(handle, 0, name, MPV_FORMAT_STRING,
                                            &value);
  if (status < 0) {
    std::cerr << "media_kit: Could not queue Windows video property " << name
              << ": " << mpv_error_string(status) << std::endl;
  }
  return status >= 0;
}

void SkipFrame(mpv_render_context* context) {
  int skip = 1;
  mpv_render_param params[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &skip},
                              {MPV_RENDER_PARAM_INVALID, nullptr}};
  mpv_render_context_render(context, params);
}
}  // namespace

VideoOutput::VideoOutput(int64_t handle,
                         VideoOutputConfiguration configuration,
                         flutter::PluginRegistrarWindows* registrar,
                         ThreadPool* thread_pool_ref,
                         IDXGIAdapter* flutter_adapter)
    : width_(configuration.width),
      height_(configuration.height),
      prefer_hardware_(configuration.enable_hardware_acceleration),
      force_pixel_transfer_(configuration.force_pixel_transfer),
      handle_(reinterpret_cast<mpv_handle*>(handle)),
      registrar_(registrar),
      thread_pool_ref_(thread_pool_ref) {
  texture_wakeup_->output = this;
  thread_pool_ref_->Post([this, flutter_adapter]() {
    // Without these, mpv_render_context_render() waits up to 50 ms for the
    // frame's display time while holding the surface mutex that Flutter's
    // raster thread also needs. Both were set before the 1.5.1 rewrite.
    mpv_set_option_string(handle_, "video-sync", "audio");
    mpv_set_option_string(handle_, "video-timing-offset", "0");
    if (prefer_hardware_ && StartGpuRenderer(flutter_adapter) && Resize() &&
        StartFrameUpdates()) {
      return;
    }
    if (prefer_hardware_) {
      std::cerr << "media_kit: Windows GPU output could not initialize; "
                   "trying software rendering with copy-back decoding"
                << std::endl;
      FreeRenderContext();
      ReleaseTexture();
      surface_manager_.reset();
    }
    if (!StartSoftwareRenderer() || !Resize() || !StartFrameUpdates()) {
      FreeRenderContext();
      ReleaseTexture();
    }
  }).get();
}

bool VideoOutput::StartGpuRenderer(IDXGIAdapter* flutter_adapter) {
  surface_manager_ = std::make_unique<ANGLESurfaceManager>(flutter_adapter);
  if (!surface_manager_->Initialize(1, 1) ||
      !surface_manager_->MakeCurrent(true)) {
    return false;
  }
  mpv_opengl_init_params gl_init_params{
      [](void*, const char* name) {
        return reinterpret_cast<void*>(eglGetProcAddress(name));
      },
      nullptr,
  };
  char api[] = MPV_RENDER_API_TYPE_OPENGL;
  mpv_render_param params[] = {
      {MPV_RENDER_PARAM_API_TYPE, api},
      {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init_params},
      {MPV_RENDER_PARAM_INVALID, nullptr},
  };
  const int status = mpv_render_context_create(&render_context_, handle_, params);
  const bool released = surface_manager_->MakeCurrent(false);
  if (status < 0) {
    std::cerr << "media_kit: Windows OpenGL renderer: "
              << mpv_error_string(status) << std::endl;
  }
  return status >= 0 && released;
}

bool VideoOutput::StartSoftwareRenderer() {
  // Copy-back can decode on the GPU without a GPU renderer. On a device or
  // codec that cannot use it, mpv chooses software decoding on its own.
  if (!SetStringProperty(handle_, "hwdec",
                         prefer_hardware_ ? "d3d11va-copy" : "no")) {
    return false;
  }
  char api[] = MPV_RENDER_API_TYPE_SW;
  mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, api},
                              {MPV_RENDER_PARAM_INVALID, nullptr}};
  const int status = mpv_render_context_create(&render_context_, handle_, params);
  if (status < 0) {
    std::cerr << "media_kit: Windows software renderer: "
              << mpv_error_string(status) << std::endl;
  }
  return status >= 0;
}

bool VideoOutput::StartFrameUpdates() {
  if (surface_manager_ && !surface_manager_->MakeCurrent(true)) return false;
  mpv_render_context_set_update_callback(
      render_context_,
      [](void* context) { static_cast<VideoOutput*>(context)->NotifyRender(); },
      this);
  return !surface_manager_ || surface_manager_->MakeCurrent(false);
}

void VideoOutput::FreeRenderContext() {
  if (!render_context_) return;
  if (surface_manager_) surface_manager_->MakeCurrent(true);
  mpv_render_context_set_update_callback(render_context_, nullptr, nullptr);
  mpv_render_context_free(std::exchange(render_context_, nullptr));
  if (surface_manager_) surface_manager_->MakeCurrent(false);
}

void VideoOutput::ReleaseTexture() {
  const auto id = std::exchange(texture_id_, 0);
  auto texture = std::move(texture_);
  shared_frame_.reset();
  pixel_texture_.reset();
  if (id > 0) {
    // The raster thread can still be using the old callback. Keep its
    // resources alive without waiting for Flutter during shutdown.
    registrar_->texture_registrar()->UnregisterTexture(
        id, [texture = std::move(texture)]() {});
  }
}

VideoOutput::~VideoOutput() {
  destroyed_ = true;
  {
    std::lock_guard<std::mutex> lock(texture_wakeup_->mutex);
    texture_wakeup_->output = nullptr;
  }
  thread_pool_ref_->Post([this]() {
    FreeRenderContext();
    ReleaseTexture();
    surface_manager_.reset();
  }).wait();
  // An mpv update callback might have posted work while detaching.
  thread_pool_ref_->Post([]() {}).wait();
}

void VideoOutput::FallBackToSoftware(const char* reason) {
  std::cerr << "media_kit: Windows GPU output failed (" << reason
            << "); trying software rendering with copy-back decoding"
            << std::endl;
  FreeRenderContext();
  surface_manager_.reset();
  ReleaseTexture();
  has_rendered_frame_ = false;
  readback_ = false;
  // Freeing the old context deselects video but can leave the vid option
  // set to auto. Force a real selection change on the same media.
  if (!StartSoftwareRenderer() || !Resize() || !StartFrameUpdates() ||
      !SetStringProperty(handle_, "vid", "no") ||
      !SetStringProperty(handle_, "vid", "auto")) {
    FreeRenderContext();
    ReleaseTexture();
    texture_update_callback_(-1, 0, 0);
  }
}

void VideoOutput::NotifyRender() {
  if (destroyed_ || render_pending_.exchange(true)) return;
  thread_pool_ref_->Post([this]() {
    render_pending_ = false;
    if (!destroyed_) Render();
  });
}

void VideoOutput::SetTextureUpdateCallback(
    std::function<void(int64_t, int64_t, int64_t)> callback) {
  thread_pool_ref_->Post([this, callback = std::move(callback)]() mutable {
    texture_update_callback_ = std::move(callback);
    const auto id = texture_id_ > 0 ? texture_id_ : int64_t{-1};
    const bool show = id > 0 && has_rendered_frame_ && has_video_size_;
    texture_update_callback_(id, show ? output_size_.width : 0,
                             show ? output_size_.height : 0);
  }).get();
}

void VideoOutput::SetSize(std::optional<int64_t> width,
                          std::optional<int64_t> height) {
  if (!width || !height || *width <= 0 || *height <= 0) return;
  thread_pool_ref_->Post([this, width, height]() {
    if (destroyed_ || !render_context_) return;
    const bool dimensions_changed = width_ != width || height_ != height;
    report_frame_ = report_frame_ || !has_video_size_;
    has_video_size_ = true;
    width_ = width;
    height_ = height;
    if (!Resize()) {
      if (surface_manager_) FallBackToSoftware("resize");
      return;
    }
    Render(dimensions_changed || report_frame_);
  });
}

bool VideoOutput::RegisterPixelTexture() {
  if (pixel_texture_) return true;
  auto pixels = std::make_shared<PixelTexture>();
  auto texture = std::make_shared<flutter::TextureVariant>(
      flutter::PixelBufferTexture([pixels, wakeup = texture_wakeup_](auto, auto) {
        wakeup->frame_taken = true;
        return pixels->Acquire();
      }));
  const auto id = registrar_->texture_registrar()->RegisterTexture(texture.get());
  if (id <= 0) return false;
  ReleaseTexture();
  texture_ = std::move(texture);
  texture_id_ = id;
  pixel_texture_ = std::move(pixels);
  texture_wakeup_->frame_taken = true;
  readback_ = surface_manager_ != nullptr;
  report_frame_ = true;
  if (readback_) {
    std::cerr << "media_kit: Windows using pixel transfer with GPU rendering"
              << std::endl;
  }
  return true;
}

bool VideoOutput::Resize() {
  const software_video::Size requested{(std::max)(width_.value_or(1), int64_t{1}),
                                       (std::max)(height_.value_or(1), int64_t{1})};
  const auto size = !surface_manager_ || readback_
                        ? software_video::Fit(requested)
                        : requested;
  if (surface_manager_) {
    if (size.width > D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION ||
        size.height > D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION ||
        !surface_manager_->SetSize(static_cast<int32_t>(size.width),
                                   static_cast<int32_t>(size.height))) {
      return false;
    }
    if (force_pixel_transfer_ && !readback_) {
      if (!RegisterPixelTexture()) return false;
      return Resize();
    }
    const auto frame = surface_manager_->shared_frame();
    if (!readback_ && (!texture_ || frame != shared_frame_)) {
      if (frame) {
        auto descriptor = std::make_shared<FlutterDesktopGpuSurfaceDescriptor>();
        descriptor->struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
        descriptor->handle = frame->handle;
        descriptor->width = descriptor->visible_width = static_cast<size_t>(size.width);
        descriptor->height = descriptor->visible_height = static_cast<size_t>(size.height);
        descriptor->format = kFlutterDesktopPixelFormatBGRA8888;
        auto texture = std::make_shared<flutter::TextureVariant>(
            flutter::GpuSurfaceTexture(
                kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
                [frame, descriptor, wakeup = texture_wakeup_](auto, auto)
                    -> const FlutterDesktopGpuSurfaceDescriptor* {
                  // Before the copy: a frame drawn during it still gets shown.
                  wakeup->frame_taken = true;
                  if (frame->failed) return nullptr;
                  if (frame->CopyForFlutter()) return descriptor.get();
                  if (!frame->failed.exchange(true)) {
                    std::lock_guard<std::mutex> lock(wakeup->mutex);
                    if (wakeup->output) {
                      // A paused player may never produce another mpv update.
                      wakeup->output->NotifyRender();
                    }
                  }
                  return nullptr;
                }));
        const auto id = registrar_->texture_registrar()->RegisterTexture(texture.get());
        if (id > 0) {
          ReleaseTexture();
          texture_ = std::move(texture);
          texture_id_ = id;
          shared_frame_ = frame;
          texture_wakeup_->frame_taken = true;
          report_frame_ = true;
        }
      }
      if (!shared_frame_ || frame != shared_frame_) {
        // A failed or unavailable shared surface does not imply a failed
        // decoder. Keep ANGLE and use an RGBA texture over the same output.
        if (!RegisterPixelTexture()) return false;
        return Resize();
      }
    }
  } else if (!RegisterPixelTexture()) {
    return false;
  }
  if (output_size_.width != size.width || output_size_.height != size.height) {
    output_size_ = size;
    report_frame_ = true;
  }
  return true;
}

void VideoOutput::Render(bool redraw) {
  if (texture_id_ <= 0 || !render_context_) return;
  if (shared_frame_ && shared_frame_->failed) {
    if (!RegisterPixelTexture() || !Resize()) {
      FallBackToSoftware("shared texture transfer");
      return;
    }
    redraw = true;
  }

  const auto needs_frame = [&]() {
    const auto flags = mpv_render_context_update(render_context_);
    return (flags & MPV_RENDER_UPDATE_FRAME) || (redraw && has_rendered_frame_);
  };
  int status = 0;
  if (surface_manager_) {
    bool drew = false;
    const bool ok = surface_manager_->Draw([&]() {
      if (!needs_frame()) return;
      mpv_opengl_fbo fbo{0, surface_manager_->width(),
                          surface_manager_->height(), 0};
      mpv_render_param params[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
                                  {MPV_RENDER_PARAM_INVALID, nullptr}};
      status = mpv_render_context_render(render_context_, params);
      drew = true;
    });
    if (!ok || status < 0) {
      FallBackToSoftware("ANGLE render");
      return;
    }
    if (!drew) return;
    has_rendered_frame_ = true;
    if (readback_) {
      auto frame = pixel_texture_->NextFrame();
      if (!frame) return;
      const auto stride = frame->Prepare(output_size_);
      if (!surface_manager_->ReadPixels(frame->pixels.data(), stride)) {
        FallBackToSoftware("D3D11 readback");
        return;
      }
      pixel_texture_->Publish(std::move(frame));
    }
  } else {
    if (!needs_frame()) return;
    auto frame = pixel_texture_->NextFrame();
    if (!frame) {
      SkipFrame(render_context_);
      return;
    }
    int size[] = {static_cast<int>(output_size_.width),
                  static_cast<int>(output_size_.height)};
    size_t stride = frame->Prepare(output_size_);
    char format[] = "rgb0";
    mpv_render_param params[] = {{MPV_RENDER_PARAM_SW_SIZE, size},
                                {MPV_RENDER_PARAM_SW_FORMAT, format},
                                {MPV_RENDER_PARAM_SW_STRIDE, &stride},
                                {MPV_RENDER_PARAM_SW_POINTER, frame->pixels.data()},
                                {MPV_RENDER_PARAM_INVALID, nullptr}};
    status = mpv_render_context_render(render_context_, params);
    if (status < 0) {
      std::cerr << "media_kit: Windows software frame: "
                << mpv_error_string(status) << std::endl;
      FreeRenderContext();
      ReleaseTexture();
      texture_update_callback_(-1, 0, 0);
      return;
    }
    software_video::MakeOpaque(frame->pixels.data(), frame->pixels.size());
    pixel_texture_->Publish(std::move(frame));
    has_rendered_frame_ = true;
  }
  if (report_frame_ && has_video_size_) {
    report_frame_ = false;
    texture_update_callback_(texture_id_, output_size_.width, output_size_.height);
  }
  // The previous announcement is still waiting: whenever Flutter paints the
  // video again it fetches the newest picture anyway.
  if (texture_wakeup_->frame_taken.exchange(false)) {
    registrar_->texture_registrar()->MarkTextureFrameAvailable(texture_id_);
  }
}

size_t VideoOutput::PixelFrame::Prepare(software_video::Size size) {
  const auto stride = software_video::Stride(size);
  pixels.resize(stride * static_cast<size_t>(size.height));
  descriptor.width = static_cast<size_t>(size.width);
  descriptor.height = static_cast<size_t>(size.height);
  return stride;
}

std::shared_ptr<VideoOutput::PixelFrame> VideoOutput::PixelTexture::NextFrame() {
  for (auto& frame : frames) {
    if (!frame) frame = std::make_shared<PixelFrame>();
    if (frame.use_count() == 1) return frame;
  }
  return nullptr;
}

void VideoOutput::PixelTexture::Publish(std::shared_ptr<PixelFrame> frame) {
  std::lock_guard<std::mutex> lock(mutex);
  latest = std::move(frame);
}

const FlutterDesktopPixelBuffer* VideoOutput::PixelTexture::Acquire() {
  std::lock_guard<std::mutex> lock(mutex);
  if (!latest) return nullptr;
  struct ReadLease {
    std::shared_ptr<PixelFrame> frame;
    FlutterDesktopPixelBuffer buffer;
  };
  auto* lease = new ReadLease{latest, latest->descriptor};
  lease->buffer.buffer = latest->pixels.data();
  lease->buffer.release_context = lease;
  lease->buffer.release_callback = [](void* context) {
    delete static_cast<ReadLease*>(context);
  };
  return &lease->buffer;
}
