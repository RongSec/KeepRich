# KeepRich（永远富裕）· 交接手册

> 交接时间：**2026-12-26**（2026-12-27 更新：生产迁至自建服务器 `http://121.36.201.122:28080`） ｜ 项目根目录：`/Users/rongsec/Developer/finance`
> 当前版本：**v1.2.3**（`1.2.3+87`，2027-01-02 发版；消费额度跨月结转修正：月末把消费桶余额与消费负债桶合并后对半分，消费额度明细展示累计消费欠债 / 本月已结转 / 当前桶负债，自建服务器 `http://121.36.201.122:28080` 为生产）
> 仓库：`https://github.com/RongSec/KeepRich`（**PUBLIC**，默认分支 `main`）
> 凭证：**真实值不在本文件** → 见本机 `docs/CREDENTIALS.local.md`（不入库）；清单与说明见 `docs/CREDENTIALS.md`
> 历史交接（v0.5.0 时期）：`docs/archive/HANDOVER-2026-11-09.md`

---

## 0. 一页速览

| 项 | 值 |
| --- | --- |
| 产品 | 个人 / 家庭双空间记账 + 财务规划（四桶模型、大件计划、贷款、投资、未来财务） |
| 技术栈 | Flutter（App + 管理后台）+ Go 1.26（Gin + GORM）+ 云服务 PostgREST 数据库 |
| 生产地址 | **2026-12-27 起**：自建服务器 `http://121.36.201.122:28080`（SQLite + systemd，部署在 `/opt/keeprich`，无 sharecode）；旧云端 `https://keeprich-finance.app.workbuddy.host` 已停写保留作回滚（见凭证 §0） |
| 主应用 Web | `https://keeprich-finance.app.workbuddy.host/?sharecode=<sharecode>` |
| 管理后台 | `https://keeprich-finance.app.workbuddy.host/admin/?sharecode=<sharecode>` |
| 云应用 / 云服务 | appId `wbapp_y6guj7h419fuquBPApQZYO`（永远富裕）；resourceId `wbcs_gsP5OQ5xmwRlYSO5Fyh2DB` |
| 数据持久化 | 云服务数据库表 `finance_snapshot(id=1)` 为**唯一事实源**（服务端 SQLite 只是运行期副本） |
| 部署方式 | `bash cloud/sync.sh` 产出 `cloud/finance-server` → WorkBuddy 发布能力部署（**用预编译二进制启动**，参数见 §5.4） |
| 分发方式 | GitHub Releases（APK，正式签名）+ 云服务端 `/api/app/download` 兜底；Web 主动刷新 |
| App 形态 | Android（Flutter，主）+ Web；包名 `com.yourname.family_finance_app` |
| 本机工具链 | Flutter 3.50.1（CI 固定 3.47.8）、Dart 3.14、Go 1.27.5（CI 1.26.x）、JDK 17（必须，`scripts/ensure_jdk17.sh`）、Docker、gh CLI（`RongSec`） |
| 当前活跃账号 | `admin`（管理员）、`niki0246`、`vtest`；活跃家庭「贝之家」（家庭码以 `/api/family` 为准） |
| 当前数据量 | 20 张表 / 362 笔记账 / 11 个用户（含软删）/ 20 条大件计划 / 182 条通知（快照 `updated_at` 2026-12-26T13:40:07+08:00） |

---

## 1. 系统架构

### 1.1 组件

| 目录 | 技术 | 职责 |
| --- | --- | --- |
| `app/` | Flutter 3.47.8（Android + Web） | 主应用。**本地优先**：`LocalLedger` + `ApiCache` + `OfflineQueue`，断网可看可记，联网静默补发；uid 身份（`X-Finance-UID`） |
| `admin/` | Flutter Web | 管理后台（用户 / 家庭 / 审计 / 错误 / 邀请码 / 版本 / 备份 / 云同步运维），`--base-href=/admin/` |
| `backend/` | Go 1.26 + Gin + GORM | 业务 API（`/api/**`）、会话/邀请码/设备、云快照同步 `internal/cloudsync`、月末自动补存 `internal/services/month_end.go`、备份 `internal/backup`；本地 MySQL，云端 SQLite（`-tags sqlite` 等价） |
| `cloud/` | 部署脚本 + 部署目录 | `cloud/sync.sh` 生成 `cloud/finance-server`（Linux 双架构二进制 + Web + admin + APK + sidecar）；`cloud/secrets/` 放不进库的云密钥 |
| `deploy/` + `docker-compose.yml` | MySQL 8 + Nginx + 后端/前端容器 | 自有服务器一键部署方案（`docs/MIGRATION.md` 场景 C） |
| `.github/workflows/` | Actions | `ci.yml`（构建/分析）、`release.yml`（tag → APK + Release）、`images.yml`（tag/手动 → GHCR 镜像）、`deploy.yml`（遗留手动 SSH 部署，未配 Secrets） |
| `scripts/` | bash/python | 见 §2.2 |
| `docs/` | Markdown | 见 `docs/README.md` |

