#!/bin/bash
# 按 sources.tsv 里钉死的提交，从 GitHub 浅拉全部源码。中断后重跑会接着来。
set -euo pipefail; . "$(dirname "$0")/common.sh"
FAILED=0
while IFS=$'\t' read -r path repository commit sparse; do
  [[ $path = \#* ]] && continue
  d=$ROOT/$path; mkdir -p "$d"; cd "$d"
  [ -d .git ] || git init -q .
  if [ "$(git rev-parse -q --verify HEAD 2>/dev/null || true)" = "$commit" ]; then echo "已有 $path"; continue; fi
  git remote get-url origin >/dev/null 2>&1 || git remote add origin "https://github.com/$repository"
  filter=(); if [ -n "$sparse" ]; then git sparse-checkout set $sparse; filter=(--filter=blob:none); fi
  if git fetch -q --depth 1 "${filter[@]}" origin "$commit" && git checkout -q FETCH_HEAD; then echo "完成 $path"; else echo "失败 $path"; FAILED=1; fi
done < "$KIT/sources.tsv"
exit $FAILED
