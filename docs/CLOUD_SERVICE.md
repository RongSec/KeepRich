# 直连 WorkBuddy 云服务（不用 WorkBuddy 客户端、不用我）

「永远富裕」的云端后端有两层，别混淆：

| 层 | 是什么 | 地址 |
| --- | --- | --- |
| 应用服务端 | 我们自己的 Go 后端（记账业务 API，见 `docs/API_EXTERNAL.md`） | `https://keeprich-finance.app.workbuddy.host/api/...` |
| **WorkBuddy 云服务** | 平台托管的后端套件（PostgREST 数据库 / 认证 / 存储 / LLM），本项目只用了它的**数据库** | `https://keeprich-finance.app.workbuddy.host/.cloud/database/rest/...` |

本文档讲的是第二层：**直接连接云服务的云数据库**。它是公网 HTTPS 接口，任何电脑、任何程序都能连，
不需要 WorkBuddy 在线，也不需要经过 AI。

## 1. 云服务身份信息

| 项 | 值 |
| --- | --- |
| 应用名 / applicationId | 永远富裕 / `wbapp_y6guj7h419fuquBPApQZYO` |
| 云服务 resourceId | `wbcs_gsP5OQ5xmwRlYSO5Fyh2DB` |
| endpoint | `https://keeprich-finance.app.workbuddy.host` |
| 数据库数据面 | `https://keeprich-finance.app.workbuddy.host/.cloud/database/rest` |
| oauthRelayBaseUrl（本项目未用） | `https://www.workbuddy.cn/v2/as/genie-baas/oauth` |
| publishableKey（访问密钥） | **不写进本文件**（公开仓库）。本机在 `cloud/secrets/cloudsync.local.yaml` 的 `apiKey` 字段；也可以运行 `bash scripts/cloud-db.sh ping` 看指纹，或让 `workbuddy_cloud_service` 的 `inspect/activate` 返回 `publicConfig` |

> 云服务底层是托管 PostgreSQL，但平台**不暴露 psql 连接串**——所谓「自己连接」就是下面这些 HTTP 接口或官方 SDK，不是 `psql` 直连。要真·SQL 连接串只能把后端迁到自己的服务器（MySQL，代码已支持）。

## 2. 云数据库里有什么

本项目只建了一张表：

```
finance_snapshot
  id          bigint 主键，固定 1
  payload     jsonb  —— 整库快照：{schemaVersion, appVersion, exportedAt, counts, tables}
  updated_at  timestamptz —— 客户端写入的 RFC3339 UTC 时间
```

- `payload.tables` 里按表名放着全库数据，目前 20 张表（`users`、`families`、`transactions`、`purchase_plans`、…）。
- **这是 App 的唯一事实源**：Go 服务端启动时把快照导入 SQLite，之后每次写操作 1.5 秒防抖后把整库重新推回这一行。
- `users` 表含 bcrypt 口令哈希；这份快照是整库明文数据，注意保密。
- auth / storage / llm 模块本项目没有使用。

## 3. 方式一：curl / 任意 HTTP 客户端（推荐给脚本）

只带两个头：`x-wb-webapp-access-key: <publishableKey>` 和 `Accept: application/json`。

```bash
BASE="https://keeprich-finance.app.workbuddy.host/.cloud/database/rest"
KEY="$(grep -E '^[[:space:]]*apiKey:' cloud/secrets/cloudsync.local.yaml | sed -E 's/.*apiKey:[[:space:]]*"?([^"#]+)"?.*/\1/')"

# 连通性自检 / 看快照更新时间
curl -sS "$BASE/finance_snapshot?id=eq.1&select=id,updated_at" \
  -H "x-wb-webapp-access-key: $KEY" -H "Accept: application/json"
# → [{"id":1,"updated_at":"2026-12-26T13:40:07+08:00"}]

# 取整份快照
curl -sS "$BASE/finance_snapshot?id=eq.1&select=id,updated_at,payload" \
  -H "x-wb-webapp-access-key: $KEY" -H "Accept: application/json" > snapshot.json

# 按表取？PostgREST 只能按列筛选，取整行后在本地用 python/jq 拆 payload.tables
python3 -c 'import json; p=json.load(open("snapshot.json"))[0]["payload"]; print(p["counts"]["transactions"], p["tables"]["transactions"][:1])'
```

写入（危险，见 §7；只给需要的人）：

```bash
# 更新整份快照：PATCH 必须自己带 updated_at（表上没有触发器），成功返回 204 无 body
curl -sS -o /dev/null -w "%{http_code}\n" -X PATCH "$BASE/finance_snapshot?id=eq.1" \
  -H "x-wb-webapp-access-key: $KEY" -H "Content-Type: application/json" \
  -d '{"payload": <整份快照 JSON>, "updated_at": "2026-12-26T09:40:07Z"}'
```

## 4. 方式二：Python（标准库，无需安装）

