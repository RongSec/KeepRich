#!/usr/bin/env bash
# 构建产物 / 缓存清理：只保留最近三版
#
# 铁律（团队约定）：所有构件、缓存一律只留最近三版，超过的立即删除。
# 用法：bash scripts/prune_builds.sh [--dry-run]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DRY=${1:-}
KEEP=3

act() {  # act <说明> <命令...>
  local desc="$1"; shift
  if [ "$DRY" = "--dry-run" ]; then
    echo "  [dry] $desc"
  else
    "$@" >/dev/null 2>&1 && echo "  ✔ $desc" || echo "  ✘ $desc（跳过）"
  fi
}

echo "== 构建产物与缓存清理（保留最近 ${KEEP} 版）=="

# 1) APK：按文件名里的版本号分组，只留最新 3 版
for dir in "$ROOT/app/build/app/outputs/flutter-apk" "$ROOT/cloud/finance-server/apk"; do
  [ -d "$dir" ] || continue
  # 带版本号后缀的产物（app-1.0.0+44-arm64.apk 之类）
  # 注意：macOS 自带 bash 3.2 没有 mapfile，这里用 while 读
  vers=$(ls "$dir" 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -u -t. -k1,1n -k2,2n -k3,3n)
  cnt=$(printf '%s\n' "$vers" | grep -c . || true)
  if [ "$cnt" -gt "$KEEP" ]; then
    drop=$((cnt - KEEP))
    printf '%s\n' "$vers" | head -n "$drop" | while read -r v; do
      [ -z "$v" ] && continue
      act "删除 APK 旧版本 $v（$(basename "$dir")）" find "$dir" -maxdepth 1 -name "*${v}*" -delete
    done
  else
    echo "  · $(basename "$dir")：版本数 ${cnt:-0} ≤ ${KEEP}，无需清理"
  fi
done

# 2) 可重建的纯缓存（无版本概念，直接清）
act "清理 Flutter 测试缓存 app/build/test_cache" rm -rf "$ROOT/app/build/test_cache"
act "清理 Android 中间产物 app/build/app/intermediates" rm -rf "$ROOT/app/build/app/intermediates"
act "清理 .dill 增量编译缓存" find "$ROOT/app/build" -maxdepth 1 -name "*.cache.dill*" -delete
act "清理 Gradle 构建缓存 app/.gradle" rm -rf "$ROOT/app/.gradle"
act "清理 Flutter 构建缓存 app/.dart_tool/flutter_build" rm -rf "$ROOT/app/.dart_tool/flutter_build"
act "清理 admin 构建缓存 admin/build" rm -rf "$ROOT/admin/build"

# 3) 保留最近三版的构建目录（app/build/app/outputs 之外的历史输出）
if [ -d "$ROOT/app/build/app/outputs/apk" ]; then
  act "清理旧 apk 输出目录 app/build/app/outputs/apk" rm -rf "$ROOT/app/build/app/outputs/apk"
fi

echo "== 完成 =="
du -sh "$ROOT" 2>/dev/null | sed 's/^/  当前项目占用：/'
