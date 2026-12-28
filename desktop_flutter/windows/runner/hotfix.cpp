#include "hotfix.h"

#include <windows.h>

#include <cwchar>

#include "../../native/hotfix_state.h"
#include "crash_handler.h"
#include "data_folder.h"

namespace hotfix {
namespace {

constexpr wchar_t kAfterExit[] = L"--after-exit=";
constexpr DWORD kExitTimeout = 30000;

// Versions, keys and file names are plain ASCII.
std::wstring Wide(const std::string& text) { return std::wstring(text.begin(), text.end()); }

void SetVariable(const char* name, const wchar_t* value) { ::SetEnvironmentVariableW(Wide(name).c_str(), value); }

long long FileSize(const std::wstring& path) {
  WIN32_FILE_ATTRIBUTE_DATA data;
  if (!::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &data)) return -1;
  if (data.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) return -1;
  return (static_cast<long long>(data.nFileSizeHigh) << 32) | data.nFileSizeLow;
}

std::string ReadState(const std::wstring& path) {
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                              nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return "";
  // One byte more than allowed, so that a file that is too long is refused as such.
  std::string text(kMaxStateSize + 1, '\0');
  DWORD read = 0;
  const BOOL ok = ::ReadFile(file, &text[0], static_cast<DWORD>(text.size()), &read, nullptr);
  ::CloseHandle(file);
  text.resize(ok ? read : 0);
  return text;
}

bool WriteState(const std::wstring& path, const Entries& entries) {
  const std::string text = Serialize(entries);
  const std::wstring next = path + L"." + std::to_wstring(::GetCurrentProcessId());
  HANDLE file =
      ::CreateFileW(next.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  bool ok = ::WriteFile(file, text.data(), static_cast<DWORD>(text.size()), &written, nullptr) != 0 &&
            written == text.size();
  ok = ::FlushFileBuffers(file) != 0 && ok;
  ::CloseHandle(file);
  ok = ok && ::MoveFileExW(next.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0;
  if (!ok) ::DeleteFileW(next.c_str());
  return ok;
}

}  // namespace

void WaitForPreviousProcess() {
  const wchar_t* argument = std::wcsstr(::GetCommandLineW(), kAfterExit);
  if (argument == nullptr) return;
  const DWORD id = std::wcstoul(argument + std::wcslen(kAfterExit), nullptr, 10);
  if (id == 0 || id == ::GetCurrentProcessId()) return;
  HANDLE process = ::OpenProcess(SYNCHRONIZE, FALSE, id);
  if (process == nullptr) return;
  ::WaitForSingleObject(process, kExitTimeout);
  ::CloseHandle(process);
}

std::wstring Select() {
  // Another copy may have started this one, its values are not ours.
  SetVariable(kFolderVariable, nullptr);
  SetVariable(kActiveVariable, nullptr);
  SetVariable(kFailedVariable, nullptr);
  const std::string installed = WithoutBuild(FLUTTER_VERSION);
  SetVariable(kInstalledVariable, Wide(installed).c_str());
  std::string target = NEKO_HOTFIX_TARGET;
#ifdef _DEBUG
  // A debug build has no AOT library to replace.
  target.clear();
#endif
  if (target.empty()) return L"";
  const std::wstring folder = LocalDataFolder(L"hotfix");
  if (folder.empty()) return L"";
  SetVariable(kFolderVariable, folder.c_str());

  const std::wstring state = folder + L"\\" + Wide(kStateFile);
  const Decision decision = Decide(ReadState(state), installed, target, [&folder](const std::string& name) {
    return FileSize(folder + L"\\" + Wide(name));
  });
  if (decision.action == Action::kInstalled) return L"";
  const bool stored = WriteState(state, decision.state);
  if (decision.action == Action::kGiveUp) {
    crash_handler::LogNative(("hotfix: gave up on " + decision.version).c_str());
    SetVariable(kFailedVariable, Wide(decision.version).c_str());
    return L"";
  }
  // Without the count a hotfix that crashes would be started forever.
  if (!stored) return L"";
  SetVariable(kActiveVariable, Wide(decision.version).c_str());
  return folder + L"\\" + Wide(LibraryName(decision.version));
}

void StartAgain() {
  std::wstring program(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, &program[0], static_cast<DWORD>(program.size()));
  if (length == 0 || length >= program.size()) return;
  program.resize(length);
  std::wstring command = ::GetCommandLineW();
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  if (!::CreateProcessW(program.c_str(), &command[0], nullptr, nullptr, FALSE, 0, nullptr, nullptr, &startup,
                        &process)) {
    return;
  }
  ::CloseHandle(process.hThread);
  ::CloseHandle(process.hProcess);
}

}  // namespace hotfix
