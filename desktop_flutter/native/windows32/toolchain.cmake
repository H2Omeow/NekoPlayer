# llvm-mingw toolchain for the 32-bit Windows builds. NEKO_TRIPLET is armv7-w64-mingw32 or
# i686-w64-mingw32; the compilers must be on PATH (tool/prepare_windows.py toolchain).
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_TRY_COMPILE_PLATFORM_VARIABLES NEKO_TRIPLET NEKO_CASE_DIR NEKO_WINRT_DIR)
if(NEKO_TRIPLET MATCHES "^armv7")
  set(CMAKE_SYSTEM_PROCESSOR arm)
else()
  set(CMAKE_SYSTEM_PROCESSOR x86)
endif()
set(CMAKE_C_COMPILER ${NEKO_TRIPLET}-clang)
set(CMAKE_CXX_COMPILER ${NEKO_TRIPLET}-clang++)
set(CMAKE_RC_COMPILER ${NEKO_TRIPLET}-windres)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)

# Windows 10 APIs, the case-forwarding headers, the C++/WinRT projection, and Microsoft extensions that
# Visual Studio accepts by default.
set(flags "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNTDDI_VERSION=0x0A000006 -D_NATIVE_NULLPTR_SUPPORTED -isystem \"${CMAKE_CURRENT_LIST_DIR}/include\" -fms-extensions")
if(NEKO_CASE_DIR)
  string(APPEND flags " -isystem \"${NEKO_CASE_DIR}\"")
endif()
if(NEKO_WINRT_DIR)
  string(APPEND flags " -isystem \"${NEKO_WINRT_DIR}\"")
endif()
set(CMAKE_C_FLAGS_INIT "${flags}")
# Microsoft's standard library pulls these in indirectly, and plugins rely on it.
set(CMAKE_CXX_FLAGS_INIT "${flags} -include algorithm -include iterator -include string -Wno-c++11-narrowing")
# One self-contained file each: no libc++.dll or libunwind.dll next to the program.
foreach(kind EXE SHARED MODULE)
  set(CMAKE_${kind}_LINKER_FLAGS_INIT "-static -Wl,--gc-sections")
endforeach()
