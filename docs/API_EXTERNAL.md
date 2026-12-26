# 外部调用服务端（API 指南）

这份文档说明如何从 **App 之外**（脚本、其他客户端、自动化工具、后端服务）调用「永远富裕」云端服务端。

## 1. 服务地址与分享码

| 项 | 值 |
| --- | --- |
| 基础地址 | `https://keeprich-finance.app.workbuddy.host` |
| 云托管分享码 | `A2OVQW6LVY` |
| 响应格式 | `{"code":0,"message":"ok","data":...}`，`code=0` 成功 |

云托管网关要求**每个请求**都带分享码，否则直接 403（HTML「链接不完整」）。两种带法任选其一：

```bash
-H "X-Share-Code: A2OVQW6LVY"                 # 推荐：放请求头，不污染 URL
# 或
.../api/overview?sharecode=A2OVQW6LVY         # 放查询参数
```

> 本文示例统一使用 `X-Share-Code` 请求头。App 内「设置 → 服务端地址」里的地址也带这串分享码。

## 2. 鉴权：三种方式

| 方式 | 请求头 | 适用场景 | 说明 |
| --- | --- | --- | --- |
| **外部访问密钥**（推荐） | `X-Finance-Key: kr_...` | 脚本、第三方客户端、自动化 | 长期有效（可设 30/90/365 天或永久）、可只读/读写、可随时吊销、可查看最近使用时间 |
| 登录会话 | `X-Finance-Token: <accessToken>` | 登录后的 Web / 管理后台 | accessToken 15 分钟过期，refreshToken 24 小时闲置失效；外部脚本要自己处理续期，不推荐 |
| uid 身份 | `X-Finance-UID: <uid>` | 仅本机调试 | App 本地优先架构的裸身份，知道 uid 就能读写全部数据；**不要写进第三方工具或分享出去** |

### 2.1 生成外部访问密钥

密钥管理接口只能用 App 身份（`X-Finance-UID` 或登录会话）调用；用密钥本身管理密钥会被 403。

**用仓库里的命令行工具（最简单）：**

```bash
cd KeepRich
bash scripts/keeprich-api.sh login                              # 输入用户名/密码，保存 uid 到 ~/.keeprich/config
bash scripts/keeprich-api.sh token create "我的 Mac" write 90   # 名称、权限(read|write)、有效期天数(30/90/365/0=永久)
bash scripts/keeprich-api.sh token list                         # 查看已生成的密钥（只显示前缀）
bash scripts/keeprich-api.sh token revoke 3                     # 吊销（立即生效）
```

`login` 会把 `uid` 保存到 `~/.keeprich/config`（权限 600），`token create` 生成的明文密钥只在响应里出现一次，首次创建会自动写入该文件的 `KR_KEY`，后续命令自动使用。

**直接调接口：**

```bash
curl -sS -X POST "https://keeprich-finance.app.workbuddy.host/api/tokens" \
  -H "X-Share-Code: A2OVQW6LVY" \
  -H "X-Finance-UID: <你的 uid>" \
  -H "Content-Type: application/json" \
  -d '{"name":"我的 Mac","scope":"write","expiresInDays":90}'
```

响应 `data.token` 就是密钥（`kr_` 开头，只返回这一次，请立即保存）；`data.item` 是展示信息。

**密钥规则：**

- `scope=read`：只能 GET/HEAD/OPTIONS；写请求返回 403「该密钥为只读，不能执行写入操作」。
- `scope=write`：可调用记账、计划、家庭等业务写接口。
- 外部密钥**永远不授予管理员权限**：`/api/admin/*` 只能用登录会话访问，即使密钥所属账号是管理员。
- 每个账号最多 20 个未吊销密钥；有效期可选 30 / 90 / 365 天或永久（`expiresInDays: 0`）。
- 吊销或账号被停用后立即失效；`lastUsedAt` 每个密钥最多每分钟更新一次。

## 3. 快速开始

