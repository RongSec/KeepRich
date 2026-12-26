#!/bin/bash
# 永远富裕 · 云服务数据库直连工具（只读）
#
# 直连 WorkBuddy 云服务（PostgREST 风格 HTTP 接口），不经过 App 后端、不经过 WorkBuddy 客户端。
# 本项目的云数据库只有一张表 finance_snapshot（id=1，payload 为整库 JSON 快照）。
#
# 用法：
#   bash scripts/cloud-db.sh ping                 # 连通性自检（不下载快照正文）
#   bash scripts/cloud-db.sh summary              # 快照概览：导出时间、表清单与行数
#   bash scripts/cloud-db.sh tables               # 只看表名与行数
#   bash scripts/cloud-db.sh export [输出文件]     # 导出整份快照 JSON（默认 ./finance-snapshot.json）
#   bash scripts/cloud-db.sh raw 'finance_snapshot?select=id,updated_at'
#   bash scripts/cloud-db.sh sql-free '<python 表达式>'   # 高级：对快照 payload 做只读处理后打印
#
# 凭证（三选一，脚本不写死密钥）：
#   1. 环境变量 WBCS_KEY（或云服务访问密钥）
#   2. 仓库本地文件 cloud/secrets/cloudsync.local.yaml（不入库，sync.sh 会复制到云端部署目录）
#   3. 环境变量 WBCS_SIDECAR 指向任意含 apiKey: 的 yaml
#
# 环境变量：
#   WBCS_BASE   数据面地址，默认 https://keeprich-finance.app.workbuddy.host/.cloud/database/rest
#   WBCS_TABLE  表名，默认 finance_snapshot
#   WBCS_ID     行主键，默认 1
#
# ⚠️ 只读：写入整库快照会覆盖 App 的唯一事实源（并会被服务端下一次推送覆盖），本脚本不提供写命令。
#    云数据库接口约束：不要发 Origin/Referer；DELETE 被网关拒绝；PATCH 需自行写 updated_at。
#    详见 docs/CLOUD_SERVICE.md。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEY="${WBCS_KEY:-${WB_ACCESS_KEY:-}}"
SIDECAR="${WBCS_SIDECAR:-$ROOT/cloud/secrets/cloudsync.local.yaml}"

if [ -z "$KEY" ] && [ -f "$SIDECAR" ]; then
  KEY="$(grep -E '^[[:space:]]*apiKey:' "$SIDECAR" | head -1 | sed -E 's/.*apiKey:[[:space:]]*"?([^"#]+)"?.*/\1/' | tr -d '[:space:]')"
fi
BASE="${WBCS_BASE:-https://keeprich-finance.app.workbuddy.host/.cloud/database/rest}"
BASE="${BASE%/}"
TABLE="${WBCS_TABLE:-finance_snapshot}"
ID="${WBCS_ID:-1}"

die() { echo "错误：$*" >&2; exit 1; }
need_python() { command -v python3 >/dev/null 2>&1 || die "需要 python3"; }

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
}

# rest_get PATH：只读 GET；只带 x-wb-webapp-access-key + Accept，绝不带 Origin/Referer
rest_get() {
  local path="$1"
  [ -n "$KEY" ] || die "未找到云服务访问密钥：设置 WBCS_KEY，或提供 $SIDECAR"
  curl -sS -m 30 -H "x-wb-webapp-access-key: $KEY" -H 'Accept: application/json' "$BASE/$path"
}

# fetch_snapshot：取 id=1 的整行（id/updated_at/payload）
fetch_snapshot() {
  need_python
  rest_get "$TABLE?id=eq.$ID&select=id,updated_at,payload" | python3 -c '
import json, sys
rows = json.load(sys.stdin)
if not rows:
    sys.stderr.write("云数据库里没有这一行（表或 id 不存在）\n"); sys.exit(1)
row = rows[0]
print(json.dumps({"id": row.get("id"), "updated_at": row.get("updated_at"), "payload": row.get("payload")}, ensure_ascii=False))
'
}

cmd_ping() {
  echo "数据面: $BASE/$TABLE"
  echo "密钥指纹: ${KEY:0:12}…（长度 ${#KEY}）"
  local out
  out="$(rest_get "$TABLE?id=eq.$ID&select=id,updated_at")" || die "连接失败（检查网络/密钥/表名）"
  echo "响应: $out"
}

cmd_summary() {
  fetch_snapshot | python3 -c '
import json, sys
row = json.load(sys.stdin)
p = row["payload"] or {}
counts = p.get("counts") or {}
print("行: id=%s updated_at=%s" % (row.get("id"), row.get("updated_at")))
print("快照 schemaVersion=%s appVersion=%s exportedAt=%s" % (p.get("schemaVersion"), p.get("appVersion"), p.get("exportedAt")))
print("表数: %d" % len(counts))
for name in sorted(counts):
    print("  %-28s %d 行" % (name, counts[name]))
'
}

cmd_tables() {
  fetch_snapshot | python3 -c '
import json, sys
p = json.load(sys.stdin)["payload"] or {}
for name, n in sorted((p.get("counts") or {}).items()):
    print("%-28s %s" % (name, n))
'
}

cmd_export() {
  local out="${1:-./finance-snapshot.json}"
  fetch_snapshot | python3 -c '
import json, sys, os
out = sys.argv[1]
row = json.load(sys.stdin)
with open(out, "w", encoding="utf-8") as f:
    json.dump(row["payload"], f, ensure_ascii=False, indent=1)
p = row["payload"] or {}
print("已导出 %s（%d 字节，updated_at=%s，表数=%d）" % (out, os.path.getsize(out), row.get("updated_at"), len(p.get("counts") or {})))
' "$out"
}

cmd_raw() {
  local path="${1:-}"
  [ -n "$path" ] || die "用法：raw 'finance_snapshot?select=id,updated_at'"
  rest_get "$path" | python3 -c '
import json, sys
raw = sys.stdin.read()
try:
    print(json.dumps(json.loads(raw), ensure_ascii=False, indent=2))
except Exception:
    print(raw)
'
}

cmd_sqlfree() {
  local expr="${1:-}"
  [ -n "$expr" ] || die "用法：sql-free 'sorted((payload[\"counts\"] or {}).items())'"
  fetch_snapshot | python3 -c '
import json, sys
row = json.load(sys.stdin)
payload = row["payload"] or {}
print(eval(sys.argv[1]))
' "$expr"
}

case "${1:-}" in
  ""|-h|--help|help) usage ;;
  ping|info) cmd_ping ;;
  summary) cmd_summary ;;
  tables) cmd_tables ;;
  export) shift; cmd_export "${1:-}" ;;
  raw|get) shift; cmd_raw "${1:-}" ;;
  sql-free) shift; cmd_sqlfree "${1:-}" ;;
  *) die "未知命令：${1}（bash scripts/cloud-db.sh help 查看用法）" ;;
esac
