#pragma once

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

// Opens bilibili's own login page in a separate window and hands the login
// cookies back once the user has signed in, then clears them from WebView2.
class WebLogin {
 public:
  WebLogin(flutter::BinaryMessenger* messenger, HWND owner);
  ~WebLogin();

  struct State;

 private:
  std::shared_ptr<State> state_;
};