```bash
BASE=https://keeprich-finance.app.workbuddy.host
SC=A2OVQW6LVY
KEY=kr_你的密钥

# 总览（personal / family）
curl -sS "$BASE/api/overview?scope=personal" \
  -H "X-Share-Code: $SC" -H "X-Finance-Key: $KEY"

# 账单列表（分页，默认 page=1 size=20，size 最大 200）
curl -sS "$BASE/api/transactions?scope=personal&page=1&size=20" \
  -H "X-Share-Code: $SC" -H "X-Finance-Key: $KEY"

# 记一笔支出（category=daily 日常消费；sourceBucket 可选 cash 待支配 / consumption 消费额度桶）
curl -sS -X POST "$BASE/api/transactions" \
  -H "X-Share-Code: $SC" -H "X-Finance-Key: $KEY" \
  -H "Content-Type: application/json" \
  -d '{"scope":"personal","type":"expense","category":"daily","amount":23.5,"note":"午饭","sourceBucket":"consumption"}'

# 记一笔收入（category=salary 工资，进待支配；金额单位：元）
curl -sS -X POST "$BASE/api/transactions" \
  -H "X-Share-Code: $SC" -H "X-Finance-Key: $KEY" \
  -H "Content-Type: application/json" \
  -d '{"scope":"personal","type":"income","category":"salary","amount":12000,"note":"12 月工资"}'

# 存钱（从待支配转入储蓄桶；category 决定目标桶）
curl -sS -X POST "$BASE/api/transactions" \
  -H "X-Share-Code: $SC" -H "X-Finance-Key: $KEY" \
  -H "Content-Type: application/json" \
  -d '{"scope":"personal","type":"transfer","category":"transfer_saving","amount":2000,"note":"本月存钱"}'

# 删除一笔账单
curl -sS -X DELETE "$BASE/api/transactions/123" \
  -H "X-Share-Code: $SC" -H "X-Finance-Key: $KEY"
```

或者用命令行工具：

```bash
bash scripts/keeprich-api.sh overview personal
bash scripts/keeprich-api.sh tx list personal 1 20
bash scripts/keeprich-api.sh tx add --type expense --amount 23.5 --category daily --note 午饭 --bucket consumption
bash scripts/keeprich-api.sh tx add --type income --amount 12000 --category salary --note 12月工资
bash scripts/keeprich-api.sh tx add --type transfer --amount 2000 --category transfer_saving --note 本月存钱
bash scripts/keeprich-api.sh get "/overview?scope=family"
bash scripts/keeprich-api.sh post /transactions '{"scope":"personal","type":"expense","category":"daily","amount":12.5,"note":"午饭"}'
```

### 3.1 记账字段说明（`POST /api/transactions`）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `scope` | string | `personal` 个人 / `family` 家庭（家庭需已加入家庭） |
| `type` | string | `income` 收入 / `expense` 支出 / `transfer` 存钱转账 |
| `category` | string | 分类代码（见下表），如 `daily`、`salary` |
| `amount` | number | 金额（>0，服务端保留两位小数，单位：元） |
| `note` | string | 备注，可空 |
| `occurredAt` | number | 记账时间（Unix 秒）；不传为当前时间 |
| `targetBucket` | string | 收入目标桶（投资收益入桶用）：`saving` / `investment` / `emergency` / `pension` / `consumption` |
| `sourceBucket` | string | 支出来源桶（单来源）：`cash` / `consumption` / `saving` / `pension` / `emergency` / `housing_fund`，须符合该支出分类的允许来源 |
| `sourceDetails` | array | 多来源支出：`[{"bucket":"cash","amount":10},{"bucket":"consumption","amount":5}]`，各来源之和须等于 `amount` |
| `loanRef` | string | 偿还贷款关联，`category=loan_repay` 时必填：`hf:1` / `cl:2` / `bm:3` |

分类代码：

