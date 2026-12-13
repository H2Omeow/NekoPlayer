// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.
#include "angle_surface_manager.h"

#include <d3d10.h>

#include <iostream>
#include <utility>

#pragma comment(lib, "d3d11.lib")

namespace {
bool CheckEgl(bool ok, const char* operation) {
  if (!ok) {
    std::cerr << "media_kit: ANGLE: " << operation << " failed (EGL "
              << eglGetError() << ')' << std::endl;
  }
  return ok;
}
}  // namespace

ANGLESurfaceManager::ANGLESurfaceManager(IDXGIAdapter* flutter_adapter)
    : flutter_adapter_(flutter_adapter) {}

ANGLESurfaceManager::~ANGLESurfaceManager() {
  if (display_ != EGL_NO_DISPLAY) {
    if (context_ != EGL_NO_CONTEXT && eglGetCurrentContext() == context_) {
      MakeCurrent(false);
    }
    if (surface_ != EGL_NO_SURFACE) eglDestroySurface(display_, surface_);
    if (context_ != EGL_NO_CONTEXT) eglDestroyContext(display_, context_);
    eglTerminate(display_);
  }
  if (egl_device_ != EGL_NO_DEVICE_EXT) {
    const auto release_device = reinterpret_cast<PFNEGLRELEASEDEVICEANGLEPROC>(
        eglGetProcAddress("eglReleaseDeviceANGLE"));
    if (release_device) release_device(egl_device_);
  }
}

bool ANGLESurfaceManager::Initialize(int32_t width, int32_t height) {
  return CreateDevice() && CreateContext() && SetSize(width, height);
}

bool ANGLESurfaceManager::CreateDevice() {
  constexpr D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1,
                                        D3D_FEATURE_LEVEL_11_0,
                                        D3D_FEATURE_LEVEL_10_1,
                                        D3D_FEATURE_LEVEL_10_0,
                                        D3D_FEATURE_LEVEL_9_3};
  const auto type = flutter_adapter_ ? D3D_DRIVER_TYPE_UNKNOWN
                                     : D3D_DRIVER_TYPE_HARDWARE;
  auto create = [&](UINT flags) {
    return D3D11CreateDevice(flutter_adapter_.Get(), type, nullptr, flags,
                             levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
                             device_.ReleaseAndGetAddressOf(), nullptr,
                             device_context_.ReleaseAndGetAddressOf());
  };
  auto hr = create(D3D11_CREATE_DEVICE_BGRA_SUPPORT |
                   D3D11_CREATE_DEVICE_VIDEO_SUPPORT);
  if (FAILED(hr)) {
    // Copy-back can use a separate decoder even when this device cannot offer
    // the video interface required for direct decoding.
    hr = create(D3D11_CREATE_DEVICE_BGRA_SUPPORT);
  }
  if (FAILED(hr)) {
    std::cerr << "media_kit: ANGLE: D3D11CreateDevice failed: " << hr
              << std::endl;
    return false;
  }
  Microsoft::WRL::ComPtr<ID3D10Multithread> multithread;
  if (SUCCEEDED(device_context_.As(&multithread))) {
    multithread->SetMultithreadProtected(TRUE);
  }
  return true;
}

bool ANGLESurfaceManager::CreateContext() {
  const auto create_device = reinterpret_cast<PFNEGLCREATEDEVICEANGLEPROC>(
      eglGetProcAddress("eglCreateDeviceANGLE"));
  const auto get_display = reinterpret_cast<PFNEGLGETPLATFORMDISPLAYEXTPROC>(
      eglGetProcAddress("eglGetPlatformDisplayEXT"));
  if (!create_device || !get_display) {
    std::cerr << "media_kit: ANGLE: D3D11 device interop is unavailable"
              << std::endl;
    return false;
  }
  // Bind ANGLE to the exact device used to create the render target. A
  // default EGL display may independently pick another GPU or WARP.
  egl_device_ = create_device(EGL_D3D11_DEVICE_ANGLE, device_.Get(), nullptr);
  if (!CheckEgl(egl_device_ != EGL_NO_DEVICE_EXT, "eglCreateDeviceANGLE")) {
    return false;
  }
  display_ = get_display(EGL_PLATFORM_DEVICE_EXT, egl_device_, nullptr);
  if (!CheckEgl(display_ != EGL_NO_DISPLAY &&
                    eglInitialize(display_, nullptr, nullptr) == EGL_TRUE,
                "eglInitialize") ||
      !CheckEgl(eglBindAPI(EGL_OPENGL_ES_API) == EGL_TRUE, "eglBindAPI")) {
    return false;
  }

  for (const int version : {3, 2}) {
    const EGLint config_attributes[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, version == 3 ? EGL_OPENGL_ES3_BIT : EGL_OPENGL_ES2_BIT,
        EGL_BIND_TO_TEXTURE_RGBA, EGL_TRUE,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
        EGL_NONE};
    EGLint count = 0;
    if (eglChooseConfig(display_, config_attributes, &config_, 1, &count) ==
            EGL_FALSE ||
        count == 0) {
      continue;
    }
    const EGLint context_attributes[] = {EGL_CONTEXT_CLIENT_VERSION, version,
                                         EGL_NONE};
    context_ = eglCreateContext(display_, config_, EGL_NO_CONTEXT,
                                context_attributes);
    if (context_ != EGL_NO_CONTEXT) return true;
  }
  return CheckEgl(false, "eglCreateContext");
}

