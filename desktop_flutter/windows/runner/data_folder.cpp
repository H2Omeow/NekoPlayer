#include "data_folder.h"

#include <shlobj.h>
#include <windows.h>

namespace {

constexpr wchar_t kDataVariable[] = L"NEKOPLAYER_DATA_DIR";
constexpr wchar_t kLogVariable[] = L"NEKOPLAYER_LOG_DIR";

std::wstring Variable(const wchar_t* name) {
  const DWORD length = GetEnvironmentVariableW(name, nullptr, 0);
  if (length == 0) return L"";
  std::wstring value(length, L'\0');
  value.resize(GetEnvironmentVariableW(name, value.data(), length));
  return value;
}

std::wstring ProgramFolder() {
  std::wstring path(MAX_PATH, L'\0');
  while (true) {
    const DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    if (length == 0) return L"";
    if (length < path.size()) {
      path.resize(length);
      break;
    }
    path.resize(path.size() * 2);
  }
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? L"" : path.substr(0, slash);
}

bool Writable(const std::wstring& folder) {
  CreateDirectoryW(folder.c_str(), nullptr);
  const std::wstring probe = folder + L"\\.write-test-" + std::to_wstring(GetCurrentProcessId());
  HANDLE file = CreateFileW(probe.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                            FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  CloseHandle(file);
  return true;
}

}  // namespace

void UsePortableDataFolder() {
  // Only the file next to the program decides. A variable inherited from
  // another copy that started this one must not move anybody's data.
  SetEnvironmentVariableW(kDataVariable, nullptr);
  const std::wstring program = ProgramFolder();
  if (program.empty() ||
      GetFileAttributesW((program + L"\\portable.txt").c_str()) == INVALID_FILE_ATTRIBUTES) {
    return;
  }
  const std::wstring folder = program + L"\\UserData";
  if (!Writable(folder)) return;
  SetEnvironmentVariableW(kDataVariable, folder.c_str());
  if (Variable(kLogVariable).empty()) {
    SetEnvironmentVariableW(kLogVariable, (folder + L"\\logs").c_str());
  }
}

std::wstring LocalDataFolder(const wchar_t* name) {
  std::wstring folder = Variable(kDataVariable);
  if (folder.empty()) {
    PWSTR root = nullptr;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr, &root)) &&
        root != nullptr) {
      folder = std::wstring(root) + L"\\NekoPlayer";
    }
    if (root != nullptr) CoTaskMemFree(root);
    if (folder.empty()) return folder;
  }
  if (name != nullptr) folder += std::wstring(L"\\") + name;
  SHCreateDirectoryExW(nullptr, folder.c_str(), nullptr);
  return folder;
}
