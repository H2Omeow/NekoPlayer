#!/bin/bash
# 把编好的东西组装成引擎包，给 desktop_flutter/tool/build_{windows,linux}_32.py 用。
# 用法: package.sh windows-arm|windows-x86|linux-arm|linux-x86 输出目录 [引擎编译目录] [ANGLE 编译目录]
set -euo pipefail; . "$(dirname "$0")/common.sh"
TARGET=$1; D=$2; ARCH=${TARGET#*-}; O=${3:-$ENGINE/out/$TARGET}; ANGLE=${4:-$ROOT/eng/aroot/out/angle-$ARCH}
P=$ENGINE/flutter/shell/platform; W=$ROOT/w32
rm -rf "${D:?}"; mkdir -p "$D/licenses/flutter-engine" "$D/licenses/dart"
cp "$ENGINE/flutter/LICENSE" "$D/licenses/flutter-engine/"; cp "$ROOT/src/sdk/LICENSE" "$D/licenses/dart/"
cp -r "$W/decoder/$TARGET/package" "$D/decoder"

if [[ $TARGET = windows-* ]]; then
  TRIPLET=$([ $ARCH = arm ] && echo armv7-w64-mingw32 || echo i686-w64-mingw32); STRIP=$LLVM_MINGW/bin/$TRIPLET-strip
  mkdir -p "$D"/{cpp_client_wrapper/include,libmpv/include/mpv,winrt}
  cp "$O"/flutter_windows.dll "$O"/flutter_windows.dll.lib "$P"/windows/public/flutter_windows.h "$P"/common/public/flutter_*.h "$D/"
  "$STRIP" --strip-unneeded "$D/flutter_windows.dll"
  # C++ 封装层，目录结构和官方发布包相同
  C=$P/common/client_wrapper; X=$P/windows/client_wrapper
  cp "$C"/{binary_messenger_impl.h,byte_buffer_streams.h,core_implementations.cc,plugin_registrar.cc,standard_codec.cc,texture_registrar_impl.h} "$X"/{flutter_engine.cc,flutter_view_controller.cc} "$D/cpp_client_wrapper/"
  cp -r "$C/include/flutter" "$X/include/flutter" "$D/cpp_client_wrapper/include/"
  cp -r "$ROOT/eng/winrt/pkg2/include" "$D/winrt/"
  # libmpv
  cp "$W/build/$ARCH/mpv/libmpv-2.dll" "$W/build/$ARCH/mpv/libmpv.dll.a" "$D/libmpv/"; "$STRIP" --strip-unneeded "$D/libmpv/libmpv-2.dll"
  cp "$W"/src/mpv/libmpv/*.h "$D/libmpv/include/mpv/"; cp "$W"/src/mpv/libmpv/*.h "$D/libmpv/include/"
  { echo "libmpv-2.dll is an LGPL build. It contains the libraries below, built with tools/engine32/libmpv/build_libmpv.sh"
    echo "and the patches in tools/engine32/patches of https://github.com/H2Omeow/NekoPlayer (branch legacy_support)."; echo
    for l in mpv ffmpeg7 libass libplacebo freetype fribidi harfbuzz dav1d zlib; do
      echo "$(basename $l 7): $(git -C "$W/src/$l" remote get-url origin) $(git -C "$W/src/$l" rev-parse HEAD)"
      mkdir -p "$D/licenses/libmpv/$l"
      for f in "$W/src/$l"/{Copyright,LICENSE,LICENSE.LGPL,LICENSE.TXT,LICENSE.md,COPYING,COPYING.LGPLv2.1,docs/FTL.TXT}; do [ ! -f "$f" ] || cp "$f" "$D/licenses/libmpv/$l/"; done
    done; } > "$D/licenses-libmpv.txt"; mv "$D/licenses-libmpv.txt" "$D/licenses/libmpv/README.txt"
  # ANGLE
  mkdir -p "$D/angle/lib"; cp "$ANGLE"/libEGL.dll "$ANGLE"/libGLESv2.dll "$D/angle/"; "$STRIP" --strip-unneeded "$D"/angle/*.dll
  cp "$ANGLE"/libEGL.dll.lib "$ANGLE"/libGLESv2.dll.lib "$D/angle/lib/"; cp -r "$ROOT/eng/dl/angle-src/include" "$ROOT/eng/dl/angle-src/LICENSE" "$D/angle/"
  TOOLCHAIN=$(basename "$LLVM_MINGW")
else
  cp "$O/libflutter_linux_gtk.so" "$D/"; llvm-strip --strip-unneeded "$D/libflutter_linux_gtk.so"
  mkdir "$D/flutter_linux"; cp "$P"/linux/public/flutter_linux/*.h "$D/flutter_linux/"
  TOOLCHAIN="Clang, Ubuntu 18.04 sysroot"
fi

# x86 没有 AOT，不需要 gen_snapshot
if [ $ARCH = arm ]; then
  OS=${TARGET%-*}; mkdir -p "$D/gen_snapshot/linux-x64"
  cp "$ROOT/dart32/out/gen-$OS/gen_snapshot" "$D/gen_snapshot/linux-x64/"; llvm-strip "$D/gen_snapshot/linux-x64/gen_snapshot"
  if [ -f "$ROOT/dart32/out/gen-$OS-winhost/gen_snapshot.exe" ]; then
    mkdir -p "$D/gen_snapshot/windows-x64"; cp "$ROOT/dart32/out/gen-$OS-winhost/gen_snapshot.exe" "$D/gen_snapshot/windows-x64/"
    "$LLVM_MINGW/bin/x86_64-w64-mingw32-strip" "$D/gen_snapshot/windows-x64/gen_snapshot.exe"
  fi
fi
printf '{\n  "target": "%s",\n  "flutter": "3.47.7",\n  "dart": "3.13.5",\n  "toolchain": "%s"\n}\n' "$TARGET" "$TOOLCHAIN" > "$D/BUILD-INFO.json"
du -sh "$D"