| 类型 | `category` | 含义 |
| --- | --- | --- |
| 收入 | `salary` | 工资（进待支配） |
| 收入 | `housing_fund` / `past_housing` | 公积金 / 过往公积金（不进年薪） |
| 收入 | `windfall` | 意外收入 |
| 收入 | `investment_return` | 投资收益 / 息金（可配 `targetBucket` 入桶） |
| 收入 | `past_saving` | 过往存款 |
| 支出 | `daily` | 日常消费（来源：`cash` / `consumption`） |
| 支出 | `big_purchase` | 大件购物（来源：`cash` / `saving` / `consumption`） |
| 支出 | `pension` | 养老（来源：`pension` / `consumption`） |
| 支出 | `emergency` | 应急（来源：`emergency` / `consumption`） |
| 支出 | `loan_repay` | 偿还贷款（来源：`cash` / `saving` / `housing_fund` / `consumption`，需 `loanRef`） |
| 存钱 | `transfer_saving` / `transfer_investment` / `transfer_emergency` / `transfer_pension` | 从待支配转入对应桶 |

> 业务校验（中文错误提示）：支出金额不得超过来源桶余额（`consumption` 消费额度桶允许透支，月末结转扣减）；
> 存钱金额不得超过待支配余额；各来源金额之和必须等于总金额。

## 4. 接口清单

除公开接口外，均需要上面的任意一种鉴权（`X-Finance-Key` / `X-Finance-Token` / `X-Finance-UID`）。
`/api/admin/*` 只能用登录会话（管理员），外部密钥访问会被 403。

### 4.1 公开接口（无需鉴权）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/app/version` | 在线更新版本检查 |
| GET | `/api/app/download` | APK 下载代理（`?abi=arm64-v8a`） |
| GET | `/api/app/web-version` | Web 端更新检查 |
| POST | `/api/auth/login` | 用户名/邮箱 + 密码登录（限流 30 次/5 分钟/IP） |
| POST | `/api/auth/refresh` | 刷新会话（同上限流） |
| POST | `/api/auth/device-login` | 设备凭据换会话（同上限流） |
| POST | `/api/auth/register` | 邀请码注册（同上限流） |
| POST | `/api/errors` | 客户端错误上报 |

### 4.2 业务接口

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/auth/me` | 当前账号资料 |
| GET | `/api/tokens` | 列出自己的外部访问密钥（不含明文） |
| POST | `/api/tokens` | 创建密钥（`name`、`scope`、`expiresInDays`） |
| DELETE | `/api/tokens/:id` | 吊销密钥 |
| GET | `/api/overview?scope=personal\|family` | 总览：桶余额、待支配、可用资金等 |
| GET | `/api/overview/chart?scope=...` | 趋势图数据 |
| GET | `/api/plan?scope=...` | 读取财务规划 |
| POST | `/api/plan` | 保存财务规划 |
| GET | `/api/transactions?scope=&type=&category=&recorder=&memberUid=&startAt=&endAt=&exceedWorry=&page=&size=` | 账单列表（`startAt`/`endAt` 为 Unix 秒） |
| POST | `/api/transactions` | 新增账单 |
| PUT | `/api/transactions/:id` | 修改账单 |
| DELETE | `/api/transactions/:id` | 删除账单 |
| GET | `/api/purchase-plans?scope=...` | 大件购买计划列表 |
| POST | `/api/purchase-plans` | 新建大件计划 |
| PUT | `/api/purchase-plans/:id` | 修改大件计划 |
| DELETE | `/api/purchase-plans/:id` | 删除大件计划 |
| POST | `/api/purchase-plans/check` | 大件购买条件校验 |
| GET | `/api/investments` | 投资记录列表 |
| GET | `/api/investments/current` | 当前投资配置 |
| GET | `/api/investments/settlement` | 年度投资汇算 |
| POST | `/api/investments` | 新增/更新投资记录 |
| GET | `/api/family` | 我的家庭信息 |
| POST | `/api/family` | 创建家庭 |
| POST | `/api/family/join` | 申请加入家庭 |
| GET | `/api/family/members` | 家庭成员列表 |
| GET | `/api/future` | 未来财务汇总 |
| GET | `/api/future/housing-loans`、`/commercial-loans`、`/borrowed`、`/benefits` | 各类负债/未来收益列表（各自支持 POST/PUT/DELETE） |
| GET | `/api/future/investment-check` | 月度投资检查 |
| GET | `/api/notifications` | 通知列表 |
| POST | `/api/notifications/:id/read`、`/api/notifications/read-all` | 标记已读 |
| GET | `/api/notifications/settings` | 通知设置 |
| GET | `/api/sync/status` | 云端同步状态 |
| GET | `/api/ws?uid=<uid>` | WebSocket 实时推送（浏览器无法带自定义头，仅此接口允许 `?uid=`） |

> 家庭审批、成员管理、通知设置修改、资料/密码修改等接口同样可用，路径与 App 内一致；
> 完整清单见 `backend/internal/routes/routes.go`。

## 5. 其他语言示例

### Python（标准库，无依赖）

```python
import json, urllib.request