```python
import json, urllib.request

BASE = "https://keeprich-finance.app.workbuddy.host/.cloud/database/rest"
KEY = "wbpk_应用ID_你的publishableKey"  # 本机可从 cloud/secrets/cloudsync.local.yaml 读取

def get_snapshot():
    url = f"{BASE}/finance_snapshot?id=eq.1&select=id,updated_at,payload"
    req = urllib.request.Request(url, headers={
        "x-wb-webapp-access-key": KEY,
        "Accept": "application/json",
    })
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read().decode())[0]

row = get_snapshot()
payload = row["payload"]
print(row["updated_at"], payload["counts"]["users"], "个用户")
print(payload["tables"]["transactions"][0])
```

## 5. 方式三：官方 JS SDK（浏览器 / 小程序 / Node）

官方 SDK 是 `@tencent-ai/workbuddy-cloud-sdk`，数据库 API 与 supabase-js 的 `from().select()` 一致：

```bash
npm install @tencent-ai/workbuddy-cloud-sdk@dev
```

```js
import { createWorkBuddyCloud } from '@tencent-ai/workbuddy-cloud-sdk'

const cloud = createWorkBuddyCloud({
  endpoint: 'https://keeprich-finance.app.workbuddy.host',
  publishableKey: '<publishableKey>',
})

const { data, error } = await cloud.database
  .from('finance_snapshot')
  .select('id, updated_at, payload')
  .eq('id', 1)
  .single()
if (error) throw error
console.log(data.updated_at, data.payload.counts)
```

纯 HTML（无构建）用 CDN 形式，全局对象是 `WorkBuddyCloud`：

```html
<script src="https://cdn.jsdelivr.net/npm/@tencent-ai/workbuddy-cloud-sdk@dev/lib/index.global.js"></script>
<script>
  const cloud = WorkBuddyCloud.createWorkBuddyCloud({
    endpoint: 'https://keeprich-finance.app.workbuddy.host',
    publishableKey: '<publishableKey>',
  })
</script>
```

> SDK 面向浏览器/小程序，会自动附带会话与来源信息（服务端按 Origin 精确匹配）；
> 命令行/后端脚本直接用 §3 的 HTTP + `x-wb-webapp-access-key` 更省事（我们的 Go 服务端就是这么做的）。

## 6. 方式四：仓库自带只读脚本

```bash
bash scripts/cloud-db.sh ping            # 连通性自检
bash scripts/cloud-db.sh summary         # 快照概览：导出时间、表清单与行数
bash scripts/cloud-db.sh tables          # 表名 + 行数
bash scripts/cloud-db.sh export ./snap.json   # 导出整份快照 JSON
bash scripts/cloud-db.sh raw 'finance_snapshot?select=id,updated_at'
```

密钥自动从 `cloud/secrets/cloudsync.local.yaml` 读取，也可用环境变量覆盖：
`WBCS_KEY=<publishableKey>`、`WBCS_BASE=<数据面地址>`、`WBCS_SIDECAR=<yaml 路径>`。
脚本**只读**，不提供写命令。

## 7. 接口约束与坑（实测）

| 点 | 说明 |
| --- | --- |
| 请求头 | 只设 `x-wb-webapp-access-key` + `Content-Type`/`Accept`；**不要发 `Origin` / `Referer`**（Origin 不匹配会被网关 403；不带则放行）；`apikey` / `Authorization` 实测 401 |
| 方法 | `GET` 查、`POST` 建行、`PATCH` 改行；**`DELETE` 被网关拒绝（401）** |
| PATCH 响应 | 返回 `204` 无 body，只看状态码，别解析 body |
| `updated_at` | 表上没有触发器，客户端必须自己写 RFC3339 UTC 时间 |
| 根路径 | `GET /.cloud/database/rest/` 返回 403（只允许访问具体表），不能靠它列表 |
| 写入风险 | 直接改 `finance_snapshot` 会覆盖 App 的唯一事实源；必须提交完整合法的快照 JSON，且服务端下一次推送会整体覆盖它。**建议只读**；要改业务数据请走 `docs/API_EXTERNAL.md` 的业务 API（有校验、会同步回快照） |
| 安全 | 这份 publishableKey 能读写整张快照（含全部账本与用户口令哈希）。别提交进 git、别发到公开群/截图；泄露后需要在 WorkBuddy 控制台重置或调整云服务配置 |
| 配额/账单 | 云服务属于应用「永远富裕」，用量与计费在 WorkBuddy 客户端「设置 → 数据管理 → 应用」里查看 |

## 8. 两条路怎么选

- **只想读数据 / 备份 / 做自己的看板**：用本文档的云数据库直连（`scripts/cloud-db.sh export`）或业务 API 的只读密钥。
- **想记账、改计划、删账**：用 `docs/API_EXTERNAL.md` 的业务 API（`X-Finance-Key`），不要直接 PATCH `finance_snapshot`。
