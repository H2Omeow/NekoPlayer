#include "web_login.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>

#include <string>
#include <utility>

#ifndef NEKO_NO_WEBVIEW2
#include <wrl.h>
#include <WebView2.h>
#endif

using flutter::EncodableValue;

#ifdef NEKO_NO_WEBVIEW2

struct WebLogin::State {
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
};

WebLogin::WebLogin(flutter::BinaryMessenger* messenger, HWND) : state_(std::make_shared<State>()) {
  state_->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "top.nekoh2o/web_login", &flutter::StandardMethodCodec::GetInstance());
  state_->channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "isAvailable") {
      result->Success(EncodableValue(false));
    } else {
      result->NotImplemented();
    }
  });
}

WebLogin::~WebLogin() { state_->channel->SetMethodCallHandler(nullptr); }

#else

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {
constexpr wchar_t kClass[] = L"NEKOPLAYER_WEB_LOGIN";
constexpr wchar_t kLoginPage[] = L"https://passport.bilibili.com/login";
constexpr wchar_t kCookiePage[] = L"https://www.bilibili.com/";
constexpr UINT_PTR kTimer = 1;
constexpr UINT kSignedIn = WM_APP + 1;

std::wstring Wide(const std::string& value) {
  const int length = MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0);
  std::wstring result(length, L'\0');
  if (length > 0) MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), length);
  return result;
}

std::string Narrow(const std::wstring& value) {
  const int length = WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
  std::string result(length, '\0');
  if (length > 0) WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), length, nullptr, nullptr);
  return result;
}

// Kept apart from the lyrics page so the two never share storage.
std::wstring DataFolder() {
  PWSTR root = nullptr;
  std::wstring folder;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr, &root)) && root != nullptr) {
    folder = std::wstring(root) + L"\\NekoPlayer\\WebLogin";
    SHCreateDirectoryExW(nullptr, folder.c_str(), nullptr);
  }
  if (root != nullptr) CoTaskMemFree(root);
  return folder;
}
}  // namespace

struct WebLogin::State : std::enable_shared_from_this<WebLogin::State> {
  HWND owner = nullptr;
  HWND window = nullptr;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  std::shared_ptr<flutter::MethodResult<EncodableValue>> pending;
  ComPtr<ICoreWebView2Environment> environment;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> webview;
  ComPtr<ICoreWebView2CookieManager> cookies;
  std::string found;
  unsigned long long generation = 0;

  static bool Available() {
    LPWSTR version = nullptr;
    const HRESULT status = GetAvailableCoreWebView2BrowserVersionString(nullptr, &version);
    const bool found = SUCCEEDED(status) && version != nullptr && version[0] != L'\0';
    if (version != nullptr) CoTaskMemFree(version);
    return found;
  }

  // Answers the waiting Dart call; an empty cookie means the user closed the window.
  void Finish(const std::string& cookie) {
    ++generation;
    found.clear();
    if (window) KillTimer(window, kTimer);
    if (cookies) cookies->DeleteAllCookies();
    cookies.Reset();
    webview.Reset();
    if (controller) controller->Close();
    controller.Reset();
    environment.Reset();
    if (window) {
      const HWND closing = window;
      window = nullptr;
      SetWindowLongPtrW(closing, GWLP_USERDATA, 0);
      DestroyWindow(closing);
      if (IsWindow(owner)) SetForegroundWindow(owner);
    }
    if (pending) {
      auto result = std::move(pending);
      pending = nullptr;
      result->Success(EncodableValue(cookie));
    }
  }

