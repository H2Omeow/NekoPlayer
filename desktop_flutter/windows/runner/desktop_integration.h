#pragma once

#include <flutter/flutter_engine.h>
#include <windows.h>

#include <memory>

class DesktopIntegration {
 public:
  DesktopIntegration(flutter::FlutterEngine* engine, HWND window);
  ~DesktopIntegration();
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  struct State;
  std::unique_ptr<State> state_;
};