### 1.2 数据流

```
┌──────────── App（Android / Web）────────────┐
│ LocalLedger（服务端快照 + 离线队列叠加）      │
│ ApiCache（GET 内存快照，本地优先）            │
│ OfflineQueue（断网写入，启动/回前台/20s 补发） │
│ 身份：X-Finance-UID（uid 即身份）             │
└───────────────┬─────────────────────────────┘
                │ HTTPS（云端必带 sharecode）
                ▼
┌──────── Go 后端（cloud/finance-server 或 docker）┐
│ Gin 路由 /api/**                                  │
│ 鉴权顺序：X-Finance-Key(API Key) → X-Finance-UID  │
│           → X-Finance-Token / Authorization(JWT)  │
│ 运行期库：SQLite（云）/ MySQL（本地·自建）          │
│ cloudsync：启动拉取 → 写后 1.5s 防抖推送 →        │
│             SIGTERM 前 flush                       │
└───────────────┬──────────────────────────────────┘
                │ GET/POST/PATCH + x-wb-webapp-access-key（不带 Origin）
                ▼
┌──────── WorkBuddy 云服务（数据库 PostgREST）──────┐
│ finance_snapshot(id=1)  payload=整库 JSON 快照     │
│ 20 张业务表（audit_logs / error_reports 不入快照）  │
│ 另有 api_tokens / auth_sessions 等状态表（新增）    │
└────────────────────────────────────────────────────┘
```

关键事实：

- **云数据库 `finance_snapshot(id=1)` 是唯一事实源**。Go 服务端每次启动先拉快照覆盖本地 SQLite；之后所有写操作经防抖推送回快照；沙箱重启/重部署后靠快照自动恢复。
- 服务端 `cloudsync` 走裸 HTTP（`backend/internal/cloudsync/client.go`）：只发 `x-wb-webapp-access-key`，**不发 Origin/Referer**（Origin 不匹配会 403）；不支持 DELETE（网关 401）；PATCH 返回 204；`updated_at` 由客户端写入。
- App 本地优先：`ApiClient.onRequest` GET 命中缓存直接返回 + 后台刷新；写操作本地乐观 + 入 `OfflineQueue`，启动/回前台/每 20s `syncPending()` 补发；`BucketStore` 存桶余额快照，`Wallet` 相关页面即时可读。
- WebSocket：`/api/ws?uid=<uid>`（浏览器无法带自定义头），云端网关不支持 WS 升级时会静默降级轮询。

### 1.3 鉴权与权限模型

| 方式 | 头 / 参数 | 适用 | 权限 |
| --- | --- | --- | --- |
| 外部访问密钥（API Key，2026-12-26 新增） | `X-Finance-Key: kr_…`（或 `X-API-Key` / `Authorization: Bearer kr_…`） | 脚本、第三方工具 | `scope=read` 只读；`scope=write` 可写业务接口；**永不授予管理员权限**；不能管理密钥 |
| uid 身份 | `X-Finance-UID: <uid>` | App（本地优先）、本机调试 | 等同于该用户（含管理员→可访问 `/api/admin/*` 旧路径？管理员组仍按 DB role 判定，请勿泄露 uid） |
| 登录会话 | `X-Finance-Token: <accessToken>`（云端网关会覆盖 `Authorization`，故自定义头优先） | Web、管理后台、登录流程 | 按 JWT claims（uid/role/sid），受会话撤销/闲置/改密影响 |

- 令牌管理接口：`GET/POST /api/tokens`、`DELETE /api/tokens/:id`（只能用 uid/JWT 身份调用；密钥不能管理密钥）。
- 公开接口：`/healthz`、`/api/auth/{login,refresh,device-login,register}`（限流 30/5min/IP）、`/api/app/{version,download,web-version}`、`/api/errors`。
- 业务接口 600 次/分钟/IP 限流；管理员组 `/api/admin/*` 需 `role=admin` + 登录会话（API Key 被强制按普通用户）。

### 1.4 数据表（快照内）