bool ANGLESurfaceManager::SetSize(int32_t width, int32_t height) {
  if (width < 1 || height < 1) return false;
  if (width == width_ && height == height_) return true;
  std::lock_guard<std::mutex> lock(*mutex_);
  D3D11_TEXTURE2D_DESC description{};
  description.Width = static_cast<UINT>(width);
  description.Height = static_cast<UINT>(height);
  description.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  description.MipLevels = 1;
  description.ArraySize = 1;
  description.SampleDesc.Count = 1;
  description.Usage = D3D11_USAGE_DEFAULT;
  description.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> target;
  const auto hr = device_->CreateTexture2D(&description, nullptr, &target);
  if (FAILED(hr)) {
    std::cerr << "media_kit: ANGLE: render target allocation failed: " << hr
              << std::endl;
    return false;
  }
  const EGLint attributes[] = {EGL_TEXTURE_TARGET, EGL_TEXTURE_2D,
                               EGL_TEXTURE_FORMAT, EGL_TEXTURE_RGBA, EGL_NONE};
  const auto surface = eglCreatePbufferFromClientBuffer(
      display_, EGL_D3D_TEXTURE_ANGLE, target.Get(), config_, attributes);
  if (!CheckEgl(surface != EGL_NO_SURFACE, "eglCreatePbufferFromClientBuffer")) {
    return false;
  }
  // Validate before replacing the old surface. The producer must not bind
  // this pbuffer as a texture; it draws to the pbuffer's default framebuffer.
  if (!CheckEgl(eglMakeCurrent(display_, surface, surface, context_) == EGL_TRUE,
                "eglMakeCurrent (new target)")) {
    eglDestroySurface(display_, surface);
    return false;
  }
  if (!MakeCurrent(false)) {
    eglDestroySurface(display_, surface);
    return false;
  }
  if (surface_ != EGL_NO_SURFACE) eglDestroySurface(display_, surface_);
  surface_ = surface;
  staging_.Reset();
  render_target_ = std::move(target);
  shared_frame_ = CreateSharedFrame(description, render_target_.Get());
  width_ = width;
  height_ = height;
  return true;
}

std::shared_ptr<ANGLESurfaceManager::SharedFrame>
ANGLESurfaceManager::CreateSharedFrame(const D3D11_TEXTURE2D_DESC& description,
                                       ID3D11Texture2D* source) {
  // Without Flutter's adapter identity we cannot safely share across devices.
  if (!flutter_adapter_) return nullptr;
  auto shared_description = description;
  shared_description.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
  auto frame = std::make_shared<SharedFrame>();
  Microsoft::WRL::ComPtr<IDXGIResource> resource;
  if (FAILED(device_->CreateTexture2D(&shared_description, nullptr,
                                       &frame->target)) ||
      FAILED(frame->target.As(&resource)) ||
      FAILED(resource->GetSharedHandle(&frame->handle)) || !frame->handle) {
    return nullptr;
  }
  frame->source = source;
  frame->device = device_;
  frame->context = device_context_;
  frame->mutex = mutex_;
  return frame;
}

bool ANGLESurfaceManager::MakeCurrent(bool value) {
  return CheckEgl(eglMakeCurrent(display_, value ? surface_ : EGL_NO_SURFACE,
                                 value ? surface_ : EGL_NO_SURFACE,
                                 value ? context_ : EGL_NO_CONTEXT) == EGL_TRUE,
                  value ? "eglMakeCurrent" : "eglMakeCurrent (release)");
}

bool ANGLESurfaceManager::Draw(const std::function<void()>& callback) {
  std::lock_guard<std::mutex> lock(*mutex_);
  if (FAILED(device_->GetDeviceRemovedReason()) || !MakeCurrent(true)) {
    return false;
  }
  callback();
  // glFlush, not glFinish: ANGLE renders on device_, and both consumers of the
  // frame (ReadPixels and SharedFrame::CopyForFlutter) copy it on the same
  // immediate context under the same mutex, so the GPU already runs the copy
  // after the render. glFinish made this highest-priority thread spin until the
  // GPU was done, while holding the mutex Flutter's raster thread waits on.
  glFlush();
  return MakeCurrent(false) && SUCCEEDED(device_->GetDeviceRemovedReason());
}