BASE = "https://keeprich-finance.app.workbuddy.host"
HEADERS = {"X-Share-Code": "A2OVQW6LVY", "X-Finance-Key": "kr_你的密钥"}

def get(path):
    req = urllib.request.Request(BASE + path, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read().decode())["data"]

def post(path, body):
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode(), method="POST",
                                 headers={**HEADERS, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read().decode())["data"]

# 记一笔 12.5 元日常消费（来源用消费额度桶）
post("/api/transactions", {"scope": "personal", "type": "expense", "category": "daily",
                           "amount": 12.5, "note": "午饭", "sourceBucket": "consumption"})

data = get("/api/overview?scope=personal")
print(data["remainingBudget"], data["savingBalance"])  # 剩余待支配、储蓄桶余额
```

### Node.js（18+，内置 fetch）

```js
const BASE = "https://keeprich-finance.app.workbuddy.host";
const headers = {
  "X-Share-Code": "A2OVQW6LVY",
  "X-Finance-Key": "kr_你的密钥",
  "Content-Type": "application/json",
};

const res = await fetch(`${BASE}/api/overview?scope=personal`, { headers });
const { code, message, data } = await res.json();
if (code !== 0) throw new Error(message);
console.log(data);
```

### iOS 快捷指令

1. 「获取 URL 内容」：URL 填 `https://keeprich-finance.app.workbuddy.host/api/overview?scope=personal`
2. 方法 `GET`，添加请求头：`X-Share-Code: A2OVQW6LVY`、`X-Finance-Key: kr_你的密钥`
3. 取回 JSON 后用「获取词典值」取 `data` 下的字段即可。

## 6. 错误码与限流

响应体 `code`：

| code | HTTP | 含义 |
| --- | --- | --- |
| `0` | 200 | 成功 |
| `40000` | 400 | 参数不合法（`message` 是中文原因） |
| `40100` | 401 | 未登录 / 密钥无效或已撤销 / 密钥过期（过期文案会提示重新生成） |
| `40110` | 401 | 会话闲置超 24 小时 |
| `40111` | 401 | 会话已撤销 / 改密后旧 token 失效 |
| `40300` | 403 | 无权限（只读密钥写操作、外部密钥访问管理接口等） |
| `40400` | 404 | 资源不存在 |
| `40900` | 409 | 冲突 |
| `50000` | 500 | 服务端错误 |

限流（按客户端 IP）：

- 业务接口：600 次/分钟。
- 登录 / 刷新 / 设备登录 / 注册：30 次/5 分钟。
- 登录失败 5 次锁定 15 分钟（按「账号 + IP」）。
- 错误上报：30 次/5 分钟。

## 7. 安全建议

- 分享码 + 密钥 = 账本的完整读写权限。密钥只保存在自己的机器（`~/.keeprich/config` 已是 600 权限），不要提交到 git、不要贴进聊天记录或截图。
- 展示类 / 只读工具一律用 `scope=read` 的密钥；需要记账再单独建 `write` 密钥。
- 给不同工具建不同名字的密钥，方便在 `token list` 里看 `lastUsedAt` 判断是否泄露；不用了立即 `token revoke`。
- 不要用 `X-Finance-UID` 对接第三方服务：uid 是自增数字，知道就能冒充。
- 通过 HTTP 代理抓包、公共 Wi-Fi 等场景请注意链路安全，服务端已强制 HTTPS。
