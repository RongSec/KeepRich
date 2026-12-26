#!/bin/bash
# 永远富裕 · 外部调用命令行工具
#
# 用法：
#   bash scripts/keeprich-api.sh login                          # 用账号密码登录，保存 uid
#   bash scripts/keeprich-api.sh token create "我的脚本" write 90  # 生成外部访问密钥（明文只显示一次）
#   bash scripts/keeprich-api.sh token list                     # 查看已生成的密钥
#   bash scripts/keeprich-api.sh token revoke 3                 # 吊销密钥（立即生效）
#   bash scripts/keeprich-api.sh overview personal              # 读取总览（personal / family）
#   bash scripts/keeprich-api.sh tx list personal 1 20          # 账单列表
#   bash scripts/keeprich-api.sh tx add --type expense --amount 23.5 --category daily --note 午饭 --bucket consumption
#   bash scripts/keeprich-api.sh me                             # 当前身份
#   bash scripts/keeprich-api.sh get /plan?scope=personal       # 任意 GET
#   bash scripts/keeprich-api.sh post /transactions '{"scope":"personal","type":"expense","category":"daily","amount":12.5}'
#   bash scripts/keeprich-api.sh delete /transactions/123
#
# 配置保存在 ~/.keeprich/config（权限 600），也可用环境变量覆盖：
#   KR_BASE        服务端地址（默认 https://keeprich-finance.app.workbuddy.host）
#   KR_SHARE_CODE  云托管分享码
#   KR_UID         账号 uid（App 本地优先身份；仅本机调试用）
#   KR_KEY         外部访问密钥 kr_...（推荐，脚本 / 第三方调用都用它）
#
# 详细接口说明见 docs/API_EXTERNAL.md。脚本不在仓库里保存任何密钥。
set -euo pipefail

CFG_DIR="${HOME}/.keeprich"
CFG="${CFG_DIR}/config"

# 先读配置文件，再让环境变量覆盖（环境变量优先）
if [ -f "$CFG" ]; then
  while IFS='=' read -r _k _v; do
    case "$_k" in
      KR_BASE|KR_SHARE_CODE|KR_UID|KR_KEY)
        if [ -z "${!_k:-}" ]; then export "$_k=$_v"; fi
        ;;
    esac
  done < "$CFG"
fi

BASE="${KR_BASE:-https://keeprich-finance.app.workbuddy.host}"
SC="${KR_SHARE_CODE:-A2OVQW6LVY}"
BASE="${BASE%/}"

usage() {
  sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
  cat <<'EOF'

常用示例：
  bash scripts/keeprich-api.sh login
  bash scripts/keeprich-api.sh token create "我的 Mac" write 90
  bash scripts/keeprich-api.sh overview personal
EOF
}

die() { echo "错误：$*" >&2; exit 1; }

need_python() { command -v python3 >/dev/null 2>&1 || die "需要 python3 来解析响应"; }

# save_cfg KEY VALUE：写入/更新 ~/.keeprich/config（600 权限，只保存非敏感与用户自己的密钥）
save_cfg() {
  local key="$1" val="$2" tmp
  mkdir -p "$CFG_DIR"
  chmod 700 "$CFG_DIR"
  tmp="$(mktemp "${CFG}.XXXXXX")"
  if [ -f "$CFG" ]; then
    grep -v "^${key}=" "$CFG" > "$tmp" || true
  fi
  printf '%s=%s\n' "$key" "$val" >> "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$CFG"
  export "$key=$val"
}

# print_json：有 python3 就格式化输出，否则原样输出
print_json() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -m json.tool --no-ensure-ascii 2>/dev/null || cat
  else
    cat
  fi
}

