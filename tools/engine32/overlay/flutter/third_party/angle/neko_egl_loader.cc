// 32 位移植用：按需加载程序目录里的 ANGLE（libEGL.dll、libGLESv2.dll）。
// 引擎只直接调用少量 EGL 函数，GL 函数全部经 eglGetProcAddress 取得。
// 找不到 DLL 时每个函数都返回失败值，Flutter 会改用软件渲染。
#include <windows.h>

#include <d3d11.h>
#include <dxgi.h>

#include <EGL/egl.h>
#include <EGL/eglext.h>

namespace {

HMODULE LoadBesideExecutable(const wchar_t* name) {
  // 只从程序目录加载，不走 PATH 和当前目录。
  return ::LoadLibraryExW(name, nullptr, LOAD_LIBRARY_SEARCH_APPLICATION_DIR |
                                             LOAD_LIBRARY_SEARCH_SYSTEM32);
}

// 系统默认给的 Direct3D 11 设备是不是靠 CPU 模拟的（没有能用的显卡驱动时就是）。
// 要真的建一次设备才知道：列表里可能有显卡，但它的驱动还不支持 Direct3D。
bool DefaultDeviceIsSoftware() {
  HMODULE module = ::LoadLibraryExW(L"d3d11.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  auto create = module ? reinterpret_cast<PFN_D3D11_CREATE_DEVICE>(
                             reinterpret_cast<void*>(::GetProcAddress(module, "D3D11CreateDevice")))
                       : nullptr;
  ID3D11Device* device = nullptr;
  if (!create || FAILED(create(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
                               D3D11_SDK_VERSION, &device, nullptr, nullptr))) {
    return true;
  }
  bool software = false;
  IDXGIDevice* dxgi_device = nullptr;
  if (SUCCEEDED(device->QueryInterface(__uuidof(IDXGIDevice), reinterpret_cast<void**>(&dxgi_device)))) {
    IDXGIAdapter* adapter = nullptr;
    if (SUCCEEDED(dxgi_device->GetAdapter(&adapter))) {
      DXGI_ADAPTER_DESC desc = {};
      // Microsoft Basic Render Driver
      software = SUCCEEDED(adapter->GetDesc(&desc)) && desc.VendorId == 0x1414 && desc.DeviceId == 0x8c;
      adapter->Release();
    }
    dxgi_device->Release();
  }
  device->Release();
  return software;
}

// 不用显卡时交给 Flutter 的软件渲染，免得 ANGLE 再经过同样靠 CPU 的 WARP 绕一圈。
// 环境变量 NEKOPLAYER_SOFTWARE_RENDERING：0 强制用显卡，其他值强制用软件渲染，不设则自动判断。
bool UseSoftwareRendering() {
  wchar_t value[8] = {};
  if (::GetEnvironmentVariableW(L"NEKOPLAYER_SOFTWARE_RENDERING", value, 8) != 0) {
    return value[0] != L'0';
  }
  return DefaultDeviceIsSoftware();
}

HMODULE EglModule() {
  static HMODULE module = []() -> HMODULE {
    if (UseSoftwareRendering()) {
      return nullptr;
    }
    HMODULE gles = LoadBesideExecutable(L"libGLESv2.dll");
    return gles ? LoadBesideExecutable(L"libEGL.dll") : nullptr;
  }();
  return module;
}

FARPROC Lookup(const char* name) {
  HMODULE module = EglModule();
  return module ? ::GetProcAddress(module, name) : nullptr;
}

FARPROC LookupExtension(const char* name) {
  if (FARPROC direct = Lookup(name)) {
    return direct;
  }
  using GetProc = __eglMustCastToProperFunctionPointerType(EGLAPIENTRY*)(const char*);
  static auto get_proc = reinterpret_cast<GetProc>(Lookup("eglGetProcAddress"));
  return get_proc ? reinterpret_cast<FARPROC>(get_proc(name)) : nullptr;
}

}  // namespace

