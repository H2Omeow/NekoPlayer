# 各脚本共用的路径。所有源码和产物都放在 NEKO32_ROOT 下面，默认 ~/neko32。
KIT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOT=${NEKO32_ROOT:-$HOME/neko32}
GN=${GN:-gn}
ENGINE=$ROOT/src/flutter/engine/src
LLVM_MINGW=${LLVM_MINGW:-$(ls -d "$ROOT"/tc/llvm-mingw-* 2>/dev/null | head -1 || true)}