`users`、`families`、`family_members`、`family_join_requests`、`transactions`、`financial_plans`、`purchase_plans`、`investment_records`、`notifications`、`delete_family_requests`、`delete_family_votes`、`audit_logs`*、`error_reports`*、`housing_fund_loans`、`commercial_loans`、`borrowed_moneys`、`future_benefits`、`app_versions`、`auth_sessions`、`device_credentials`、`invite_codes`、`invite_code_usages`、`api_tokens`（* `audit_logs` / `error_reports` 不入云快照；`api_tokens` 创建第一个 API Key 后才会出现在快照里）。

> `auth_sessions`/`device_credentials`/`invite_codes`/`invite_code_usages`/`api_tokens` 都已进快照，但 `backup.IsBusinessTable()` 显式排除它们（否则「空库只有会话」会误判成有业务数据，拒绝拉云端快照）。

---

## 2. 目录结构速查

```
finance/
├── README.md                  项目简介 + 快速开始（Docker 一键 / 本地开发）
├── docker-compose.yml         自建部署：mysql + backend + admin-web + nginx
├── .env.example / .env        Compose 环境变量（.env 不入库）
├── pack.sh                    打自建部署包（/tmp/family-finance.tar.gz）
├── app/                       Flutter 主应用（Android + Web）
│   ├── pubspec.yaml           version: 1.1.0+83
│   ├── lib/config.dart        服务端地址优先级 / sharecode / appVersion / ws
│   ├── lib/design.dart        Quiet Luxury 设计令牌与通用组件
│   ├── lib/services/          api / api_cache / local_ledger / offline_queue / bucket_store / auth / notify / device_auth...
│   ├── lib/pages/             总览 / 记账 / 规划 / 家庭 / 设置 / 登录 / 未来财务 / 安全...
│   ├── android/app/upload-keystore.jks + android/key.properties  （不入库，正式签名）
│   └── test/                  14 个测试文件（53 项用例）
├── admin/                     Flutter 管理后台（lib/config.dart 走同源 /api）
├── backend/
│   ├── main.go                启动：配置→DB→迁移→SeedAdmin→月末补存→cloudsync→路由→静态→优雅退出
│   ├── config/config.yaml     本地/云端共用配置（云端由 sync.sh 剥离 database 段；JWT 仍为 dev 值）
│   ├── config/config.go       环境变量绑定（APP_*/PORT/DB_*/JWT_*/AUTH_*/CLOUD_SYNC_*...）
│   ├── internal/
│   │   ├── routes/routes.go   全量路由与中间件
│   │   ├── middleware/        auth（API Key/uid/JWT）、audit、cors、ratelimit、security
│   │   ├── handlers/          auth、token（API Key 管理）、transaction、plan、purchase、investments、family、future、notification、admin、backup...
│   │   ├── services/          finance（总览公式）、month_end（月末自动补存）、notification
│   │   ├── cloudsync/         云快照同步（client/manager/middleware/state）
│   │   ├── backup/            快照导出导入（表清单、IsBusinessTable、userExportRow）
│   │   ├── auth/              会话/设备凭据/邀请码/API Token 领域服务
│   │   ├── database/          sqlite（云）/ mysql（本地·自建）、migrate、seed
│   │   ├── models/            全部模型（含 apitoken.go）
│   │   └── utils/             响应、错误码、JWT、密码、金额、校验
│   ├── internal/version/version.go   App 版本号 1.1.0
│   └── go.mod / go.sum / Dockerfile / Makefile
├── admin/                     管理后台（Flutter Web）
├── cloud/
│   ├── sync.sh                生成云端部署目录（Linux 双架构二进制、web、admin、apk、sidecar、校验 SYNC_OK）
│   ├── set_go.py              sync.sh 辅助：降 go 指令
│   ├── secrets/               不入库：cloudsync.local.yaml（publishableKey/sharecode）+ 模板
│   └── finance-server/        部署目录（源码镜像进 git；二进制/web/admin/apk 不入库）
├── deploy/                    自建 nginx 配置、mysql init、deploy.sh 说明
├── docs/                      全部文档（索引见 docs/README.md；archive/ 存历史）
├── scripts/
│   ├── dev_local.sh           本地联调：Docker MySQL + 后端 28080 + 打印局域网 IP
│   ├── ensure_jdk17.sh        强制 JDK 17（JDK8/11 会报 --enable-native-access 失败）
│   ├── build_web.sh           Flutter Web 构建（可 --deploy 到 deploy/nginx/html/app）
│   ├── verify_deploy.sh       云端发布核验 8 项
│   ├── invite-codes.sh        管理员邀请码 CLI（gen/list/revoke）
│   ├── keeprich-api.sh        外部调用业务 API 的 CLI（login/token/overview/tx/...）
│   ├── cloud-db.sh            云数据库只读直连 CLI（ping/summary/tables/export/raw）
│   └── prune_builds.sh        构建产物清理（留最近 3 版）
├── .github/workflows/         ci.yml / release.yml / images.yml / deploy.yml(遗留)
├── .github/docker/            GHCR 镜像 Dockerfile（backend / web）
├── .workbuddy/                本机助手配置（不入库）：applications.yaml、memory/（开发日志）
├── .wbapp_y6guj7h419fuquBPApQZYO.genie   云应用绑定标记（入库）
└── docs/backups/              历史备份包（不入库）
```

