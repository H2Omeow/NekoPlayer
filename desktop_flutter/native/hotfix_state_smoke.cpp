// 热更新的启动选择：什么时候用补丁、试几次后放弃，以及状态文件坏了时当作没有补丁。
#include "hotfix_state.h"

#include <cstdio>
#include <cstdlib>

namespace {
void Check(bool passed, const char* what) {
  if (passed) return;
  std::fprintf(stderr, "%s\n", what);
  std::exit(1);
}

const std::string kGood =
    "installed=3.0.0\ntarget=linux-x64\npatch=3.0.0-fix\nsize=100\ntries=0\ntold=3.0.0-fix\n";

hotfix::Decision Decide(const std::string& text, const std::string& installed = "3.0.0",
                        const std::string& target = "linux-x64", long long size = 100) {
  return hotfix::Decide(text, installed, target, [size](const std::string& name) {
    return name == "app-3.0.0-fix.so" ? size : -1;
  });
}

std::string With(const std::string& key, const std::string& value) {
  hotfix::Entries entries;
  Check(hotfix::Parse(kGood, &entries), "refused a good file");
  hotfix::Set(&entries, key, value);
  return hotfix::Serialize(entries);
}

bool Ignored(const std::string& text) { return Decide(text).action == hotfix::Action::kInstalled; }
}  // namespace

int main() {
  using hotfix::Action;
  Check(hotfix::WithoutBuild("3.0.0-fix.2+52") == "3.0.0-fix.2", "build number");
  Check(hotfix::WithoutBuild("3.0.0") == "3.0.0", "no build number");

  // Two starts, then back to the installed version.
  auto first = Decide(kGood);
  Check(first.action == Action::kPatch && first.version == "3.0.0-fix", "did not use the hotfix");
  Check(hotfix::Get(first.state, "tries") == "1", "first start not counted");
  Check(hotfix::Get(first.state, "told") == "3.0.0-fix", "lost an unknown key");
  auto second = Decide(hotfix::Serialize(first.state));
  Check(second.action == Action::kPatch && hotfix::Get(second.state, "tries") == "2", "second start not counted");
  auto third = Decide(hotfix::Serialize(second.state));
  Check(third.action == Action::kGiveUp && third.version == "3.0.0-fix", "did not give up");
  Check(hotfix::Get(third.state, "bad") == "3.0.0-fix", "bad hotfix not remembered");
  Check(hotfix::Get(third.state, "patch").empty(), "bad hotfix still selected");
  Check(Ignored(hotfix::Serialize(third.state)), "used a hotfix after giving up");

  // Not for this program.
  Check(Decide(kGood, "3.0.1").action == Action::kInstalled, "hotfix of another version");
  Check(Decide(kGood, "").action == Action::kInstalled, "unknown installed version");
  Check(Decide(kGood, "3.0.0", "linux-arm64").action == Action::kInstalled, "hotfix of another CPU");
  Check(Decide(kGood, "3.0.0", "").action == Action::kInstalled, "platform without hotfixes");
  Check(Ignored(With("bad", "3.0.0-fix")), "used a bad hotfix");
  Check(!Ignored(With("bad", "3.0.0-fix.1")), "another bad version counts");

  // The file is missing or was cut short.
  Check(Decide(kGood, "3.0.0", "linux-x64", -1).action == Action::kInstalled, "missing library");
  Check(Decide(kGood, "3.0.0", "linux-x64", 99).action == Action::kInstalled, "short library");

  // Damaged state files.
  Check(Ignored(""), "empty file");
  Check(Ignored("\n"), "blank line");
  Check(Ignored(std::string(64, '\0')), "zeroes");
  Check(Ignored(kGood.substr(0, kGood.size() - 1)), "cut short");
  Check(Ignored(kGood + "nonsense\n"), "line without a value");
  Check(Ignored(kGood + "patch=3.0.0-fix.9\n"), "key given twice");
  Check(Ignored(kGood + "x=" + std::string(hotfix::kMaxStateSize, 'x') + "\n"), "huge file");
  for (const char* tries : {"", "-1", "one", "1.5", "99999999999999999999"}) {
    Check(Ignored(With("tries", tries)), "bad number of tries");
  }
  Check(Ignored(With("size", "0")) && Ignored(With("size", "")), "bad size");
  for (const char* version : {"", "../3.0.0", "3/0", "3\\0", "3..0", "v3.0.0", "3.0.0 fix", "C:3"}) {
    Check(!hotfix::SafeVersion(version), "accepted an unsafe version");
    Check(Ignored(With("patch", version)), "used an unsafe version");
  }
  Check(!hotfix::SafeVersion("3" + std::string(41, '0')), "accepted a long version");

  std::puts("Hotfix selection smoke passed");
  return 0;
}
