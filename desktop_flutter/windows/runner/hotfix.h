#ifndef RUNNER_HOTFIX_H_
#define RUNNER_HOTFIX_H_

#include <string>

namespace hotfix {

// "Restart now" starts the new process with --after-exit=<pid>: waits until the old one is gone, because only one
// NekoPlayer may be open. Call before anything else touches the user's files.
void WaitForPreviousProcess();

// Decides whether this start uses a downloaded hotfix, counts the attempt, and tells the Dart side through the
// environment. Returns the full path of the AOT library, or an empty string for the installed one.
// Rules: native/hotfix_state.h.
std::wstring Select();

// Starts this program again with the same arguments.
void StartAgain();

}  // namespace hotfix

#endif  // RUNNER_HOTFIX_H_
