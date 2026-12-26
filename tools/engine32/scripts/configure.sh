#!/bin/bash
# 生成编译配置。用法: configure.sh windows-arm|windows-x86|linux-arm|linux-x86|angle-arm|angle-x86
set -euo pipefail; . "$(dirname "$0")/common.sh"
case $1 in
  angle-*) SOURCE=$ROOT/eng/aroot; DOT=angle.gn;;
  windows-*) SOURCE=$ENGINE; DOT=windows.gn;;
  linux-*) SOURCE=$ENGINE; DOT=linux.gn;;
  *) echo "不认识的目标 $1"; exit 2;;
esac
OUT=${2:-$SOURCE/out/$1}; mkdir -p "$OUT"
sed -e "s#@LLVM_MINGW@#$LLVM_MINGW#g" -e "s#@ROOT@#$ROOT#g" "$KIT/args/$1.gn" > "$OUT/args.gn"
cd "$SOURCE" && "$GN" gen "$OUT" --root=. --dotfile="$KIT/scripts/$DOT"
echo "接着编译: ninja -C $OUT $(case $1 in angle-*) echo libEGL.dll libGLESv2.dll;; windows-*) echo flutter_windows.dll;; linux-*) echo libflutter_linux_gtk.so;; esac)"
