#pragma once

// Decides whether this start uses a downloaded hotfix, counts the attempt, and tells the Dart side through the
// environment. Call in main() before other threads exist. Rules: native/hotfix_state.h.
void hotfix_select(const char* application_id);

// The AOT library of the chosen hotfix, or nullptr for the installed one.
const char* hotfix_library();
