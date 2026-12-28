// GL 函数全部经 eglGetProcAddress 取得，这里不需要转发。
//
// Skia 的桌面 OpenGL 后端会引用下面两个 WGL 函数，但引擎在 Windows 上只走 ANGLE，从不调用它们。
// 32 位 ARM 的 Windows 没有 opengl32.dll，导入它会让整个引擎加载失败，所以在这里给出空实现。
#include <windows.h>

namespace {
PROC WINAPI NoProcAddress(LPCSTR) {
  return nullptr;
}
HGLRC WINAPI NoContext() {
  return nullptr;
}
}  // namespace

extern "C" {
PROC(WINAPI* __imp_wglGetProcAddress)(LPCSTR) = NoProcAddress;
HGLRC(WINAPI* __imp_wglGetCurrentContext)() = NoContext;
}