extern "C" {

EGLBoolean EGLAPIENTRY eglInitialize(EGLDisplay dpy, EGLint* major, EGLint* minor) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLint* major, EGLint* minor);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglInitialize"));
  return fn ? fn(dpy, major, minor) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglTerminate(EGLDisplay dpy) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglTerminate"));
  return fn ? fn(dpy) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglMakeCurrent(EGLDisplay dpy, EGLSurface draw, EGLSurface read, EGLContext ctx) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface draw, EGLSurface read, EGLContext ctx);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglMakeCurrent"));
  return fn ? fn(dpy, draw, read, ctx) : EGL_FALSE;
}

EGLContext EGLAPIENTRY eglGetCurrentContext(void) {
  using Fn = EGLContext(EGLAPIENTRY*)(void);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetCurrentContext"));
  return fn ? fn() : EGL_NO_CONTEXT;
}

EGLSurface EGLAPIENTRY eglGetCurrentSurface(EGLint readdraw) {
  using Fn = EGLSurface(EGLAPIENTRY*)(EGLint readdraw);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetCurrentSurface"));
  return fn ? fn(readdraw) : EGL_NO_SURFACE;
}

EGLDisplay EGLAPIENTRY eglGetCurrentDisplay(void) {
  using Fn = EGLDisplay(EGLAPIENTRY*)(void);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetCurrentDisplay"));
  return fn ? fn() : EGL_NO_DISPLAY;
}

EGLBoolean EGLAPIENTRY eglDestroySurface(EGLDisplay dpy, EGLSurface surface) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface surface);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglDestroySurface"));
  return fn ? fn(dpy, surface) : EGL_FALSE;
}

EGLContext EGLAPIENTRY eglCreateContext(EGLDisplay dpy, EGLConfig config, EGLContext share_context, const EGLint* attrib_list) {
  using Fn = EGLContext(EGLAPIENTRY*)(EGLDisplay dpy, EGLConfig config, EGLContext share_context, const EGLint* attrib_list);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglCreateContext"));
  return fn ? fn(dpy, config, share_context, attrib_list) : EGL_NO_CONTEXT;
}

EGLBoolean EGLAPIENTRY eglDestroyContext(EGLDisplay dpy, EGLContext ctx) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLContext ctx);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglDestroyContext"));
  return fn ? fn(dpy, ctx) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglSwapBuffers(EGLDisplay dpy, EGLSurface surface) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface surface);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglSwapBuffers"));
  return fn ? fn(dpy, surface) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglSwapInterval(EGLDisplay dpy, EGLint interval) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLint interval);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglSwapInterval"));
  return fn ? fn(dpy, interval) : EGL_FALSE;
}

EGLSurface EGLAPIENTRY eglCreateWindowSurface(EGLDisplay dpy, EGLConfig config, EGLNativeWindowType win, const EGLint* attrib_list) {
  using Fn = EGLSurface(EGLAPIENTRY*)(EGLDisplay dpy, EGLConfig config, EGLNativeWindowType win, const EGLint* attrib_list);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglCreateWindowSurface"));
  return fn ? fn(dpy, config, win, attrib_list) : EGL_NO_SURFACE;
}

EGLSurface EGLAPIENTRY eglCreatePbufferSurface(EGLDisplay dpy, EGLConfig config, const EGLint* attrib_list) {
  using Fn = EGLSurface(EGLAPIENTRY*)(EGLDisplay dpy, EGLConfig config, const EGLint* attrib_list);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglCreatePbufferSurface"));
  return fn ? fn(dpy, config, attrib_list) : EGL_NO_SURFACE;
}

EGLSurface EGLAPIENTRY eglCreatePbufferFromClientBuffer(EGLDisplay dpy, EGLenum buftype, EGLClientBuffer buffer, EGLConfig config, const EGLint* attrib_list) {
  using Fn = EGLSurface(EGLAPIENTRY*)(EGLDisplay dpy, EGLenum buftype, EGLClientBuffer buffer, EGLConfig config, const EGLint* attrib_list);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglCreatePbufferFromClientBuffer"));
  return fn ? fn(dpy, buftype, buffer, config, attrib_list) : EGL_NO_SURFACE;
}