# raw_api METHOD PATH [BODY] [AUTH_MODE]
#   AUTH_MODE: auto（默认，有 KR_KEY 用密钥，否则用 uid）/ uid（强制 uid，用于管理密钥）
raw_api() {
  local method="$1" path="$2" body="${3:-}" mode="${4:-auto}"
  local tmp code
  tmp="$(mktemp)"
  local -a args=(-sS -o "$tmp" -w '%{http_code}' -X "$method" "$BASE$path"
    -H "X-Share-Code: $SC" -H "Accept: application/json")
  if [ "$mode" = "uid" ] || { [ "$mode" = "auto" ] && [ -z "${KR_KEY:-}" ]; }; then
    [ -n "${KR_UID:-}" ] || { rm -f "$tmp"; die "还没有登录：先执行 bash scripts/keeprich-api.sh login（或设置 KR_UID / KR_KEY）"; }
    args+=(-H "X-Finance-UID: $KR_UID")
  else
    args+=(-H "X-Finance-Key: $KR_KEY")
  fi
  if [ -n "$body" ]; then
    args+=(-H 'Content-Type: application/json' -d "$body")
  fi
  code="$(curl "${args[@]}")" || { rm -f "$tmp"; die "请求失败，请检查网络与服务端地址 $BASE"; }
  local out
  out="$(cat "$tmp")"; rm -f "$tmp"
  if [ "$code" -ge 400 ]; then
    echo "HTTP $code" >&2
    printf '%s\n' "$out" | print_json >&2
    exit 1
  fi
  printf '%s\n' "$out" | print_json
}

# api_field JSON PATH：用 python3 从 JSON 中取字段（如 data.token）
api_field() {
  need_python
  python3 -c '
import json, sys
d = json.load(sys.stdin)
for k in sys.argv[1].split("."):
    if isinstance(d, list):
        d = d[int(k)]
    else:
        d = d.get(k)
    if d is None:
        break
print("" if d is None else d)
' "$1" <<< "$2"
}

cmd_login() {
  need_python
  local user pass body tmp code resp uid
  read -r -p "用户名或邮箱： " user
  read -r -s -p "密码（不回显）： " pass; echo
  [ -n "$user" ] || die "用户名不能为空"
  [ -n "$pass" ] || die "密码不能为空"
  # 密码经环境变量传给 python 组装 JSON，再经 stdin 交给 curl，不出现在命令行参数里
  body="$(KR_LOGIN_USER="$user" KR_LOGIN_PASS="$pass" python3 -c '
import json, os
print(json.dumps({"username": os.environ["KR_LOGIN_USER"], "password": os.environ["KR_LOGIN_PASS"],
                  "deviceName": "keeprich-cli", "platform": "cli"}))
')"
  tmp="$(mktemp)"
  code="$(printf '%s' "$body" | curl -sS -o "$tmp" -w '%{http_code}' -X POST "$BASE/api/auth/login" \
    -H "X-Share-Code: $SC" -H 'Content-Type: application/json' -d @-)" || code=""
  resp="$(cat "$tmp")"; rm -f "$tmp"
  if [ "$code" != "200" ]; then
    echo "登录失败（HTTP ${code:-无响应}）：" >&2
    printf '%s\n' "$resp" | print_json >&2
    exit 1
  fi
  uid="$(api_field data.uid "$resp")"
  [ -n "$uid" ] || die "登录响应里没有 uid"
  save_cfg KR_BASE "$BASE"
  save_cfg KR_SHARE_CODE "$SC"
  save_cfg KR_UID "$uid"
  echo "登录成功，已保存 uid=$uid 到 $CFG"
  echo "下一步：bash scripts/keeprich-api.sh token create \"我的脚本\" write 90"
}