---

## 3. 环境与工具链

| 工具 | CI / 云端基准 | 本机当前 | 说明 |
| --- | --- | --- | --- |
| Flutter | 3.47.8（Actions 固定） | 3.50.1（Dart 3.14） | 版本差异见 §10 待办；本地构建/测试已验证可用 |
| Go | 1.26.x（Actions）/ go.mod `go 1.26.0` | 1.27.5 | 云端沙箱自带 Go 1.22 → 不现场编译，直接用 `sync.sh` 产出的预编译二进制 |
| JDK | 17（temurin） | 17.0.11 + 11 + 8（默认可能是 8/11） | **必须 JDK 17**：Gradle 参数 `--enable-native-access` 在 JDK 8/11 直接报错。跑任何构建前 `source scripts/ensure_jdk17.sh` |
| Docker | — | 已装（MySQL 容器 `finance-mysql`） | 本地联调与自建都需要 |
| Python 3 | — | 3.13 | 脚本解析 JSON 用 |
| gh CLI | — | 已登录 `RongSec` | 发布 Release/查 Actions |
| Android SDK | — | 本机可构建 APK | `flutter build apk --release --split-per-abi --no-pub` |

**踩坑速记**：`flutter pub get` 在部分网络下会失败（`Resolving dependencies... Failed to update packages`）。依赖没变时一律加 `--no-pub`；`cloud/sync.sh` 里 admin 的 `flutter build web` 如遇同样问题，临时加 `--no-pub`（本机已用此方式成功构建）。

---

## 4. 本地开发与测试

```bash
# ① 一键本地联调（Docker MySQL + 后端 28080；默认管理员 admin / admin123456）
./scripts/dev_local.sh

# ② 后端（手动）
cd backend
go build ./...
go test ./...
APP_PORT=28080 DB_HOST=127.0.0.1 DB_PORT=33060 go run .

# ③ App（模拟器默认连 10.0.2.2:28080；真机在「设置→服务端地址」填电脑局域网 IP 或云端地址）
cd app
flutter pub get
flutter test
flutter analyze --no-pub            # CI 用 --no-fatal-infos
flutter run -d emulator-5554
flutter build apk --release --split-per-abi --no-pub
flutter build web --release --no-pub

# ④ 管理后台
cd admin
flutter build web --release --base-href=/admin/ --no-pub

# ⑤ 云端部署目录（必须输出 SYNC_OK）
bash cloud/sync.sh

# ⑥ 云端发布后核验（8 项，必须全 PASS）
bash scripts/verify_deploy.sh
```

本地地址生效优先级（`app/lib/config.dart`）：App 内手动填写 > 构建注入 `--dart-define=API_BASE_URL=` > 平台默认（Android 模拟器 `10.0.2.2:28080`，Web/iOS/桌面 `127.0.0.1:28080`）。Web 默认同源 `/api`。

测试基线（2026-12-26）：`go test ./...` 全绿（handlers/backup/auth/cloudsync/services 等包）；Flutter `test/` 14 个文件（53 项）全绿；`flutter analyze` 0 警告。新增能力对应测试：`backend/internal/handlers/token_test.go`（API Key）。

---

> **2026-12-27 起生产已切到自建服务器**：App 服务端地址填 `http://121.36.201.122:28080`；云端 2026-12-27 00:14:33 快照已全量迁入并 21/21 表核对一致；旧云托管保留停写作回滚。连接与运维细节见 `CREDENTIALS.local.md` §0。

## 5. 云端生产环境（旧 · 已停写）

### 5.1 地址与云资源

