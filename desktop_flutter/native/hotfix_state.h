#ifndef NEKOPLAYER_HOTFIX_STATE_H_
#define NEKOPLAYER_HOTFIX_STATE_H_

// Which Dart code to start: the installed one or a downloaded hotfix. Shared by both runners and free of
// system calls, so that native/hotfix_state_smoke.cpp can test it anywhere. The Dart side of the same file is
// lib/update/hotfix_state.dart; keep the names and rules in step.
//
// The hotfix folder holds app-<version>.so files and state.txt, one key=value a line:
//   installed  version of the program the hotfix was made for
//   target     its platform, such as linux-x64: two builds can share one data folder
//   patch      version of the hotfix to start, and size, the length of its file
//   tries      starts since one was last known to work
//   bad        version that did not start; it is not downloaded again
// Keys that are not known here are kept.

#include <string>
#include <utility>
#include <vector>

#if defined(_WIN32)
#define NEKO_HOTFIX_PLATFORM "windows-"
#else
#define NEKO_HOTFIX_PLATFORM "linux-"
#endif
#if defined(__x86_64__) || defined(_M_X64)
#define NEKO_HOTFIX_TARGET NEKO_HOTFIX_PLATFORM "x64"
#elif defined(__aarch64__) || defined(_M_ARM64)
#define NEKO_HOTFIX_TARGET NEKO_HOTFIX_PLATFORM "arm64"
#elif defined(__arm__) || defined(_M_ARM)
#define NEKO_HOTFIX_TARGET NEKO_HOTFIX_PLATFORM "arm"
#else
// 32-bit x86 runs kernel code instead of an AOT library: no hotfixes there.
#define NEKO_HOTFIX_TARGET ""
#endif

namespace hotfix {

// What the runner tells the Dart side.
constexpr char kInstalledVariable[] = "NEKOPLAYER_INSTALLED_VERSION";
constexpr char kFolderVariable[] = "NEKOPLAYER_HOTFIX_DIR";
constexpr char kActiveVariable[] = "NEKOPLAYER_HOTFIX_ACTIVE";
constexpr char kFailedVariable[] = "NEKOPLAYER_HOTFIX_FAILED";

constexpr char kStateFile[] = "state.txt";
constexpr size_t kMaxStateSize = 4096;
constexpr int kMaxTries = 2;

using Entries = std::vector<std::pair<std::string, std::string>>;

// "3.0.0+51" -> "3.0.0"
inline std::string WithoutBuild(const std::string& version) { return version.substr(0, version.find('+')); }

// The version becomes part of a file name.
inline bool SafeVersion(const std::string& version) {
  if (version.empty() || version.size() > 41 || version[0] < '0' || version[0] > '9') return false;
  for (const char c : version) {
    const bool fine = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '.' || c == '-';
    if (!fine) return false;
  }
  return version.find("..") == std::string::npos;
}

inline std::string LibraryName(const std::string& version) { return "app-" + version + ".so"; }

// A whole number, or -1.
inline long long Number(const std::string& text) {
  if (text.empty() || text.size() > 12) return -1;
  long long value = 0;
  for (const char c : text) {
    if (c < '0' || c > '9') return -1;
    value = value * 10 + (c - '0');
  }
  return value;
}

inline std::string Get(const Entries& entries, const std::string& key) {
  for (const auto& entry : entries) {
    if (entry.first == key) return entry.second;
  }
  return "";
}

// An empty value removes the key.
inline void Set(Entries* entries, const std::string& key, const std::string& value) {
  for (size_t index = 0; index < entries->size(); index++) {
    if ((*entries)[index].first != key) continue;
    if (value.empty()) {
      entries->erase(entries->begin() + static_cast<Entries::difference_type>(index));
    } else {
      (*entries)[index].second = value;
    }
    return;
  }
  if (!value.empty()) entries->emplace_back(key, value);
}

// False when anything in the file is not as we write it. A file cut short lacks its last line break.
inline bool Parse(const std::string& text, Entries* entries) {
  entries->clear();
  if (text.empty() || text.size() > kMaxStateSize || text.back() != '\n') return false;
  size_t start = 0;
  while (start < text.size()) {
    const size_t end = text.find('\n', start);
    const std::string line = text.substr(start, end - start);
    start = end + 1;
    const size_t equals = line.find('=');
    if (equals == std::string::npos || equals == 0 || equals + 1 == line.size()) return false;
    for (const char c : line) {
      if (c < ' ' || c > '~') return false;
    }
    const std::string key = line.substr(0, equals);
    if (!Get(*entries, key).empty()) return false;
    entries->emplace_back(key, line.substr(equals + 1));
  }
  return true;
}

inline std::string Serialize(const Entries& entries) {
  std::string text;
  for (const auto& entry : entries) text += entry.first + "=" + entry.second + "\n";
  return text;
}

enum class Action {
  kInstalled,  // nothing to do with hotfixes
  kPatch,      // write `state`, then start `version`
  kGiveUp,     // write `state` and start the installed code; `version` did not work
};

struct Decision {
  Action action = Action::kInstalled;
  std::string version;
  Entries state;
};

inline Decision GiveUp(const Entries& entries) {
  Decision decision;
  decision.action = Action::kGiveUp;
  decision.version = Get(entries, "patch");
  decision.state = entries;
  Set(&decision.state, "bad", decision.version);
  Set(&decision.state, "patch", "");
  Set(&decision.state, "size", "");
  Set(&decision.state, "tries", "");
  return decision;
}

// `size_of(name)` is the size of a file in the hotfix folder, or -1.
template <typename SizeOf>
Decision Decide(const std::string& text, const std::string& installed, const std::string& target, SizeOf size_of) {
  Decision decision;
  Entries entries;
  if (target.empty() || !SafeVersion(installed) || !Parse(text, &entries)) return decision;
  if (Get(entries, "installed") != installed || Get(entries, "target") != target) return decision;
  const std::string patch = Get(entries, "patch");
  if (!SafeVersion(patch) || patch == Get(entries, "bad")) return decision;
  const long long size = Number(Get(entries, "size"));
  const long long tries = Number(Get(entries, "tries"));
  if (size <= 0 || tries < 0 || size_of(LibraryName(patch)) != size) return decision;
  if (tries >= kMaxTries) return GiveUp(entries);
  decision.action = Action::kPatch;
  decision.version = patch;
  decision.state = entries;
  Set(&decision.state, "tries", std::to_string(tries + 1));
  return decision;
}

}  // namespace hotfix

#endif  // NEKOPLAYER_HOTFIX_STATE_H_