  void Fail() {
    auto result = std::move(pending);
    pending = nullptr;
    Finish("");
    if (result) result->Error("unavailable", "WebView2 could not be started");
  }

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<State*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self != nullptr) {
      // Finish() may drop the last other reference while this message is handled.
      const auto keep = self->shared_from_this();
      if (message == WM_SIZE) {
        self->Layout();
        return 0;
      }
      if (message == WM_TIMER && wparam == kTimer) {
        self->CheckCookies();
        return 0;
      }
      if (message == kSignedIn) {
        const std::string cookie = std::move(self->found);
        self->found.clear();
        if (!cookie.empty()) self->Finish(cookie);
        return 0;
      }
      if (message == WM_CLOSE) {
        self->Finish("");
        return 0;
      }
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  void Layout() {
    if (!controller || !window) return;
    RECT client{};
    GetClientRect(window, &client);
    controller->put_Bounds(client);
  }

  void Open(const std::string& title, std::shared_ptr<flutter::MethodResult<EncodableValue>> result) {
    Finish("");
    pending = std::move(result);
    WNDCLASSW description{};
    description.lpfnWndProc = WindowProc;
    description.hInstance = GetModuleHandleW(nullptr);
    description.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    description.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    description.lpszClassName = kClass;
    RegisterClassW(&description);  // Fails harmlessly when it is already registered.
    const UINT dpi = GetDpiForWindow(owner);
    window = CreateWindowExW(0, kClass, Wide(title).c_str(), WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
                             MulDiv(1120, dpi, 96), MulDiv(720, dpi, 96), owner, nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!window) {
      Fail();
      return;
    }
    SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    ShowWindow(window, SW_SHOWNORMAL);
    const auto id = generation;
    std::weak_ptr<State> weak = shared_from_this();
    const std::wstring folder = DataFolder();
    const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, folder.empty() ? nullptr : folder.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak, id](HRESULT error, ICoreWebView2Environment* created) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) return S_OK;
              if (FAILED(error) || created == nullptr) {
                self->Fail();
                return S_OK;
              }
              self->environment = created;
              self->CreateController(id);
              return S_OK;
            }).Get());
    if (FAILED(started)) Fail();
  }

  void CreateController(unsigned long long id) {
    std::weak_ptr<State> weak = shared_from_this();
    const HRESULT started = environment->CreateCoreWebView2Controller(
        window,
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [weak, id](HRESULT error, ICoreWebView2Controller* created) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id) {
                if (created) created->Close();
                return S_OK;
              }
              if (FAILED(error) || !created) {
                self->Fail();
                return S_OK;
              }
              self->controller = created;
              self->Start();
              return S_OK;
            }).Get());
    if (FAILED(started)) Fail();
  }

  void Start() {
    ComPtr<ICoreWebView2_2> modern;
    if (FAILED(controller->get_CoreWebView2(&webview)) || !webview || FAILED(webview.As(&modern)) ||
        FAILED(modern->get_CookieManager(&cookies)) || !cookies) {
      Fail();
      return;
    }
    cookies->DeleteAllCookies();
    Layout();
    if (FAILED(webview->Navigate(kLoginPage))) {
      Fail();
      return;
    }
    SetTimer(window, kTimer, 1000, nullptr);
  }

  void CheckCookies() {
    if (!cookies) return;
    const auto id = generation;
    std::weak_ptr<State> weak = shared_from_this();
    cookies->GetCookies(kCookiePage,
        Callback<ICoreWebView2GetCookiesCompletedHandler>(
            [weak, id](HRESULT error, ICoreWebView2CookieList* list) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != id || FAILED(error) || !list) return S_OK;
              UINT count = 0;
              list->get_Count(&count);
              std::wstring text;
              bool signed_in = false;
              for (UINT i = 0; i < count; ++i) {
                ComPtr<ICoreWebView2Cookie> cookie;
                if (FAILED(list->GetValueAtIndex(i, &cookie)) || !cookie) continue;
                LPWSTR name = nullptr;
                LPWSTR value = nullptr;
                if (SUCCEEDED(cookie->get_Name(&name)) && SUCCEEDED(cookie->get_Value(&value)) && name && value) {
                  if (std::wstring(name) == L"SESSDATA" && value[0] != L'\0') signed_in = true;
                  if (!text.empty()) text += L"; ";
                  text += std::wstring(name) + L"=" + value;
                }
                CoTaskMemFree(name);
                CoTaskMemFree(value);
              }
              if (signed_in && self->found.empty()) {
                // The view must not be closed from inside its own callback.
                self->found = Narrow(text);
                PostMessageW(self->window, kSignedIn, 0, 0);
              }
              return S_OK;
            }).Get());
  }
};

WebLogin::WebLogin(flutter::BinaryMessenger* messenger, HWND owner) : state_(std::make_shared<State>()) {
  state_->owner = owner;
  state_->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "top.nekoh2o/web_login", &flutter::StandardMethodCodec::GetInstance());
  std::weak_ptr<State> weak = state_;
  state_->channel->SetMethodCallHandler([weak](const auto& call, auto result) {
    auto state = weak.lock();
    if (!state) return;
    if (call.method_name() == "isAvailable") {
      result->Success(EncodableValue(State::Available()));
    } else if (call.method_name() == "open") {
      const auto* title = call.arguments() == nullptr ? nullptr : std::get_if<std::string>(call.arguments());
      state->Open(title == nullptr ? "NekoPlayer" : *title, std::move(result));
    } else {
      result->NotImplemented();
    }
  });
}

WebLogin::~WebLogin() {
  state_->channel->SetMethodCallHandler(nullptr);
  state_->Finish("");
}

#endif
