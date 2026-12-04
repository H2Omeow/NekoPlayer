// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "video_output_manager.h"

#include <utility>

VideoOutputManager::VideoOutputManager(
    flutter::PluginRegistrarWindows* registrar)
    : registrar_(registrar) {}

void VideoOutputManager::Create(
    int64_t handle,
    VideoOutputConfiguration configuration,
    std::function<void(int64_t, int64_t, int64_t)> texture_update_callback) {
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
  if (configuration.enable_hardware_acceleration) {
    registrar_->GetGraphicsAdapter(adapter.GetAddressOf());
  }
  operations_.Post([this, handle, configuration, adapter = std::move(adapter),
                    callback = std::move(texture_update_callback)]() mutable {
    if (video_outputs_.find(handle) == video_outputs_.end()) {
      auto instance = std::make_unique<VideoOutput>(
          handle, configuration, registrar_, thread_pool_.get(), adapter.Get());
      instance->SetTextureUpdateCallback(std::move(callback));
      video_outputs_.insert(std::make_pair(handle, std::move(instance)));
    }
  });
}

void VideoOutputManager::SetSize(int64_t handle,
                                 std::optional<int64_t> width,
                                 std::optional<int64_t> height) {
  operations_.Post([this, handle, width, height]() {
    const auto output = video_outputs_.find(handle);
    if (output != video_outputs_.end()) {
      output->second->SetSize(width, height);
    }
  });
}

void VideoOutputManager::Dispose(int64_t handle,
                                 std::function<void()> on_disposed) {
  operations_.Post([this, handle, on_disposed = std::move(on_disposed)]() {
    video_outputs_.erase(handle);
    on_disposed();
  });
}

VideoOutputManager::~VideoOutputManager() = default;