| 项 | 值 |
| --- | --- |
| 基础地址 | `https://keeprich-finance.app.workbuddy.host` |
| 主应用 Web | `https://keeprich-finance.app.workbuddy.host/?sharecode=<SHARECODE>` |
| 管理后台 | `https://keeprich-finance.app.workbuddy.host/admin/?sharecode=<SHARECODE>` |
| 健康检查 | `https://keeprich-finance.app.workbuddy.host/healthz` |
| 业务 API 文档 | `docs/API_EXTERNAL.md`（含 sharecode 用法、API Key、接口清单） |
| 云服务直连文档 | `docs/CLOUD_SERVICE.md`（数据库 REST、SDK、只读脚本） |
| 云应用 appId / 名称 | `wbapp_y6guj7h419fuquBPApQZYO` / 永远富裕 |
| 云服务 resourceId | `wbcs_gsP5OQ5xmwRlYSO5Fyh2DB` |
| 云数据库表 | `finance_snapshot`（`id=1`，`payload`，`updated_at`；998/999 为历史测试行） |
| sharecode / publishableKey | 见 `CREDENTIALS.local.md` §1 与 `cloud/secrets/cloudsync.local.yaml` |
| 云服务管理面板 | WorkBuddy 客户端 →「设置 → 数据管理 → 应用 → 永远富裕」 |

### 5.2 云端数据现状（2026-12-26 快照）

- 快照 `updated_at=2026-12-26T13:40:07+08:00`，`appVersion=1.1.0`，20 张表：362 笔记账、11 个用户（3 个活跃：admin / niki0246 / vtest；其余软删）、5 个家庭（活跃 1 个「贝之家」）、20 条大件计划、18 笔公积金贷、5 笔借款、4 笔商贷、9 条未来收益、8 条投资记录、182 条通知、5 个邀请码（均已过期）。
- `app_versions`：id=1，android 1.1.0 / build 83 / published / gray 100。
- 查看/导出：`bash scripts/cloud-db.sh summary`、`bash scripts/cloud-db.sh export ./snap.json`（只读）。

### 5.3 云服务与云数据库接口要点

- 数据面：`https://keeprich-finance.app.workbuddy.host/.cloud/database/rest/finance_snapshot`；
  头：`x-wb-webapp-access-key: <publishableKey>` + `Accept: application/json`；**不要带 Origin/Referer**；`DELETE` 被网关拒（401）；`PATCH` 返回 204；`updated_at` 自己写；根路径（schema 列表）返回 403。
- 直连方式：curl / Python / 官方 JS SDK `@tencent-ai/workbuddy-cloud-sdk` / `scripts/cloud-db.sh`。详见 `docs/CLOUD_SERVICE.md`。
- ⚠️ 直接改写 `finance_snapshot` 会覆盖整库且被服务端下次推送覆盖；**只读推荐**，写业务数据走业务 API。

### 5.4 发布/重部署（关键参数）

发布工具：WorkBuddy 的 `workbuddy_sites_deploy`（appId 传 `wbapp_y6guj7h419fuquBPApQZYO`，目录 `cloud/finance-server`）。**本机成功参数**（2026-12-26 验证）：

```
directory  = /Users/rongsec/Developer/finance/cloud/finance-server
appId      = wbapp_y6guj7h419fuquBPApQZYO
appName    = 永远富裕
language   = go
installCmd = ""                       # 跳过现场 go build（沙箱 Go 1.22 与 go.mod 1.26 不匹配，且沙箱有旧残留文件）
port       = 3000                     # 平台探活端口
startCmd   = chmod +x ./finance-app-x64 && PORT=${PORT:-3000} APP_PORT=${PORT:-3000} exec ./finance-app-x64
```

- 为什么不用默认 Go 构建：沙箱只有 Go 1.22，`go.mod` 是 1.26 → 会尝试下载工具链超时；且沙箱目录会残留旧版本文件（如已删除的 `internal/utils/mfa.go`）。`sync.sh` 已经交叉编译 `finance-app-x64` / `finance-app-arm64`，直接跑二进制最稳。
- 不显式传 `PORT` 时，二进制按 `config.yaml` 的 8080 监听，而平台探活 3000 → 启动超时（`SITES_START_FAILED`）。startCmd 里必须带 `PORT=${PORT:-3000}`。
- 部署记录：`~/.workbuddy/cloudstudio-deploy-history/0c9fa12971144db2_*.json`；app 绑定：`.wbapp_<appId>.genie`、`.workbuddy/applications.yaml`。
- 部署后必须跑 `bash scripts/verify_deploy.sh`（8/8 PASS 才算成功；若第 6 项 sha256 `ref=` 为空，重新生成 `cloud/finance-server/apk/SHA256SUMS.txt`）。
- 沙箱重启/重部署不会丢数据：启动时 cloudsync 会从 `finance_snapshot(id=1)` 拉回全量；**不要清空云快照**。

### 5.5 管理后台与运维入口