EGLBoolean EGLAPIENTRY eglChooseConfig(EGLDisplay dpy, const EGLint* attrib_list, EGLConfig* configs, EGLint config_size, EGLint* num_config) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, const EGLint* attrib_list, EGLConfig* configs, EGLint config_size, EGLint* num_config);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglChooseConfig"));
  return fn ? fn(dpy, attrib_list, configs, config_size, num_config) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglGetConfigAttrib(EGLDisplay dpy, EGLConfig config, EGLint attribute, EGLint* value) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLConfig config, EGLint attribute, EGLint* value);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetConfigAttrib"));
  return fn ? fn(dpy, config, attribute, value) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglBindTexImage(EGLDisplay dpy, EGLSurface surface, EGLint buffer) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface surface, EGLint buffer);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglBindTexImage"));
  return fn ? fn(dpy, surface, buffer) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglReleaseTexImage(EGLDisplay dpy, EGLSurface surface, EGLint buffer) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface surface, EGLint buffer);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglReleaseTexImage"));
  return fn ? fn(dpy, surface, buffer) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglBindAPI(EGLenum api) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLenum api);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglBindAPI"));
  return fn ? fn(api) : EGL_FALSE;
}

const char* EGLAPIENTRY eglQueryString(EGLDisplay dpy, EGLint name) {
  using Fn = const char*(EGLAPIENTRY*)(EGLDisplay dpy, EGLint name);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglQueryString"));
  return fn ? fn(dpy, name) : nullptr;
}

EGLBoolean EGLAPIENTRY eglQuerySurface(EGLDisplay dpy, EGLSurface surface, EGLint attribute, EGLint* value) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface surface, EGLint attribute, EGLint* value);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglQuerySurface"));
  return fn ? fn(dpy, surface, attribute, value) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglSurfaceAttrib(EGLDisplay dpy, EGLSurface surface, EGLint attribute, EGLint value) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLSurface surface, EGLint attribute, EGLint value);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglSurfaceAttrib"));
  return fn ? fn(dpy, surface, attribute, value) : EGL_FALSE;
}

EGLDisplay EGLAPIENTRY eglGetDisplay(EGLNativeDisplayType display_id) {
  using Fn = EGLDisplay(EGLAPIENTRY*)(EGLNativeDisplayType display_id);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetDisplay"));
  return fn ? fn(display_id) : EGL_NO_DISPLAY;
}

EGLint EGLAPIENTRY eglGetError(void) {
  using Fn = EGLint(EGLAPIENTRY*)(void);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetError"));
  return fn ? fn() : EGL_NOT_INITIALIZED;
}

__eglMustCastToProperFunctionPointerType EGLAPIENTRY eglGetProcAddress(const char* procname) {
  using Fn = __eglMustCastToProperFunctionPointerType(EGLAPIENTRY*)(const char* procname);
  static auto fn = reinterpret_cast<Fn>(Lookup("eglGetProcAddress"));
  return fn ? fn(procname) : nullptr;
}

EGLDisplay EGLAPIENTRY eglGetPlatformDisplayEXT(EGLenum platform, void* native_display, const EGLint* attrib_list) {
  using Fn = EGLDisplay(EGLAPIENTRY*)(EGLenum platform, void* native_display, const EGLint* attrib_list);
  static auto fn = reinterpret_cast<Fn>(LookupExtension("eglGetPlatformDisplayEXT"));
  return fn ? fn(platform, native_display, attrib_list) : EGL_NO_DISPLAY;
}

EGLBoolean EGLAPIENTRY eglQueryDisplayAttribEXT(EGLDisplay dpy, EGLint attribute, EGLAttrib* value) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDisplay dpy, EGLint attribute, EGLAttrib* value);
  static auto fn = reinterpret_cast<Fn>(LookupExtension("eglQueryDisplayAttribEXT"));
  return fn ? fn(dpy, attribute, value) : EGL_FALSE;
}

EGLBoolean EGLAPIENTRY eglQueryDeviceAttribEXT(EGLDeviceEXT device, EGLint attribute, EGLAttrib* value) {
  using Fn = EGLBoolean(EGLAPIENTRY*)(EGLDeviceEXT device, EGLint attribute, EGLAttrib* value);
  static auto fn = reinterpret_cast<Fn>(LookupExtension("eglQueryDeviceAttribEXT"));
  return fn ? fn(device, attribute, value) : EGL_FALSE;
}

}  // extern "C"
