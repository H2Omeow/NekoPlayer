#!/bin/bash
# 拉完源码后运行一次：打补丁、放补充文件、建链接、编译参数转换器。可以重复运行。
set -euo pipefail; . "$(dirname "$0")/common.sh"
T=$ENGINE/flutter/third_party
link() { mkdir -p "$(dirname "$2")"; ln -sfn "$1" "$2"; }
patch_tree() { # 源码目录 补丁名
  if git -C "$1" apply --check "$KIT/patches/$2.patch" 2>/dev/null; then git -C "$1" apply "$KIT/patches/$2.patch"; echo "已打 $2"
  elif git -C "$1" apply --check -R "$KIT/patches/$2.patch" 2>/dev/null; then echo "$2 之前打过"
  else echo "$2 打不上：$1 的版本和 sources.tsv 不同？"; exit 1; fi
}
patch_tree "$ROOT/src/flutter" flutter; patch_tree "$ROOT/src/sdk" dart-sdk
for l in skia freetype2 libpng rapidjson; do patch_tree "$T/$l" $l; done
for p in mpv-angle-without-opengl32 mpv-arm32-memorybarrier; do patch_tree "$ROOT/w32/src/mpv" $p; done

cp -r "$KIT/overlay/flutter/." "$ENGINE/flutter/"
for t in ar nm objcopy readelf strip; do link "$(command -v llvm-$t)" "$ENGINE/flutter/buildtools/linux-x64/clang/bin/llvm-$t"; done
rm -rf "$T/angle/include"; cp -r "$ROOT/eng/dl/angle-src/include" "$T/angle/include"
link "$ROOT/src/sdk" "$T/dart"; link "$ROOT/src/boringssl" "$T/boringssl/src"; link "$ROOT/src/icu/icu4c/source" "$T/icu/source"
link "$ROOT/src/llvm20/libcxx" "$T/libcxx"; link "$ROOT/src/llvm20/libcxxabi" "$T/libcxxabi"; link "$ROOT/src/llvm20/libc" "$T/llvm_libc"
link "$ROOT/eng/dl/chromium/third_party/zlib" "$T/zlib"; link "$ROOT/eng/dl/chromium/third_party/abseil-cpp" "$ENGINE/third_party/abseil-cpp"
link "$T/vulkan-deps/vulkan-headers/src" "$ROOT/eng/dl/angle-src/third_party/vulkan-headers/src"

# 单独编 ANGLE 用的根目录：除了 ANGLE 本身，其余都指回引擎源码
A=$ROOT/eng/aroot; mkdir -p "$A/flutter/third_party"
for d in build build_overrides third_party tools; do link "$ENGINE/$d" "$A/$d"; done
for f in "$ENGINE"/flutter/*; do [ "$(basename "$f")" = third_party ] || link "$f" "$A/flutter/$(basename "$f")"; done
for f in "$T"/*; do link "$f" "$A/flutter/third_party/$(basename "$f")"; done
link "$ROOT/eng/dl/angle-src" "$A/flutter/third_party/angle"

# llvm-mingw：头文件垫片和参数转换器
I=$ROOT/eng/tool/inc; mkdir -p "$I/case"; cp -r "$KIT/toolchain/inc/." "$I/"
while read -r name kind target; do
  if [ $kind = include_next ]; then printf '#include_next <%s>\n#undef interface\n' "$target"; else printf '#include <%s>\n' "$target"; fi > "$I/case/$name"
done < "$KIT/toolchain/case-headers.txt"
cc -O2 -DNEKO_INC="\"$I\"" "$KIT/toolchain/ccwrap.c" -o "$ROOT/eng/tool/ccwrap" 2>/dev/null
link "$I/case" "$ROOT/dart32/inc/case"; link "$ROOT/w32/src/zlib" "$ROOT/dart32/inc/zlib"; cp "$I/mingw_prelude.h" "$ROOT/dart32/inc/"

# Linux 目标：系统的 clang 加一层包装
L=$ROOT/tc-linux/bin; mkdir -p "$L"; cp "$KIT/toolchain/linux/clang" "$L/clang"; sed 's#/usr/bin/clang #/usr/bin/clang++ #' "$KIT/toolchain/linux/clang" > "$L/clang++"; chmod +x "$L"/clang*
for triplet in arm-linux-gnueabihf i686-linux-gnu; do for t in ar nm readelf strip; do link "/usr/bin/$triplet-$t" "$L/$triplet-$t"; done; done
echo "准备好了，接着用 configure.sh 生成编译配置"
