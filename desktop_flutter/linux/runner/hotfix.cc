#include "hotfix.h"

#include <dlfcn.h>
#include <glib.h>
#include <glib/gstdio.h>

#include <string>

#include "../../native/hotfix_state.h"

namespace {

std::string g_library;

std::string in_folder(const std::string& folder, const std::string& name) { return folder + "/" + name; }

long long file_size(const std::string& path) {
  GStatBuf status;
  if (g_lstat(path.c_str(), &status) != 0 || !S_ISREG(status.st_mode)) return -1;
  return static_cast<long long>(status.st_size);
}

std::string read_state(const std::string& folder) {
  const std::string path = in_folder(folder, hotfix::kStateFile);
  const long long size = file_size(path);
  if (size <= 0 || size > static_cast<long long>(hotfix::kMaxStateSize)) return "";
  g_autofree gchar* text = nullptr;
  gsize length = 0;
  if (!g_file_get_contents(path.c_str(), &text, &length, nullptr)) return "";
  return std::string(text, length);
}

// g_file_set_contents() writes a temporary file and renames it.
bool write_state(const std::string& folder, const hotfix::Entries& entries) {
  const std::string text = hotfix::Serialize(entries);
  g_autoptr(GError) error = nullptr;
  if (g_file_set_contents(in_folder(folder, hotfix::kStateFile).c_str(), text.c_str(),
                          static_cast<gssize>(text.size()), &error)) {
    return true;
  }
  g_warning("Could not store the hotfix state: %s", error->message);
  return false;
}

// A library the system refuses to load would leave the program running without a window: the engine only logs it.
// Happens with a damaged file, and when the home folder is mounted noexec.
bool loadable(const std::string& path) {
  void* library = dlopen(path.c_str(), RTLD_LAZY | RTLD_LOCAL);
  if (library == nullptr) {
    g_warning("Could not load the hotfix: %s", dlerror());
    return false;
  }
  dlclose(library);
  return true;
}

}  // namespace

void hotfix_select(const char* application_id) {
  // Another copy may have started this one, its values are not ours.
  g_unsetenv(hotfix::kFolderVariable);
  g_unsetenv(hotfix::kActiveVariable);
  g_unsetenv(hotfix::kFailedVariable);
  const std::string installed = hotfix::WithoutBuild(FLUTTER_VERSION);
  g_setenv(hotfix::kInstalledVariable, installed.c_str(), TRUE);
  const std::string target = NEKO_HOTFIX_TARGET;
#ifndef NDEBUG
  // A debug build has no AOT library to replace.
  return;
#endif
  if (target.empty()) return;

  g_autofree gchar* path = g_build_filename(g_get_user_data_dir(), application_id, "hotfix", nullptr);
  const std::string folder = path;
  g_setenv(hotfix::kFolderVariable, path, TRUE);

  hotfix::Decision decision = hotfix::Decide(
      read_state(folder), installed, target,
      [&folder](const std::string& name) { return file_size(in_folder(folder, name)); });
  if (decision.action == hotfix::Action::kInstalled) return;
  const std::string library = in_folder(folder, hotfix::LibraryName(decision.version));
  if (!write_state(folder, decision.state) && decision.action == hotfix::Action::kPatch) {
    // Without the count a hotfix that crashes would be started forever.
    return;
  }
  // Only now that the attempt is counted: loading a damaged file can kill the process (SIGBUS).
  if (decision.action == hotfix::Action::kPatch && !loadable(library)) {
    decision = hotfix::GiveUp(decision.state);
    write_state(folder, decision.state);
  }
  if (decision.action == hotfix::Action::kGiveUp) {
    g_setenv(hotfix::kFailedVariable, decision.version.c_str(), TRUE);
    return;
  }
  g_library = library;
  g_setenv(hotfix::kActiveVariable, decision.version.c_str(), TRUE);
}

const char* hotfix_library() { return g_library.empty() ? nullptr : g_library.c_str(); }
