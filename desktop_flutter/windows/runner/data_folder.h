#ifndef RUNNER_DATA_FOLDER_H_
#define RUNNER_DATA_FOLDER_H_

#include <string>

// Portable mode: with portable.txt next to NekoPlayer.exe everything is kept in
// UserData beside it instead of the Windows user folder. The Dart side learns
// about it from the environment (lib/data/portable.dart). Has to run before
// anything opens a file, and stays off when the folder cannot be written.
void UsePortableDataFolder();

// Where the parts outside Flutter keep their files: %LOCALAPPDATA%\NekoPlayer,
// or UserData in portable mode. With a name, the folder of that name in there.
// Created when missing; empty when there is no such place.
std::wstring LocalDataFolder(const wchar_t* name = nullptr);

#endif  // RUNNER_DATA_FOLDER_H_
