/* 最小的 Flutter 窗口程序，用来验证 32 位引擎。用法: fltest.exe 秒数 [impeller 0/1] [宽 高] */
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <flutter_windows.h>
static HWND child;
static FlutterDesktopViewControllerRef vc;
static LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l) {
  LRESULT r = 0;
  if (vc) { int took = FlutterDesktopViewControllerHandleTopLevelWindowProc(vc, h, m, w, l, &r); if (getenv("FLTRACE")) printf("  消息 %x 处理=%d r=%ld\n", m, took, (long)r); if (took) return r; }
  switch (m) {
    case WM_SIZE: if (child) { RECT c; GetClientRect(h, &c); MoveWindow(child, 0, 0, c.right, c.bottom, TRUE); } return 0;
    case WM_ACTIVATE: if (child) SetFocus(child); return 0;
    case WM_CLOSE: DestroyWindow(h); return 0;
    case WM_DESTROY: PostQuitMessage(0); return 0;
  }
  r = DefWindowProcW(h, m, w, l); if (getenv("FLTRACE") && m <= 0x83) printf("  消息 %x 默认处理返回 %ld\n", m, (long)r); return r;
}
static bool save_bmp(HWND h, const char *path) {
  RECT c; GetClientRect(h, &c); int w = c.right, hh = c.bottom;
  HDC s = GetDC(h), d = CreateCompatibleDC(s); BITMAPINFO bi = {{sizeof(BITMAPINFOHEADER), w, hh, 1, 24, BI_RGB}}; void *bits;
  HBITMAP b = CreateDIBSection(d, &bi, DIB_RGB_COLORS, &bits, NULL, 0); HGDIOBJ o = SelectObject(d, b);
  BOOL ok = BitBlt(d, 0, 0, w, hh, s, 0, 0, SRCCOPY); GdiFlush();
  DWORD row = (w * 3 + 3) & ~3u, size = row * hh; BITMAPFILEHEADER fh = {0x4D42, sizeof(fh) + sizeof(BITMAPINFOHEADER) + size, 0, 0, sizeof(fh) + sizeof(BITMAPINFOHEADER)};
  FILE *f = fopen(path, "wb"); if (f) { fwrite(&fh, sizeof fh, 1, f); fwrite(&bi.bmiHeader, sizeof(BITMAPINFOHEADER), 1, f); fwrite(bits, size, 1, f); fclose(f); }
  SelectObject(d, o); DeleteObject(b); DeleteDC(d); ReleaseDC(h, s); return ok && f;
}
int main(int argc, char **argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  int secs = argc > 1 ? atoi(argv[1]) : 10, imp = argc > 2 ? atoi(argv[2]) : 0, W = argc > 4 ? atoi(argv[3]) : 800, H = argc > 4 ? atoi(argv[4]) : 480;
  DWORD t0 = GetTickCount();
  FlutterDesktopEngineProperties p = {0};
  p.assets_path = L"data\\flutter_assets"; p.icu_data_path = L"data\\icudtl.dat"; p.aot_library_path = L"data\\app.so";
  p.impeller_switch = imp ? EnabledImpeller : DisabledImpeller;
  FlutterDesktopEngineRef e = FlutterDesktopEngineCreate(&p); printf("[runner] 引擎对象 %s\n", e ? "已创建" : "创建失败"); if (!e) return 2;
  vc = FlutterDesktopViewControllerCreate(W, H, e); printf("[runner] 视图 %s，用时 %lu ms\n", vc ? "已创建" : "创建失败", GetTickCount() - t0); if (!vc) return 3;
  child = FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(vc));
  WNDCLASSW wc = {0}; wc.lpfnWndProc = proc; wc.hInstance = GetModuleHandleW(NULL); wc.lpszClassName = L"FLTEST"; wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW); ATOM atom = RegisterClassW(&wc); DWORD e1 = GetLastError();
  RECT r = {0, 0, W, H}; AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW, FALSE);
  HWND top = CreateWindowExW(0, L"FLTEST", L"Flutter ARM32 测试", WS_OVERLAPPEDWINDOW, 20, 20, r.right - r.left, r.bottom - r.top, NULL, NULL, wc.hInstance, NULL);
  if (!top) printf("[runner] 建窗失败 %lu，注册 %d %lu\n", GetLastError(), atom, e1);
  printf("[runner] 顶层窗口 %p，画面窗口 %p，线程 %lu\n", (void *)top, (void *)child, GetCurrentThreadId());
  SetParent(child, top); MoveWindow(child, 0, 0, W, H, TRUE); ShowWindow(top, SW_SHOW); SetFocus(child);
  UINT_PTR quit = SetTimer(NULL, 0, secs * 1000, NULL), click = SetTimer(NULL, 0, secs * 500, NULL); MSG m;
  while (GetMessageW(&m, NULL, 0, 0)) {
    if (m.message == WM_TIMER && m.hwnd == NULL && m.wParam == click) { KillTimer(NULL, click); LPARAM at = MAKELPARAM(295, 196); for (int i = 0; i < 3; i++) { SendMessageW(child, WM_MOUSEMOVE, 0, at); SendMessageW(child, WM_LBUTTONDOWN, MK_LBUTTON, at); SendMessageW(child, WM_LBUTTONUP, 0, at); } printf("[runner] 已模拟点击 3 次\n"); continue; }
    if (m.message == WM_TIMER && m.hwnd == NULL && m.wParam == quit) { printf("[runner] 截图 %s\n", save_bmp(child, "shot.bmp") ? "成功" : "失败"); DWORD owner = GetWindowThreadProcessId(top, NULL); BOOL ok = DestroyWindow(top); printf("[runner] DestroyWindow(%p) %d 错误 %lu，窗口属于线程 %lu，当前线程 %lu\n", (void *)top, ok, ok ? 0 : GetLastError(), owner, GetCurrentThreadId()); continue; }
    TranslateMessage(&m); DispatchMessageW(&m);
  }
  FlutterDesktopViewControllerDestroy(vc); printf("[runner] 正常退出\n"); return 0;
}