bool ANGLESurfaceManager::ReadPixels(uint8_t* pixels, size_t stride) {
  std::lock_guard<std::mutex> lock(*mutex_);
  if (!staging_) {
    D3D11_TEXTURE2D_DESC description{};
    render_target_->GetDesc(&description);
    description.Usage = D3D11_USAGE_STAGING;
    description.BindFlags = 0;
    description.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    description.MiscFlags = 0;
    if (FAILED(device_->CreateTexture2D(&description, nullptr, &staging_))) {
      return false;
    }
  }
  device_context_->CopyResource(staging_.Get(), render_target_.Get());
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (FAILED(device_context_->Map(staging_.Get(), 0, D3D11_MAP_READ, 0,
                                 &mapped))) {
    return false;
  }
  // Flutter expects packed RGBA even when D3D pads the BGRA rows.
  for (int y = 0; y < height_; ++y) {
    const auto* src = static_cast<const uint8_t*>(mapped.pData) +
                      static_cast<size_t>(y) * mapped.RowPitch;
    auto* dst = pixels + static_cast<size_t>(y) * stride;
    for (int x = 0; x < width_; ++x, src += 4, dst += 4) {
      dst[0] = src[2];
      dst[1] = src[1];
      dst[2] = src[0];
      dst[3] = 255;
    }
  }
  device_context_->Unmap(staging_.Get(), 0);
  return true;
}

bool ANGLESurfaceManager::SharedFrame::CopyForFlutter() {
  std::lock_guard<std::mutex> lock(*mutex);
  if (FAILED(device->GetDeviceRemovedReason()) || !CanImportOnRasterThread()) {
    return false;
  }
  context->CopyResource(target.Get(), source.Get());
  context->Flush();
  return SUCCEEDED(device->GetDeviceRemovedReason());
}

bool ANGLESurfaceManager::SharedFrame::CanImportOnRasterThread() {
  const auto display = eglGetCurrentDisplay();
  const auto raster_context = eglGetCurrentContext();
  if (display == EGL_NO_DISPLAY || raster_context == EGL_NO_CONTEXT) {
    // Flutter's engine links its own copy of ANGLE into flutter_windows.dll,
    // so its raster context is normally invisible through the ANGLE this
    // plugin loads. Failing here sent every frame through the GPU->CPU->GPU
    // pixel-transfer path (stutter, pegged GPU). The shared texture is created
    // on Flutter's own adapter, which is what opening the handle requires, so
    // trust it as releases before 1.5.1 did. Users whose driver still shows a
    // black picture can turn on the compatibility switch in the video settings,
    // which sets force_pixel_transfer.
    return true;
  }
  if (display == raster_display_ && raster_context == raster_context_) {
    return true;
  }

  // The engine calls this callback before importing the descriptor. Returning
  // a valid handle alone can't tell us whether the consumer can sample it.
  EGLint config_id = 0;
  if (!CheckEgl(eglQueryContext(display, raster_context, EGL_CONFIG_ID,
                               &config_id) == EGL_TRUE,
                "query Flutter context config")) {
    return false;
  }
  const EGLint config_attributes[] = {EGL_CONFIG_ID, config_id, EGL_NONE};
  EGLConfig config = nullptr;
  EGLint count = 0;
  if (!CheckEgl(eglChooseConfig(display, config_attributes, &config, 1,
                                &count) == EGL_TRUE && count == 1,
                "choose Flutter context config")) {
    return false;
  }

  D3D11_TEXTURE2D_DESC texture_desc{};
  target->GetDesc(&texture_desc);
  const EGLint attributes[] = {
      EGL_WIDTH, static_cast<EGLint>(texture_desc.Width),
      EGL_HEIGHT, static_cast<EGLint>(texture_desc.Height),
      EGL_TEXTURE_TARGET, EGL_TEXTURE_2D, EGL_TEXTURE_FORMAT, EGL_TEXTURE_RGBA,
      EGL_NONE};
  const auto surface = eglCreatePbufferFromClientBuffer(
      display, EGL_D3D_TEXTURE_2D_SHARE_HANDLE_ANGLE, handle, config,
      attributes);
  if (!CheckEgl(surface != EGL_NO_SURFACE, "import shared Flutter texture")) {
    return false;
  }

  GLint previous_binding = 0;
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &previous_binding);
  GLuint probe_texture = 0;
  glGenTextures(1, &probe_texture);
  bool imported = false;
  if (probe_texture != 0) {
    glBindTexture(GL_TEXTURE_2D, probe_texture);
    if (CheckEgl(eglBindTexImage(display, surface, EGL_BACK_BUFFER) == EGL_TRUE,
                 "bind shared Flutter texture")) {
      imported = CheckEgl(
          eglReleaseTexImage(display, surface, EGL_BACK_BUFFER) == EGL_TRUE,
          "release shared Flutter texture probe");
    }
    glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(previous_binding));
    glDeleteTextures(1, &probe_texture);
  }
  eglDestroySurface(display, surface);
  if (imported) {
    raster_display_ = display;
    raster_context_ = raster_context;
  }
  return imported;
}