cmd_token() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    list)
      raw_api GET /api/tokens "" uid
      ;;
    create)
      local name="${1:-我的脚本}" scope="${2:-read}" days="${3:-0}"
      [ "$name" != "" ] || name="我的脚本"
      local body resp token
      body="$(python3 -c 'import json,sys; print(json.dumps({"name":sys.argv[1],"scope":sys.argv[2],"expiresInDays":int(sys.argv[3])}))' "$name" "$scope" "$days")"
      resp="$(raw_api POST /api/tokens "$body" uid)"
      token="$(api_field data.token "$resp")"
      echo "密钥（只显示这一次，请妥善保存）："
      echo "  $token"
      if [ -z "${KR_KEY:-}" ]; then
        save_cfg KR_KEY "$token"
        echo "已设为默认密钥并写入 ${CFG}（后续命令自动使用）。"
      else
        echo "当前默认密钥保持不变；如需切换：编辑 $CFG 里的 KR_KEY，或 export KR_KEY=$token"
      fi
      ;;
    revoke)
      local id="${1:-}"
      [ -n "$id" ] || die "用法：token revoke <id>"
      raw_api DELETE "/api/tokens/$id" "" uid
      ;;
    *)
      die "用法：token list | token create <名称> [read|write] [30|90|365|0] | token revoke <id>"
      ;;
  esac
}

cmd_tx() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    list)
      local scope="${1:-personal}" page="${2:-1}" size="${3:-20}"
      raw_api GET "/api/transactions?scope=$scope&page=$page&size=$size"
      ;;
    add)
      local type="" amount="" category="" note="" scope="personal" bucket="" day=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --type) type="${2:-}"; shift 2 ;;
          --amount) amount="${2:-}"; shift 2 ;;
          --category) category="${2:-}"; shift 2 ;;
          --note) note="${2:-}"; shift 2 ;;
          --scope) scope="${2:-}"; shift 2 ;;
          --bucket) bucket="${2:-}"; shift 2 ;;
          --date) day="${2:-}"; shift 2 ;;
          *) die "未知参数：$1" ;;
        esac
      done
      [ -n "$type" ] && [ -n "$amount" ] && [ -n "$category" ] || die "用法：tx add --type expense --amount 23.5 --category daily [--note 午饭] [--scope personal] [--bucket consumption] [--date 2026-12-26]"
      local body
      body="$(python3 - "$type" "$amount" "$category" "$note" "$scope" "$bucket" "$day" <<'PY'
import json, sys, time, datetime
typ, amount, category, note, scope, bucket, day = sys.argv[1:8]
body = {"scope": scope, "type": typ, "amount": float(amount), "category": category, "note": note}
if day:
    dt = datetime.datetime.strptime(day, "%Y-%m-%d").replace(hour=12)
    body["occurredAt"] = int(dt.timestamp())
if bucket:
    if typ == "income":
        body["targetBucket"] = bucket
    else:
        body["sourceBucket"] = bucket
print(json.dumps(body, ensure_ascii=False))
PY
)"
      raw_api POST /api/transactions "$body"
      ;;
    *)
      die "用法：tx list [scope] [page] [size] | tx add ..."
      ;;
  esac
}

main() {
  local cmd="${1:-}"; [ $# -gt 0 ] && shift || true
  case "$cmd" in
    ""|-h|--help|help) usage ;;
    login) cmd_login ;;
    token) cmd_token "$@" ;;
    tx) cmd_tx "$@" ;;
    me) raw_api GET /api/auth/me ;;
    overview) raw_api GET "/api/overview?scope=${1:-personal}" ;;
    get) [ -n "${1:-}" ] || die "用法：get <路径>"; raw_api GET "$1" ;;
    post) [ -n "${1:-}" ] || die "用法：post <路径> <JSON>"; raw_api POST "$1" "${2:-}" ;;
    put) [ -n "${1:-}" ] || die "用法：put <路径> <JSON>"; raw_api PUT "$1" "${2:-}" ;;
    delete) [ -n "${1:-}" ] || die "用法：delete <路径>"; raw_api DELETE "$1" ;;
    *) die "未知命令：${cmd}（bash scripts/keeprich-api.sh help 查看用法）" ;;
  esac
}

main "$@"
