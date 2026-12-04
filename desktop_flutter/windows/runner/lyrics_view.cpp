#include "lyrics_view.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <utility>

#ifndef NEKO_NO_WEBVIEW2
#include <wrl.h>
#include <WebView2.h>
#endif

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {
const EncodableValue* Find(const EncodableMap& values, const char* key) {
  const auto found = values.find(EncodableValue(key));
  return found == values.end() ? nullptr : &found->second;
}

std::string Text(const EncodableMap& values, const char* key) {
  const auto* value = Find(values, key);
  const auto* text = value == nullptr ? nullptr : std::get_if<std::string>(value);
  return text == nullptr ? "" : *text;
}

double Number(const EncodableMap& values, const char* key) {
  const auto* value = Find(values, key);
  if (value == nullptr) return 0;
  if (const auto* number = std::get_if<double>(value)) return *number;
  if (const auto* number = std::get_if<int64_t>(value)) return static_cast<double>(*number);
  if (const auto* number = std::get_if<int32_t>(value)) return *number;
  return 0;
}

bool Boolean(const EncodableMap& values, const char* key) {
  const auto* value = Find(values, key);
  const auto* boolean = value == nullptr ? nullptr : std::get_if<bool>(value);
  return boolean != nullptr && *boolean;
}

int64_t Integer(const EncodableMap& values, const char* key) {
  const auto* value = Find(values, key);
  if (!value) return 0;
  if (const auto* number = std::get_if<int64_t>(value)) return *number;
  if (const auto* number = std::get_if<int32_t>(value)) return *number;
  return 0;
}

std::wstring Wide(const std::string& value) {
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), static_cast<int>(value.size()), nullptr, 0);
  std::wstring result(length, L'\0');
  if (length > 0) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), static_cast<int>(value.size()), result.data(), length);
  return result;
}

bool IsLocalPage(const std::wstring& uri) {
  return uri.rfind(L"http://127.0.0.1:", 0) == 0;
}

using MethodResultPtr = std::shared_ptr<flutter::MethodResult<EncodableValue>>;

EncodableValue Outcome(bool ok, const std::string& reason,
                       bool waits_for_page_ready = false) {
  EncodableMap values{{EncodableValue("ok"), EncodableValue(ok)}};
  if (!ok) values[EncodableValue("reason")] = EncodableValue(reason);
  if (waits_for_page_ready) {
    values[EncodableValue("waitsForPageReady")] = EncodableValue(true);
  }
  return EncodableValue(values);
}
}  // namespace

#ifdef NEKO_NO_WEBVIEW2

struct LyricsView::State {
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
};

LyricsView::LyricsView(flutter::BinaryMessenger* messenger, HWND, HWND) : state_(std::make_shared<State>()) {
  state_->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "top.nekoh2o/lyrics_view", &flutter::StandardMethodCodec::GetInstance());
  state_->channel->SetMethodCallHandler([](const auto& call, auto result) {
    const std::string reason = "此版本未包含 WebView2 组件";
    if (call.method_name() == "isAvailable") {
      result->Success(EncodableValue(EncodableMap{{EncodableValue("available"), EncodableValue(false)}, {EncodableValue("reason"), EncodableValue(reason)}}));
    } else if (call.method_name() == "create") {
      result->Success(Outcome(false, reason));
    } else {
      result->Success(EncodableValue(EncodableMap{}));
    }
  });
}

LyricsView::~LyricsView() { state_->channel->SetMethodCallHandler(nullptr); }

void LyricsView::HandleMessage(UINT, WPARAM, LPARAM) {}

#else

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

struct LyricsView::State : std::enable_shared_from_this<LyricsView::State> {
  HWND window = nullptr;
  HWND flutter_view = nullptr;
  HWND host = nullptr;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  ComPtr<ICoreWebView2Environment> environment;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> webview;
  EventRegistrationToken navigation_starting{};
  EventRegistrationToken navigation_completed{};
  EventRegistrationToken process_failed{};
  EventRegistrationToken new_window{};
  EventRegistrationToken web_message{};
  MethodResultPtr pending;
  unsigned long long generation = 0;
  int64_t session_id = 0;
  RECT bounds{};
  double rasterization_scale = 1;
  bool visible = false;
  bool controller_visible = false;
  bool page_ready = false;
  bool failed = false;
  COREWEBVIEW2_COLOR background{0xff, 0x14, 0x13, 0x1b};
  std::wstring url;

