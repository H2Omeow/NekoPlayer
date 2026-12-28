cmake_minimum_required(VERSION 3.22.1)
project("nekoplayer_audio_effects")
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../../../../native_plugins"
    "${CMAKE_CURRENT_BINARY_DIR}/native_plugins")

# 和桌面端共用的音效处理
set(NEKO_AUDIO "${CMAKE_CURRENT_SOURCE_DIR}/../../../../native_audio")
add_library(nekoplayer_audio_effects SHARED
    native-audio-effects.cpp
    "${NEKO_AUDIO}/time-stretch.cpp"
)
target_include_directories(nekoplayer_audio_effects PRIVATE "${NEKO_AUDIO}")

# 变速要一直算：调试版也开优化；放宽浮点规则，32 位 ARM 才能一次算四个数
set_source_files_properties("${NEKO_AUDIO}/time-stretch.cpp" PROPERTIES COMPILE_OPTIONS "-O3;-ffast-math")

find_library(log-lib log)

# Android 15+ 16KB Page Size 适配
target_link_options(nekoplayer_audio_effects PRIVATE "-Wl,-z,max-page-size=16384")

target_link_libraries(nekoplayer_audio_effects ${log-lib})