- 管理后台：`/admin/?sharecode=<SHARECODE>`，用管理员账号登录（用户/家庭/审计/错误/邀请码/版本/备份/云同步 push-pull）。
- 邀请码：`bash scripts/invite-codes.sh`（需 `ADMIN_TOKEN`）或管理后台；新用户注册必须有邀请码，当前 5 个均已过期。
- 备份导出/恢复：`GET /api/admin/backup`、`POST /api/admin/backup/restore`（body `{"tables":..., "force":true}`，默认 merge 查插幂等；有 `exportedAt` 时间闸门，旧备份需 `force`）。
- 云端同步状态：`GET /api/sync/status`；手动 push/pull：管理后台或 `POST /api/admin/sync/{push,pull}`。

---

## 6. 凭证与密钥

**完整清单（含每个凭证的用途、存放位置、获取/轮换方式）→ `docs/CREDENTIALS.md`；真实值 → 本机 `docs/CREDENTIALS.local.md`（不入库）。**

必须记住的三条：

1. 仓库是 **PUBLIC**：任何密钥、口令、备份 JSON 都不能提交（`docs/CREDENTIALS.local.md`、`cloud/secrets/*`、`key.properties`、`*.jks`、`.env`、`docs/backups/*.json` 均已被 `.gitignore` 排除）。
2. Android 签名 keystore（`app/android/app/upload-keystore.jks`）与口令必须离线备份；丢失后无法覆盖升级。
3. 当前遗留的弱凭证：云端 JWT 仍是 `dev-access-secret`/`dev-refresh-secret`；管理员默认口令；`publishableKey` 等价于 `finance_snapshot` 全权读写（含口令哈希）。轮换建议见 `CREDENTIALS.md` §6。

---

## 7. 日常运维 Runbook

| 场景 | 做法 |
| --- | --- |
| 看服务是否存活 | `curl -s -o /dev/null -w '%{http_code}\n' https://keeprich-finance.app.workbuddy.host/healthz`（应 200） |
| 完整验收 | `bash scripts/verify_deploy.sh` |
| 导出最新全库备份 | 云库：`bash scripts/cloud-db.sh export ./snap-$(date +%F).json`；业务 API：`GET /api/admin/backup`（需 admin token） |
| 看数据规模 | `bash scripts/cloud-db.sh summary` |
| 恢复数据 | 管理后台或 `POST /api/admin/backup/restore`（`force=true` 跳过时间闸门）；恢复后服务端会推送回云快照 |
| 新增用户 | 管理后台生成邀请码 / `ADMIN_TOKEN=... bash scripts/invite-codes.sh gen -n 2 -u 1 -d 7` |
| 给外部工具开 API | `bash scripts/keeprich-api.sh login` → `token create "工具名" read\|write 90`；吊销 `token revoke <id>` |
| 云数据库只读分析 | `bash scripts/cloud-db.sh export` 后本地 `python3/jq` 拆 `payload.tables` |
| 改管理员密码 | App「设置 → 账号安全」或管理后台；改密会撤销该账号所有会话/设备凭据 |
| 清空/重建沙箱数据 | 不要清云快照；重部署后自动恢复。真要重来：管理后台 restore 备份包 |
| 回滚上一版 App | GitHub Release 上传旧版 APK 资产 + 登记 `app_versions` 旧版本/或加大 buildNumber 发新包（版本号只增不减） |

---

## 8. 发版与在线更新

完整流程见 **`docs/RELEASE.md`**（含铁律、灰度/强更、签名、Web 更新）。摘要：

1. 升 `app/pubspec.yaml` 版本号 `X.Y.Z+N`（`N` 必须 +1；`app/lib/config.dart` 默认值与 `backend/internal/version/version.go` 同步）。
2. 跑全量测试：`cd backend && go test ./...`；`cd app && flutter test && flutter analyze --no-pub`。
3. 构建：`flutter build apk --release --split-per-abi --no-pub`；`flutter build web --release --no-pub`；`cd admin && flutter build web --release --base-href=/admin/ --no-pub`；`bash cloud/sync.sh`（必须 `SYNC_OK`）。
4. 提交并打 tag：`git tag vX.Y.Z && git push origin main --tags` → `release.yml` 自动构建 + 建 GitHub Release；`images.yml` 推 GHCR。
5. 用 `cloud/finance-server/apk/` 的**同一次构建**覆盖 Release 资产（`gh release upload vX.Y.Z ... --clobber`），生成/保留 `SHA256SUMS.txt`。
6. 发布云端（参数见 §5.4）；登记 `app_versions`（管理后台或 API：platform/version/buildNumber/published/grayPercent/apkUrl/sha256）。
7. 验收：`bash scripts/verify_deploy.sh` 8/8 PASS；旧版本查更新应 `updateAvailable=true`，新版本应 `false`。
8. 注意：`v1.1.0`（1.1.0+83）之后的后端新增（API Key、文档/脚本）只部署了云端后端，**没有重新发 App 版本**；本地 `main` 领先 `origin/main`（API Key、云端镜像、云服务直连、本交接/迁移文档等提交均未推送，`origin/main` 仍停在 `v1.1.0` 的 `c280f10`）。

