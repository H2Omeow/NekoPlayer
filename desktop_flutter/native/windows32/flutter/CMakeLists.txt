# Replaces windows/flutter/CMakeLists.txt for the 32-bit Windows builds. The Flutter tool cannot produce
# these targets, so the engine comes from a prebuilt package and nothing here calls the Flutter tool.
# Written into the build directory by tool/build_windows_32.py together with generated_config.cmake,
# generated_plugins.cmake and the plugin registrant.
cmake_minimum_required(VERSION 3.14)

include("${CMAKE_CURRENT_SOURCE_DIR}/generated_config.cmake")

set(FLUTTER_LIBRARY "${NEKO_ENGINE_DIR}/flutter_windows.dll")
set(WRAPPER_ROOT "${NEKO_ENGINE_DIR}/cpp_client_wrapper")

foreach(name NEKO_ENGINE_DIR FLUTTER_VERSION FLUTTER_VERSION_MAJOR FLUTTER_VERSION_MINOR FLUTTER_VERSION_PATCH
             FLUTTER_VERSION_BUILD FLUTTER_LIBRARY FLUTTER_ICU_DATA_FILE PROJECT_BUILD_DIR AOT_LIBRARY)
  set(${name} "${${name}}" PARENT_SCOPE)
endforeach()

add_custom_target(flutter_assemble)

add_library(flutter INTERFACE)
# The parent directory is for "flutter/generated_plugin_registrant.h".
target_include_directories(flutter INTERFACE "${NEKO_ENGINE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/..")
target_link_libraries(flutter INTERFACE "${FLUTTER_LIBRARY}.lib")

set(CORE "${WRAPPER_ROOT}/core_implementations.cc" "${WRAPPER_ROOT}/standard_codec.cc")

add_library(flutter_wrapper_plugin STATIC ${CORE} "${WRAPPER_ROOT}/plugin_registrar.cc")
add_library(flutter_wrapper_app STATIC ${CORE}
  "${WRAPPER_ROOT}/flutter_engine.cc" "${WRAPPER_ROOT}/flutter_view_controller.cc")
foreach(wrapper flutter_wrapper_plugin flutter_wrapper_app)
  apply_standard_settings(${wrapper})
  set_target_properties(${wrapper} PROPERTIES POSITION_INDEPENDENT_CODE ON CXX_VISIBILITY_PRESET hidden)
  target_link_libraries(${wrapper} PUBLIC flutter)
  target_include_directories(${wrapper} PUBLIC "${WRAPPER_ROOT}/include")
endforeach()
