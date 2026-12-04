// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#ifndef ANGLE_SURFACE_MANAGER_H_
#define ANGLE_SURFACE_MANAGER_H_

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <EGL/eglext_angle.h>
#include <EGL/eglplatform.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>

#include <Windows.h>

#include <d3d11.h>
#include <dxgi.h>
#include <wrl.h>

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>

class ANGLESurfaceManager {
 public:
  // Each registered Flutter texture owns its D3D resources until unregister
  // completes, even after this manager switches to a different render target.
  struct SharedFrame {
    bool CopyForFlutter();
    HANDLE handle = nullptr;
    Microsoft::WRL::ComPtr<ID3D11Device> device;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> source;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> target;
    std::shared_ptr<std::mutex> mutex;
    std::atomic<bool> failed{false};

   private:
    bool CanImportOnRasterThread();
    EGLDisplay raster_display_ = EGL_NO_DISPLAY;
    EGLContext raster_context_ = EGL_NO_CONTEXT;
  };

  explicit ANGLESurfaceManager(IDXGIAdapter* flutter_adapter);

  ~ANGLESurfaceManager();

  bool Initialize(int32_t width, int32_t height);
  bool SetSize(int32_t width, int32_t height);
  bool Draw(const std::function<void()>& callback);
  bool ReadPixels(uint8_t* pixels, size_t stride);
  bool MakeCurrent(bool value);

  int32_t width() const { return width_; }
  int32_t height() const { return height_; }
  std::shared_ptr<SharedFrame> shared_frame() const { return shared_frame_; }

 private:
  bool CreateDevice();
  bool CreateContext();
  std::shared_ptr<SharedFrame> CreateSharedFrame(
      const D3D11_TEXTURE2D_DESC& description, ID3D11Texture2D* source);

  int32_t width_ = 0;
  int32_t height_ = 0;
  Microsoft::WRL::ComPtr<IDXGIAdapter> flutter_adapter_;
  std::shared_ptr<std::mutex> mutex_ = std::make_shared<std::mutex>();
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> device_context_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> render_target_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> staging_;
  std::shared_ptr<SharedFrame> shared_frame_;
  EGLDeviceEXT egl_device_ = EGL_NO_DEVICE_EXT;
  EGLSurface surface_ = EGL_NO_SURFACE;
  EGLDisplay display_ = EGL_NO_DISPLAY;
  EGLContext context_ = EGL_NO_CONTEXT;
  EGLConfig config_ = nullptr;
};

#endif  // ANGLE_SURFACE_MANAGER_H_
