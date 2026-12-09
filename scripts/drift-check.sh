#!/bin/sh
# 检查发布仓库 app/Sources 与主仓库 Sources 是否完全一致。
# 用法：在发布仓库根目录执行 scripts/drift-check.sh [主仓库路径]
set -eu
main_repo="${1:-../dynamic-island}"
main_sources="$main_repo/Sources/DynamicIsland"
if [ ! -d "$main_sources" ]; then
  echo "找不到主仓库源码：$main_sources" >&2
  exit 2
fi
if diff -rq app/Sources/DynamicIsland "$main_sources"; then
  echo "Sources aligned: app/Sources/DynamicIsland == $main_sources"
else
  echo "Sources differ; sync app/Sources before release" >&2
  exit 1
fi
