#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl.h>
#include <windows.h>

#include <cstring>
#include <string>

#include "crash_handler.h"
#include "data_folder.h"
#include "flutter_window.h"
#include "hotfix.h"
#include "utils.h"

namespace {

// Settings > Performance > "Graphics renderer". Skia is the default: it draws a
// large window much faster than Impeller (6.7 ms against 11.9 ms a frame at 4K). The Dart side writes
// "impeller" to %LOCALAPPDATA%\NekoPlayer\renderer (next to the saved window
// size) when the user prefers that. The renderer has to be chosen before the
// engine starts, so it is read here.
bool PreferImpellerRenderer() {
  const std::wstring folder = LocalDataFolder();
  if (folder.empty()) return false;
  const std::wstring path = folder + L"\\renderer";
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                              nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                              nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  char content[16] = {};
  DWORD read = 0;
  const BOOL ok =
      ::ReadFile(file, content, sizeof(content) - 1, &read, nullptr);
  ::CloseHandle(file);
  return ok && read >= 8 && std::strncmp(content, "impeller", 8) == 0;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  UsePortableDataFolder();
  hotfix::WaitForPreviousProcess();
  crash_handler::Install();
  ::SetCurrentProcessExplicitAppUserModelID(L"top.nekoh2o.nekoplayer");

  // Started again while NekoPlayer is already open: this process only asks the
  // open window to come to the front, and Windows lets that window do so only
  // if the process the user has just started allows it.
  ::AllowSetForegroundWindow(ASFW_ANY);

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger. Otherwise keep stdout/stderr in
  // the log directory so native and engine messages are not lost.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS)) {
    if (::IsDebuggerPresent()) {
      CreateAndAttachConsole();
    } else {
      crash_handler::RedirectStandardStreams();
    }
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  const std::wstring patch = hotfix::Select();
  flutter::DartProject project = patch.empty()
      ? flutter::DartProject(L"data")
      : flutter::DartProject(L"data\\flutter_assets", L"data\\icudtl.dat", patch);
  if (!PreferImpellerRenderer()) {
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  bool maximized = false;
  Win32Window::LoadWindowSize(&size.width, &size.height, &maximized);
  window.SetInitialMaximized(maximized);
  if (!window.Create(L"NekoPlayer", origin, size)) {
    // The engine refused the hotfix. Every start counts, so this ends with the installed version.
    if (!patch.empty()) hotfix::StartAgain();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