  static bool Available(std::string* reason) {
    LPWSTR version = nullptr;
    const HRESULT result = GetAvailableCoreWebView2BrowserVersionString(nullptr, &version);
    const bool found = SUCCEEDED(result) && version != nullptr && version[0] != L'\0';
    if (version != nullptr) CoTaskMemFree(version);
    if (!found) *reason = "未安装 Microsoft Edge WebView2 运行时（Windows 11 已内置，Windows 10 可从微软官网安装）";
    return found;
  }

  static std::wstring UserDataFolder() {
    PWSTR root = nullptr;
    std::wstring folder;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr, &root)) && root != nullptr) {
      folder = std::wstring(root) + L"\\NekoPlayer\\WebView2";
      SHCreateDirectoryExW(nullptr, folder.c_str(), nullptr);
    }
    if (root != nullptr) CoTaskMemFree(root);
    return folder;
  }

  void Emit(const char* type, const std::string& message) {
    channel->InvokeMethod("event", std::make_unique<EncodableValue>(EncodableMap{
        {EncodableValue("sessionId"), EncodableValue(session_id)},
        {EncodableValue("type"), EncodableValue(type)},
        {EncodableValue("message"), EncodableValue(message)}}));
  }

  void Resolve(bool ok, const std::string& reason) {
    if (!pending) return;
    auto result = std::move(pending);
    result->Success(Outcome(ok, reason, ok));
  }

  void Fail(const char* type, const std::string& reason) {
    if (failed) return;
    failed = true;
    if (pending) {
      Resolve(false, reason);
      Destroy();
    } else {
      HideHost();
      Emit(type, reason);
    }
  }

  void FailController(HRESULT error) {
    Fail("loadFailed", "无法创建 WebView2 视图（0x" + Hex(error) + "）");
  }

  void Create(const std::string& uri, const COREWEBVIEW2_COLOR& color,
              int64_t id_from_dart, MethodResultPtr result) {
    Destroy();
    std::string reason;
    url = Wide(uri);
    if (!IsLocalPage(url)) {
      result->Success(Outcome(false, "只允许加载本机动态歌词页面"));
      return;
    }
    if (!Available(&reason)) {
      result->Success(Outcome(false, reason));
      return;
    }
    session_id = id_from_dart;
    background = color;
    pending = std::move(result);
    const auto id = generation;
    if (environment) {
      CreateController(id);
      return;
    }
    std::weak_ptr<State> weak = shared_from_this();
    const std::wstring data_folder = UserDataFolder();
    const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, data_folder.empty() ? nullptr : data_folder.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak, id](HRESULT error, ICoreWebView2Environment* created) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) return S_OK;
              if (FAILED(error) || created == nullptr) {
                self->Fail("loadFailed", "无法初始化 WebView2 环境（0x" +
                    Hex(FAILED(error) ? error : E_POINTER) + "）");
                return S_OK;
              }
              self->environment = created;
              self->CreateController(id);
              return S_OK;
            }).Get());
    if (FAILED(started)) {
      Fail("loadFailed", "无法启动 WebView2（0x" + Hex(started) + "）");
    }
  }

  static std::string Hex(HRESULT value) {
    char text[16];
    snprintf(text, sizeof(text), "%08lX", static_cast<unsigned long>(value));
    return text;
  }

  static HRESULT WindowError() {
    const DWORD error = GetLastError();
    return error == ERROR_SUCCESS ? E_FAIL : HRESULT_FROM_WIN32(error);
  }

  void CreateController(unsigned long long id) {
    // Own the clipping and z-order without depending on Chromium's HWNDs.
    host = CreateWindowExW(0, L"STATIC", L"",
                           WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN,
                           0, 0, 1, 1, window, nullptr,
                           GetModuleHandleW(nullptr), nullptr);
    if (!host) {
      FailController(WindowError());
      return;
    }
    std::weak_ptr<State> weak = shared_from_this();
    const HRESULT started = environment->CreateCoreWebView2Controller(
        host,
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [weak, id](HRESULT error, ICoreWebView2Controller* created) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) {
                if (created) created->Close();
                return S_OK;
              }
              if (FAILED(error) || !created) {
                self->FailController(FAILED(error) ? error : E_POINTER);
                return S_OK;
              }
              self->Attach(created, id);
              return S_OK;
            }).Get());
    if (FAILED(started)) FailController(started);
  }

  void Attach(ICoreWebView2Controller* created, unsigned long long id) {
    controller = created;
    HRESULT error = controller->get_CoreWebView2(&webview);
    if (FAILED(error) || !webview) {
      FailController(FAILED(error) ? error : E_POINTER);
      return;
    }
    // The host and controller bounds are physical pixels. Keep the CSS scale
    // explicit so high-DPI scaling is not applied to these bounds a second time.
    ComPtr<ICoreWebView2Controller3> modern;
    if (SUCCEEDED(controller.As(&modern)) && modern) {
      error = modern->put_BoundsMode(COREWEBVIEW2_BOUNDS_MODE_USE_RAW_PIXELS);
      if (SUCCEEDED(error)) error = modern->put_ShouldDetectMonitorScaleChanges(FALSE);
      if (SUCCEEDED(error)) error = modern->put_RasterizationScale(rasterization_scale);
      if (FAILED(error)) {
        FailController(error);
        return;
      }
    }
    error = controller->put_IsVisible(FALSE);
    if (SUCCEEDED(error)) error = controller->put_Bounds(RECT{0, 0, 1, 1});
    if (FAILED(error)) {
      FailController(error);
      return;
    }
    ComPtr<ICoreWebView2Controller2> colored;
    if (SUCCEEDED(controller.As(&colored))) colored->put_DefaultBackgroundColor(background);
    ComPtr<ICoreWebView2Settings> settings;
    error = webview->get_Settings(&settings);
    if (FAILED(error) || !settings) {
      FailController(FAILED(error) ? error : E_POINTER);
      return;
    }
    error = settings->put_IsWebMessageEnabled(TRUE);
    if (FAILED(error)) {
      FailController(error);
      return;
    }
    settings->put_AreDefaultContextMenusEnabled(FALSE);
    settings->put_IsStatusBarEnabled(FALSE);
    settings->put_IsZoomControlEnabled(FALSE);
    settings->put_AreDevToolsEnabled(GetEnvironmentVariableW(L"NEKOPLAYER_LYRICS_DEBUG", nullptr, 0) > 0 ? TRUE : FALSE);
    ComPtr<ICoreWebView2Settings3> keys;
    if (SUCCEEDED(settings.As(&keys))) keys->put_AreBrowserAcceleratorKeysEnabled(FALSE);
    std::weak_ptr<State> weak = shared_from_this();
    error = webview->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [weak, id](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) return S_OK;
              LPWSTR uri = nullptr;
              const HRESULT status = args->get_Uri(&uri);
              const bool allowed = SUCCEEDED(status) && uri && self->url == uri;
              CoTaskMemFree(uri);
              return allowed ? S_OK : args->put_Cancel(TRUE);
            }).Get(), &navigation_starting);
    if (SUCCEEDED(error)) error = webview->add_NavigationCompleted(
        Callback<ICoreWebView2NavigationCompletedEventHandler>(
            [weak, id](ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) return S_OK;
              BOOL success = FALSE;
              const HRESULT status = args->get_IsSuccess(&success);
              if (FAILED(status)) {
                self->FailController(status);
              } else {
                ComPtr<ICoreWebView2NavigationCompletedEventArgs2> with_http;
                int http = 0;
                if (SUCCEEDED(args->QueryInterface(IID_PPV_ARGS(&with_http))) && with_http &&
                    SUCCEEDED(with_http->get_HttpStatusCode(&http)) && http >= 400) {
                  self->Fail("loadFailed", "HTTP " + std::to_string(http));
                } else if (!success) {
                  COREWEBVIEW2_WEB_ERROR_STATUS error = COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN;
                  args->get_WebErrorStatus(&error);
                  self->Fail("loadFailed", "WebView2 错误代码 " + std::to_string(static_cast<int>(error)));
                }
              }
              return S_OK;
            }).Get(), &navigation_completed);
    if (SUCCEEDED(error)) error = webview->add_ProcessFailed(
        Callback<ICoreWebView2ProcessFailedEventHandler>(
            [weak, id](ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs* args) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) return S_OK;
              COREWEBVIEW2_PROCESS_FAILED_KIND kind;
              const HRESULT status = args->get_ProcessFailedKind(&kind);
              if (FAILED(status)) {
                self->FailController(status);
              } else if (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED ||
                         kind == COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED) {
                if (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED) self->environment.Reset();
                self->Fail("crashed", "动态歌词渲染进程已退出");
              }
              return S_OK;
            }).Get(), &process_failed);
    if (SUCCEEDED(error)) error = webview->add_NewWindowRequested(
        Callback<ICoreWebView2NewWindowRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
              return args->put_Handled(TRUE);
            }).Get(), &new_window);
    if (SUCCEEDED(error)) error = webview->add_WebMessageReceived(
        Callback<ICoreWebView2WebMessageReceivedEventHandler>(
            [weak, id](ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id || self->failed || self->page_ready) return S_OK;
              LPWSTR source = nullptr;
              const HRESULT status = args->get_Source(&source);
              const bool expected = SUCCEEDED(status) && source && self->url == source;
              CoTaskMemFree(source);
              if (!expected) return S_OK;
              LPWSTR text = nullptr;
              if (SUCCEEDED(args->TryGetWebMessageAsString(&text)) && text) {
                const std::wstring message(text);
                if (message == L"neko-lyrics-ready") {
                  self->page_ready = true;
                  self->Emit("ready", "");
                } else if (message == L"neko-lyrics-failed") {
                  self->Fail("loadFailed", "动态歌词页面加载失败");
                }
              }
              CoTaskMemFree(text);
              return S_OK;
            }).Get(), &web_message);
    if (FAILED(error)) {
      FailController(error);
      return;
    }
    Navigate();
    Resolve(true, "");
  }

  void Navigate() {
    const HRESULT status = webview->Navigate(url.c_str());
    if (FAILED(status)) {
      Fail("loadFailed", "无法打开动态歌词页面（0x" + Hex(status) + "）");
    }
  }

  HRESULT HideHost() {
    const HWND focus = GetFocus();
    const bool restore_flutter_focus = host && focus &&
        (focus == host || IsChild(host, focus));
    if (host) ShowWindow(host, SW_HIDE);
    if (restore_flutter_focus && IsWindow(flutter_view)) SetFocus(flutter_view);
    if (!controller || !controller_visible) return S_OK;
    controller_visible = false;
    return controller->put_IsVisible(FALSE);
  }

  void Destroy() {
    ++generation;
    Resolve(false, "已取消");
    HideHost();
    if (webview) {
      webview->remove_NavigationStarting(navigation_starting);
      webview->remove_NavigationCompleted(navigation_completed);
      webview->remove_ProcessFailed(process_failed);
      webview->remove_NewWindowRequested(new_window);
      webview->remove_WebMessageReceived(web_message);
    }
    if (controller) controller->Close();
    controller.Reset();
    webview.Reset();
    if (host && IsWindow(host)) DestroyWindow(host);
    host = nullptr;
    navigation_starting = {};
    navigation_completed = {};
    process_failed = {};
    new_window = {};
    web_message = {};
    session_id = 0;
    bounds = {};
    rasterization_scale = 1;
    visible = false;
    page_ready = false;
    failed = false;
    url.clear();
  }

  void ApplyLayout() {
    if (!controller || !host || failed) return;
    RECT client{};
    if (!GetClientRect(window, &client)) {
      FailController(WindowError());
      return;
    }
    RECT clipped{};
    if (!visible || IsIconic(window) || !IntersectRect(&clipped, &bounds, &client)) {
      const HRESULT status = HideHost();
      if (FAILED(status)) FailController(status);
      return;
    }

    // Clip the host to the parent but preserve the page's original viewport
    // and origin when only part of the lyrics pane lies on-screen.
    const RECT local{bounds.left - clipped.left, bounds.top - clipped.top,
                     bounds.right - clipped.left, bounds.bottom - clipped.top};
    HRESULT status = S_OK;
    ComPtr<ICoreWebView2Controller3> modern;
    if (SUCCEEDED(controller.As(&modern)) && modern) {
      status = modern->put_RasterizationScale(rasterization_scale);
    }
    if (SUCCEEDED(status)) status = controller->put_Bounds(local);
    if (SUCCEEDED(status) && !SetWindowPos(host, HWND_TOP, clipped.left, clipped.top,
            clipped.right - clipped.left, clipped.bottom - clipped.top,
            SWP_NOACTIVATE | SWP_SHOWWINDOW)) {
      status = WindowError();
    }
    if (SUCCEEDED(status)) status = controller->NotifyParentWindowPositionChanged();
    if (SUCCEEDED(status) && !controller_visible) {
      status = controller->put_IsVisible(TRUE);
      controller_visible = SUCCEEDED(status);
    }
    if (FAILED(status)) FailController(status);
  }

  // Flutter supplies logical coordinates relative to its full-client HWND.
  void SetBounds(double x, double y, double width, double height, double ratio) {
    if (!(ratio > 0) || !std::isfinite(ratio)) ratio = 1;
    rasterization_scale = ratio;
    if (width > 0 && height > 0 && std::isfinite(x) && std::isfinite(y) &&
        std::isfinite(width) && std::isfinite(height)) {
      const auto pixel = [ratio](double value) {
        // Leave room for subsequent rectangle arithmetic on signed LONGs.
        return static_cast<LONG>(std::lround(std::clamp(value * ratio, -1e9, 1e9)));
      };
      bounds = {pixel(x), pixel(y), pixel(x + width), pixel(y + height)};
    } else {
      bounds = {};
    }
    ApplyLayout();
  }

  void SetVisible(bool value) {
    visible = value;
    ApplyLayout();
  }

  void OnWindowMessage(UINT message) {
    if (message == WM_SIZE) {
      ApplyLayout();
    } else if ((message == WM_MOVE || message == WM_MOVING) && controller_visible && !failed) {
      const HRESULT status = controller->NotifyParentWindowPositionChanged();
      if (FAILED(status)) FailController(status);
    }
  }

  void Handle(const flutter::MethodCall<EncodableValue>& call, MethodResultPtr result) {
    const auto* values = call.arguments() == nullptr ? nullptr : std::get_if<EncodableMap>(call.arguments());
    const EncodableMap none;
    const EncodableMap& arguments = values == nullptr ? none : *values;
    const auto& method = call.method_name();
    if (method == "isAvailable") {
      std::string reason;
      const bool available = Available(&reason);
      EncodableMap response{{EncodableValue("available"), EncodableValue(available)}};
      if (!available) response[EncodableValue("reason")] = EncodableValue(reason);
      result->Success(EncodableValue(response));
    } else if (method == "create") {
      COREWEBVIEW2_COLOR color = background;
      if (Find(arguments, "background") != nullptr) {
        const auto argb = static_cast<unsigned int>(static_cast<long long>(Number(arguments, "background")));
        color = {static_cast<BYTE>(argb >> 24), static_cast<BYTE>(argb >> 16), static_cast<BYTE>(argb >> 8), static_cast<BYTE>(argb)};
      }
      Create(Text(arguments, "url"), color, Integer(arguments, "sessionId"),
             std::move(result));
    } else if (Find(arguments, "sessionId") != nullptr &&
               Integer(arguments, "sessionId") != session_id) {
      result->Success(EncodableValue(EncodableMap{}));
    } else if (method == "load") {
      if (webview && !failed && Wide(Text(arguments, "url")) == url) {
        page_ready = false;
        Navigate();
      }
      result->Success(EncodableValue(EncodableMap{}));
    } else if (method == "setBounds") {
      SetBounds(Number(arguments, "x"), Number(arguments, "y"), Number(arguments, "width"), Number(arguments, "height"), Number(arguments, "devicePixelRatio"));
      result->Success(EncodableValue(EncodableMap{}));
    } else if (method == "setVisible") {
      SetVisible(Boolean(arguments, "visible"));
      result->Success(EncodableValue(EncodableMap{}));
    } else if (method == "destroy") {
      Destroy();
      result->Success(EncodableValue(EncodableMap{}));
    } else {
      result->NotImplemented();
    }
  }
};

LyricsView::LyricsView(flutter::BinaryMessenger* messenger, HWND window, HWND flutter_view) : state_(std::make_shared<State>()) {
  state_->window = window;
  state_->flutter_view = flutter_view;
  state_->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "top.nekoh2o/lyrics_view", &flutter::StandardMethodCodec::GetInstance());
  std::weak_ptr<State> weak = state_;
  state_->channel->SetMethodCallHandler([weak](const auto& call, auto result) {
    if (auto state = weak.lock()) state->Handle(call, MethodResultPtr(std::move(result)));
  });
}

LyricsView::~LyricsView() {
  state_->channel->SetMethodCallHandler(nullptr);
  state_->Destroy();
}

void LyricsView::HandleMessage(UINT message, WPARAM, LPARAM) {
  state_->OnWindowMessage(message);
}

#endif
