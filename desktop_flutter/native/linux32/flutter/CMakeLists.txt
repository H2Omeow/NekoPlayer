# Replaces linux/flutter/CMakeLists.txt for the 32-bit Linux builds. The Flutter tool cannot produce these
# targets, so the engine comes from a prebuilt package and nothing here calls the Flutter tool. Copied into
# the build directory by tool/build_linux_32.py together with generated_config.cmake,
# generated_plugins.cmake and the plugin registrant.
cmake_minimum_required(VERSION 3.13)

include("${CMAKE_CURRENT_SOURCE_DIR}/generated_config.cmake")

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(GLIB REQUIRED IMPORTED_TARGET glib-2.0)
pkg_check_modules(GIO REQUIRED IMPORTED_TARGET gio-2.0)

set(FLUTTER_LIBRARY "${NEKO_ENGINE_DIR}/libflutter_linux_gtk.so")
foreach(name NEKO_ENGINE_DIR FLUTTER_LIBRARY FLUTTER_ICU_DATA_FILE PROJECT_BUILD_DIR AOT_LIBRARY)
  set(${name} "${${name}}" PARENT_SCOPE)
endforeach()

add_custom_target(flutter_assemble)

add_library(flutter INTERFACE)
# The parent directory is for "flutter/generated_plugin_registrant.h".
target_include_directories(flutter INTERFACE "${NEKO_ENGINE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/..")
target_link_libraries(flutter INTERFACE "${FLUTTER_LIBRARY}" PkgConfig::GTK PkgConfig::GLIB PkgConfig::GIO)