---

## 9. 关键坑与注意事项（都真实踩过）

| # | 坑 | 规避 / 事实 |
| --- | --- | --- |
| 1 | 云托管网关要求每个请求带 sharecode（`?sharecode=` 或 `X-Share-Code`），缺了返回 403 HTML | App 用 `AppConfig.withShareCode` 自动补；外部调用见 `API_EXTERNAL.md`；网关转发前会**吃掉** sharecode，后端读不到，配置里需另存（`app.shareCode`） |
| 2 | 云网关会替换 `Authorization` 头 | 客户端/脚本用 `X-Finance-Token`（JWT）或 `X-Finance-Key`（API Key）；CORS 已允许这些头 |
| 3 | 云数据库 `finance_snapshot` 是唯一事实源 | 直接 PATCH 会覆盖整库；服务端启动拉取、写后推送、退出 flush；不要清空，不要手改 |
| 4 | 云数据库接口约束 | 只发 `x-wb-webapp-access-key`；**不发 Origin/Referer**；`DELETE` 被拒；PATCH 204；`updated_at` 自己写；schema 根 403 |
| 5 | 沙箱 Go 1.22 + go.mod 1.26 | 不现场 `go build`；用 `sync.sh` 预编译二进制 + `installCmd=""` + 自定义 `startCmd`（见 §5.4） |
| 6 | 平台探活 3000，但二进制默认 8080 | startCmd 里显式 `PORT=${PORT:-3000} APP_PORT=${PORT:-3000}` |
| 7 | 沙箱目录会残留旧文件（如已删除的 `mfa.go`） | 预编译二进制启动可绕开；若必须现场 build，需在 `sync.sh` 里清理目录或用干净沙箱 |
| 8 | 本机 `cloud/sync.sh` 复制敏感文件被沙箱拦截 | 临时方案：配置用 `/tmp/kr-config/cloud-config.yaml`，源码用 `git archive HEAD backend \| tar -x`；正常机器直接跑 sync.sh 即可 |
| 9 | `flutter pub get` 网络失败卡住构建 | 依赖未变时统一加 `--no-pub`（APK/Web/admin 都是） |
| 10 | 自定义 `startCmd` 传了 `PORT` 也未生效过？ | 已用 `PORT=${PORT:-3000}` 修好；不带则 `SITES_START_FAILED`（port 3000 NOT listening） |
| 11 | 重部署 / 沙箱重启 | 运行期 SQLite 重置，靠云快照恢复；发布前先导出备份、发布后核对 `verify_deploy.sh` |
| 12 | 第 6 项 sha256 校验 `ref=` 为空 | `cloud/sync.sh` 不生成 `SHA256SUMS.txt`，部署后需按 `apk/` 重新生成（`shasum -a 256 app-*.apk > SHA256SUMS.txt`） |
| 13 | 目录→appId 绑定在本机 | `~/.workbuddy/cloudstudio-deploy-history/*.json`；换账号需清理旧记录并显式传新 appId，否则 `SITES_ACCOUNT_MISMATCH` |
| 14 | 云服务激活 `applicationMode=create` 需 `domainPrefix`；同名应用会冲突 | 新账号建应用时改名/换前缀；`reuse` 不弹确认、不重复计费 |
| 15 | API Key 权限边界 | `read` 只读；`write` 不能进 `/api/admin/*`；不能用密钥管理密钥；吊销立即生效；最多 20 个/人 |
| 16 | JDK 版本 | 必须 JDK 17（`scripts/ensure_jdk17.sh`）；JDK 8/11 报 `Unrecognized option: --enable-native-access=ALL-UNNAMED` |
| 17 | `sync.sh` 的 go 指令 | `sync.sh` 先降到 go 1.22，再 `go get` 会升回 1.26.0；云端用预编译二进制所以不影响运行 |
| 18 | WebSocket | 云网关不支持 WS 升级 → App 静默降级轮询，不是故障 |
| 19 | 本地 uid 身份 | App 登录后是 `X-Finance-UID`；`/api/auth/*` 会话仅 Web/管理后台用；改密会撤销会话和设备凭据 |
| 20 | 旧 `docs/HANDOVER.md` | 已归档到 `docs/archive/HANDOVER-2026-11-09.md`（内容为 v0.5.0 时期，且含旧演示口令，仅作历史参考） |

---

## 10. 当前状态与待办

**已完成（v1.1.0 及之后）**

- v1.1.0 正式发版并推送：GitHub Release、GHCR 三镜像、云端部署、`app_versions` 登记、verify 8/8。
- 本地优先架构（LocalLedger / ApiCache / OfflineQueue / BucketStore）、uid 身份直连、月末自动补存、待支配当月口径（继承）、大件按储蓄桶 2 倍口径、投资汇算修复、存钱「xx补齐」、UI 全面重构（apple-design 审查）、移除 MFA/终身绑定/已登录设备。
- 2026-12-26 新增：外部访问密钥（API Key）后端 + 云端部署；`docs/API_EXTERNAL.md` + `scripts/keeprich-api.sh`；`docs/CLOUD_SERVICE.md` + `scripts/cloud-db.sh`；云服务管理文档与本交接/迁移文档。

**待办 / 风险（优先级从高到低）**

1. **轮换云端 JWT 密钥**（当前 `dev-access-secret`/`dev-refresh-secret`）与 `admin` 默认口令（如未改）。
2. **推送本地提交到 GitHub**（API Key `0ee3a7f`、云端镜像 `ac59391`、云服务文档 `d42392f`、交接/迁移文档 `f2d4ae9` 及后续修复提交，均未推送）——当前 `origin/main` 仍停在 `v1.1.0`。
3. 若要 App 内可视化管理 API Key：在设置页加「外部访问」入口（本次未改 App，避免无谓发版）；需要时再做并升版本发版。
4. 清理 GitHub Variable `API_BASE_URL`（旧 IP `103.236.92.33:28080` 已不可达）与遗留 `deploy.yml`（或补齐其 Secrets）。
5. 云服务 `publishableKey` 泄露风险：只放 sidecar；若已外泄，在云服务控制台重置并更新 `cloud/secrets/cloudsync.local.yaml`。
6. 工具链对齐：CI 固定 Flutter 3.47.8 / Go 1.26.x，本机为 Flutter 3.50.1 / Go 1.27.5；发版前建议用 CI 版本或至少确认 CI 通过。
7. `api_tokens` 表尚未出现在云快照（还没创建过任何 API Key）；创建第一个 Key 后 cloudsync 会自动把表纳入快照。
8. 测试覆盖：Go 新增 `token_test.go`；App 端未为 API Key/云服务文档加测试（无 App 代码改动）。
9. 日常备份：`docs/backups/` 里只有 2026-11-08/09 的旧备份；建议定期用 `cloud-db.sh export` 留存（不要入库）。

---

## 11. 交接检查清单

**交出前**

- [ ] `git status` 干净或明确列出未推送提交；`git push origin main`（如允许）
- [ ] 生成一份新的云快照备份：`bash scripts/cloud-db.sh export ~/keeprich-backup-$(date +%F).json`
- [ ] 确认 `docs/CREDENTIALS.local.md`、`cloud/secrets/cloudsync.local.yaml`、`app/android/key.properties`、`upload-keystore.jks`、`docs/backups/` 已做离线加密备份
- [ ] 把上述文件通过安全通道交给接手人（不进 git）
- [ ] `bash scripts/verify_deploy.sh` 运行确认 8/8 PASS
- [ ] 确认 WorkBuddy 账号/应用归属：云应用绑定在 `RongSec` 的 WorkBuddy 账号下；换账号后按 `MIGRATION.md` §3 重建

**接手后第一天**

- [ ] 读 `README.md` → 本文件 → `CREDENTIALS.md` → 拿到 `CREDENTIALS.local.md`
- [ ] `curl -s https://keeprich-finance.app.workbuddy.host/healthz`（200）
- [ ] `bash scripts/cloud-db.sh summary`（能读到 20 张表）
- [ ] `bash scripts/keeprich-api.sh login` → `token list`（验证能自己生成/查看外部 API Key）
- [ ] 本地起一次：`./scripts/dev_local.sh`；`cd app && flutter test`（53 项通过）
- [ ] 登录管理后台确认管理员账号可用（如仍默认口令，立刻改密）
- [ ] 确认 `gh auth status`、`docker info`、`flutter --version`、`java -version`=17

---

## 12. 文档索引

见 `docs/README.md`。核心：`MIGRATION.md`（迁移）、`CREDENTIALS.md`（凭证清单）、`API_EXTERNAL.md`（业务 API）、`CLOUD_SERVICE.md`（云服务直连）、`RELEASE.md`（发版）、`ESTIMATION_ALGORITHMS.md`（算法）、`archive/`（历史交接与审计）、`design/`、`prd/`。
