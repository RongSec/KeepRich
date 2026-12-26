# KeepRich（永远富裕）· 迁移手册

> 适用版本：v1.1.0（`1.1.0+83`）及之后 ｜ 更新时间：2026-12-26
> 配套文档：`docs/HANDOVER.md`（项目现状）、`docs/CREDENTIALS.md`（凭证清单）、`docs/CREDENTIALS.local.md`（真实值，不入库）
> 仓库：`https://github.com/RongSec/KeepRich`（PUBLIC）

迁移分四种场景，先对号入座：

| 场景 | 你要做什么 | 看哪节 |
| --- | --- | --- |
| **A** | 换一台开发机继续开发/发版 | §2 |
| **B** | 换 WorkBuddy 账号，或重建云应用 / 云服务 | §3 |
| **C** | 把后端迁到自己的服务器（VPS / 家里主机），脱离 WorkBuddy 云托管 | §4 |
| **D** | 只搬数据（备份、恢复、换库） | §5 |

---

## 1. 资产清单：迁移前必须清点

| # | 资产 | 本地位置 / 标识 | 是否入库 | 丢了会怎样 | 带走方式 |
| --- | --- | --- | --- | --- | --- |
| 1 | 源码与历史 | `https://github.com/RongSec/KeepRich`（`main`） | ✅ | — | `git clone`（注意本地 `main` 领先 `origin/main`，先 `git push` 或 `git bundle`） |
| 2 | **Android 签名 keystore + 口令** | `app/android/app/upload-keystore.jks`、`app/android/key.properties` | ❌ | 新包签名不同，**已装用户无法覆盖升级**，必须卸载重装（本地数据丢） | 加密备份 + 安全通道；口令见 `CREDENTIALS.local.md` §3 |
| 3 | **云服务 sidecar** | `cloud/secrets/cloudsync.local.yaml`（publishableKey + sharecode + endpoint） | ❌ | 云端数据无法读写（服务端启动拉不到快照） | 加密备份 + 安全通道 |
| 4 | **凭证真实值文件** | `docs/CREDENTIALS.local.md`（本次新建） | ❌ | 接手人拿不到口令/密钥/指纹 | 加密备份 + 安全通道 |
| 5 | **数据备份** | `docs/backups/*.json`（历史）；最新用 `bash scripts/cloud-db.sh export <file>` 现导 | ❌ | 沙箱重部署/误操作后无可恢复的整库数据 | 现导一份 + 加密备份 |
| 6 | 云应用 / 云服务身份 | appId `wbapp_y6guj7h419fuquBPApQZYO`、resourceId `wbcs_gsP5OQ5xmwRlYSO5Fyh2DB`、sharecode | 部分（文档） | 新账号无权访问旧资源 | `docs/CREDENTIALS.local.md` + 本手册 §3 |
| 7 | GitHub Secrets | `KEYSTORE_BASE64` / `KEYSTORE_PASSWORD` / `KEY_ALIAS` / `KEY_PASSWORD` | 平台 | CI 打 debug 签名包，在线更新链路失效 | 换仓库/换账号后按 §3.6 重配 |
| 8 | 本地开发配置 | `.env`、`backend/config/config.yaml`（仓库内有 dev 值）、`~/.keeprich/config` | ❌（.env）/ ✅（config.yaml 模板值） | 本地起不来/连不上 MySQL | 可选；按 `README.md` 重新生成即可 |
| 9 | 构建与部署产物 | `cloud/finance-server/`（Linux 二进制、web、admin、apk）、`app/build/`、`admin/build/` | ❌（`.gitignore`） | 需要重新构建（`bash cloud/sync.sh`） | 不必带走，重新生成 |
| 10 | 本机部署记录 / 应用绑定 | `~/.workbuddy/cloudstudio-deploy-history/*.json`、`.workbuddy/applications.yaml`、`.wbapp_<appId>.genie` | 否 / 否 / 是 | 继续用 WorkBuddy 发布时找不到应用绑定 | 场景 B 详述 |
| 11 | WorkBuddy 账号 | 当前云应用/云服务绑定在 `RongSec` 的 WorkBuddy 账号下 | 平台 | 换账号后旧应用失效 | 见 §3 |
| 12 | 外部 API 凭证（运行期生成） | `~/.keeprich/config`（`KR_UID` / `KR_KEY`） | ❌ | 需重新 `login` + `token create` | 可不带走，新机器重新生成 |

> **不要**把 2/3/4/5 里的任何文件提交进 git（仓库是 PUBLIC）。交接时用加密压缩包（如 `openssl enc`/7z 加密）或密码管理器传递。

---

## 2. 场景 A：换一台开发机

### 2.1 环境准备

| 工具 | 版本 | 说明 |
| --- | --- | --- |
| Git | 任意较新 | `git clone https://github.com/RongSec/KeepRich.git` |
| Go | 1.26+（CI 1.26.x） | `go test ./...`、`go build` |
| Flutter | **3.47.8**（与 CI 一致；本机曾用 3.50.1 也可构建） | 含 Dart；`flutter --version` 确认 |
| JDK | **17**（必需） | `scripts/ensure_jdk17.sh` 会自动切；JDK 8/11 报 `Unrecognized option: --enable-native-access` |
| Docker | Docker Desktop / Engine | 本地 MySQL、自建部署 |
| Python 3 | 3.9+ | `verify_deploy.sh`、`sync.sh`、各 CLI 依赖 |
| gh CLI | 任意 | `gh auth login`（账号 `RongSec`）才能发 Release/查 Actions |

### 2.2 步骤

```bash
# 1) 克隆仓库（若旧机器有未推送提交，先在旧机器 git push origin main）
git clone https://github.com/RongSec/KeepRich.git finance
cd finance

# 2) 拷入本地不入库文件（通过安全通道拿到后放到对应位置）
#    app/android/app/upload-keystore.jks      ← 正式签名 keystore
#    app/android/key.properties               ← 签名口令（别名 upload）
#    cloud/secrets/cloudsync.local.yaml       ← 云服务 publishableKey + sharecode
#    docs/CREDENTIALS.local.md                ← 全部凭证真实值
#    docs/backups/*.json                      ← 可选，历史备份
#    .env                                     ← 可选，本地 Compose 环境变量

# 3) 自检
cd backend && go test ./... && cd ..
cd app && flutter test && flutter analyze --no-pub && cd ..
# 退出码全 0 即环境可用

# 4) 本地起服务联调
./scripts/dev_local.sh        # Docker MySQL + 后端 28080（默认管理员 admin / 初始口令见 CREDENTIALS.local.md）
# 另开终端跑 App
cd app && flutter run -d emulator-5554   # 模拟器默认连 10.0.2.2:28080

# 5) 云端连通性（只读，不需要重新部署）
curl -sS https://keeprich-finance.app.workbuddy.host/healthz
bash scripts/cloud-db.sh ping
bash scripts/cloud-db.sh summary
bash scripts/verify_deploy.sh
```

### 2.3 继续发版 / 部署

- 发版全流程见 `docs/RELEASE.md`；云端部署参数见 `docs/HANDOVER.md` §5.4。
- 若新机器继续用 WorkBuddy 的云托管发布：把旧机器的 `~/.workbuddy/cloudstudio-deploy-history/*.json`（目录→appId 绑定记录）与 `.workbuddy/applications.yaml` 拷到新机器对应位置；否则发布会报 `SITES_ACCOUNT_MISMATCH`（见 §3.3）。
- 如果新机器上 `flutter pub get` 因网络失败：构建命令加 `--no-pub`；`cloud/sync.sh` 中 admin 的 `flutter build web` 同理（见 §8 坑 9）。
- `cloud/sync.sh` 在本机沙箱环境可能拦截敏感文件复制（见 §8 坑 8），正常开发机直接运行即可；如果卡在 `flutter build web` 的 pub 解析，临时加 `--no-pub`。

---

## 3. 场景 B：换 WorkBuddy 账号，或重建云应用 / 云服务

> 云服务的 `endpoint`、`publishableKey`、`resourceId`、`appId`、`sharecode` 都**绑定在 WorkBuddy 账号下的应用**上。
> 换账号 = 旧应用、旧云服务、旧域名全部不可用（`SITES_ACCOUNT_MISMATCH` / 无权访问），必须在**新账号**下重建并迁数据。
> 如果只是换 GitHub 账号，见 §3.6。

### 3.1 旧账号侧：先导出与备份（切换前必做）

```bash
# 1) 导出整库快照（只读直连；含全部表与用户口令哈希）
bash scripts/cloud-db.sh export ~/keeprich-snapshot-$(date +%F).json

# 2) 再导一份管理员备份（可读性更好，用于 /api/admin/backup/restore；需管理员登录态）
#    在管理后台「数据备份」导出，或：
curl -sS "https://keeprich-finance.app.workbuddy.host/api/admin/backup?sharecode=<旧SHARECODE>" \
  -H "X-Finance-Token: <管理员 accessToken>" > ~/keeprich-admin-backup-$(date +%F).json

# 3) 带走：keystore、key.properties、cloud/secrets/cloudsync.local.yaml、docs/CREDENTIALS.local.md、docs/backups/
#    以及本机 ~/.workbuddy/cloudstudio-deploy-history/*.json（用于核对旧 appId/沙箱记录）
```

### 3.2 新账号侧：新建应用与云服务

1. 用新 WorkBuddy 账号登录客户端，确认已登录正确账号。
2. 新建/激活云服务（`workbuddy_cloud_service`，`applicationMode=create`）：
   - `appName`：`永远富裕`（同一会话/账号下若重名会冲突，按提示换名或先清理旧应用）；
   - `domainPrefix`：`keeprich-finance`（若被占用平台会自动加后缀，**以工具返回的 endpoint/shareLink 为准**）；
   - `appType: "web"`；
   - 记下返回的 `publicConfig`：`endpoint`、`publishableKey`、`resourceId`（新值），以及 `applicationId`（新 appId）。
3. 发布应用（`workbuddy_sites_deploy`，`directory=cloud/finance-server`，`appId=<新appId>`）拿到新的 `shareLink`（含新 sharecode）。
4. 更新本机绑定文件（见 §3.3）。

### 3.3 更新目录绑定（换 appId 必做，否则 `SITES_ACCOUNT_MISMATCH`）

- 平台把「本地目录 → appId」记录在**本机** `~/.workbuddy/cloudstudio-deploy-history/*.json`（字段 `absolutePath` → `appId`），不在仓库里。
  做法：把该目录旧记录备份后移走（如 `mv ~/.workbuddy/cloudstudio-deploy-history ~/.workbuddy/cloudstudio-deploy-history.bak`），发布时**显式传 `appId=<新appId>`**。
- 仓库内 `.wbapp_<旧appId>.genie` 改名为 `.wbapp_<新appId>.genie`，内容里的 `appId: <新appId>`、`localDir: /path/to/cloud/finance-server` 同步更新（该文件入库）。
- `.workbuddy/applications.yaml`（本机、不入库）里的 `locator` 改为新 appId。
- 发布成功后回写 `docs/HANDOVER.md` / `docs/CREDENTIALS.local.md` 中的 appId、sharecode、域名。

### 3.4 更新配置与脚本

| 位置 | 要改什么 |
| --- | --- |
| `cloud/secrets/cloudsync.local.yaml` | `cloudSync.endpoint`（新域名 + `/.cloud/database/rest/finance_snapshot`）、`cloudSync.apiKey`（新 publishableKey）、`app.shareCode`（新 sharecode） |
| `scripts/verify_deploy.sh` | 默认 `BASE`、`SHARECODE`（或每次命令行传入） |
| `scripts/keeprich-api.sh` | 默认 `BASE`、`SC`（或环境变量 `KR_BASE` / `KR_SHARE_CODE`） |
| `scripts/cloud-db.sh` | 默认 `WBCS_BASE`（或环境变量） |
| `docs/API_EXTERNAL.md`、`docs/CLOUD_SERVICE.md`、`docs/HANDOVER.md` | 文中域名、sharecode、appId、resourceId、endpoint |
| `app/lib/config.dart` / 构建注入 | 默认只影响本地/Web 同源；`--dart-define=API_BASE_URL=` 可改构建默认地址（目前 release.yml 不注入，由用户在 App 内改地址/扫码） |
| `.github/workflows/*` | 一般无需改（`GITHUB_TOKEN` 自动）；若换 GitHub 账号/组织，GHCR 路径会变（见 §3.6） |

### 3.5 数据迁移到新云服务

新应用的 `finance_snapshot` 是空的：

1. 先用 §3.4 的配置执行 `bash cloud/sync.sh`（生成新部署目录），再按 `docs/HANDOVER.md` §5.4 的同一套参数（`language=go`、`installCmd=""`、`port=3000`、`startCmd` 用预编译二进制）发布到新 appId。
2. 新服务空库启动 → 自动 `SeedAdmin` 建默认管理员（`admin` / 初始口令见 `CREDENTIALS.local.md`）→ 能登录即成功。
3. 恢复数据：用旧账号导出的管理员备份（§3.1 step 2）调 `POST /api/admin/backup/restore?sharecode=<新SHARECODE>`，头 `X-Finance-Token: <新管理员 token>`，body 为 `{"tables": <备份 data.tables>, "force": true}`。
   - 恢复是 **merge（查插跳过已存在主键）**，幂等；`force=true` 跳过 `exportedAt` 时间闸门。
   - 完成后服务端会按防抖把整库推送到新的 `finance_snapshot(id=1)`；再用 `bash scripts/cloud-db.sh summary` 核对行数（应与旧快照一致：20 表 / 362 笔记账 / 11 用户）。
4. 校验：`bash scripts/verify_deploy.sh` 8/8 PASS；App 登录 admin 查看数据是否完整。

### 3.6 换 GitHub 账号 / 仓库转移

1. 在 GitHub 设置里 transfer 仓库到新账号/组织（或 fork），保持 `main` 与 tags。
2. 重配仓库 Secrets（`KEYSTORE_BASE64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD`）——值与 §1 相同；`gh secret set` 或 Settings 页面。
3. `images.yml` 推送的镜像地址会变成 `ghcr.io/<新owner>/family-finance-*`；若外部部署脚本/文档引用了旧镜像名，一并更新。
4. GitHub Release 资产属于仓库，transfer 后保留；`release.yml` 用 `GITHUB_TOKEN`，无需额外配置。
5. 本机 `gh auth login` 切到新账号；`git remote set-url origin <新仓库地址>`。
6. 若旧账号已不可用：从 `git clone` 出来的本地副本 `git push --mirror <新仓库>` 即可带走全部分支与 tags。

---

## 4. 场景 C：迁到自己的服务器（脱离 WorkBuddy 云托管）

两种方式：C1 用仓库自带 Docker Compose（推荐），C2 用二进制/镜像自由部署。共同前提：

- 云服务（WorkBuddy）只做「云数据库」持久化（当前实现）。自建后不再使用云服务：**不要**放 `cloud/secrets/cloudsync.local.yaml` 或 `cloud/finance-server/config/cloudsync.local.yaml`，或显式 `CLOUD_SYNC_ENABLED=false`，避免服务端把本地库覆盖成旧快照。
- 自建服务器**没有云托管网关**：不需要 sharecode；App 的「服务端地址」直接填 `http://IP:28080` 或 `https://你的域名`（不带 sharecode 也能连，App 会自动处理）。
- 数据迁移：先按 §3.1 或 §5 导出备份，再恢复（§5.2）。

### C1：Docker Compose 一键部署

**要求**：Linux 服务器 1C2G+（建议 2C4G），Docker + Docker Compose v2，开放端口（默认 28080 后端 API、18000 HTTP、18443 HTTPS）。

```bash
# 1) 取代码
git clone https://github.com/RongSec/KeepRich.git && cd KeepRich

# 2) 配置环境变量：必须改掉默认口令/密钥
cp .env.example .env
# 编辑 .env：至少改 DB_PASSWORD、MYSQL_ROOT_PASSWORD、JWT_ACCESS_SECRET、JWT_REFRESH_SECRET、ADMIN_PASSWORD
#   - 密钥生成：openssl rand -hex 32
#   - 注意：docker-compose.yml 会自动读取同目录 .env 做变量替换；没有 .env 时用默认弱值

# 3) 启动（首次会构建镜像，5~10 分钟）
docker compose up -d
docker compose ps
docker compose logs -f backend

# 4) 验证
curl -sS http://127.0.0.1:28080/healthz          # {"ok":true}
open http://<服务器IP>:18000/                     # 管理后台（Flutter Web，根路径）
# App Web（可选）：把 scripts/build_web.sh --deploy 的产物放到 deploy/nginx/html/app，nginx 已配置 /app/
```

- 端口：后端 `28080 → 容器 8080`；管理后台/nginx `18000 → 80`、`18443 → 443`；MySQL `33060 → 3306`（建议只监听内网/本机，`.env` 可改映射）。
- 数据库：MySQL 8 容器 `finance-mysql`，库 `family_finance`，用户/密码取自 `.env`（默认值见 `CREDENTIALS.local.md` §4）。首次启动自动建库、迁移、创建管理员（`ADMIN_USERNAME` / `ADMIN_PASSWORD`）。
- 加 HTTPS：在 `deploy/nginx/conf.d/default.conf` 里挂证书（`deploy/nginx/certs/`），或前面再套一层 Caddy/Cloudflare；Android 9+ 默认要求 HTTPS 才能明文放行，生产建议 HTTPS。
- App 端：设置 → 服务端地址 → 填 `https://你的域名`（或 `http://IP:28080`）；扫码连接则重新生成带新地址的二维码/直接手输。
- 关闭云同步（若误复制了 sidecar）：删掉 `backend/config/cloudsync.local.yaml` / 部署目录里的 `cloudsync.local.yaml`，或在 `.env` 加 `CLOUD_SYNC_ENABLED=false`（环境变量优先级最高）。

### C2：二进制 / GHCR 镜像自由部署

**镜像**（由 `images.yml` 构建）：

```bash
docker pull ghcr.io/rongsec/family-finance-backend:1.1.0
docker pull ghcr.io/rongsec/family-finance-app-web:1.1.0
docker pull ghcr.io/rongsec/family-finance-admin-web:1.1.0
# 私有包需先：echo <PAT> | docker login ghcr.io -u <GitHub用户名> --password-stdin
```

- `backend` 镜像：预编译二进制 `/app/server` + `/app/config`（`backend/config/config.yaml`，无 cloudsync sidecar；`database` 段默认 MySQL，靠环境变量覆盖），监听 8080，需配环境变量：
  `APP_ENV=production`、`APP_PORT=8080`、`DB_HOST/DB_PORT/DB_USER/DB_PASSWORD/DB_NAME`、`JWT_ACCESS_SECRET/JWT_REFRESH_SECRET`、`ADMIN_USERNAME/ADMIN_PASSWORD`；
  可选：`AUTH_*`（会话时效）、`GITHUB_REPO`、`CLOUD_SYNC_*`（**自建不要开**）。
- `app-web`：Nginx 静态（`--base-href=/app/`）；`admin-web`：Nginx 静态（`--base-href=/admin/`）。前面用 Nginx/Caddy 反代 `/api/` → backend:8080，`/` → admin，`/app/` → app-web。
- 也可以不用 Docker：`cd backend && go build -o server .`，用 systemd/supervisord 托管；前面的 Nginx 按 `deploy/nginx/conf.d/default.conf` 改。静态产物：`app/build/web` → 后端工作目录 `web/`（或 `WEB_DIST`），`admin/build/web` → `web/admin/`（或 `ADMIN_DIST`）。
- 自建服务器上 WebSocket 可用（没有云网关限制），App 通知走 WS 正常。

### C3：自建后的数据从哪里来

- 新库是空库：启动后自动建表 + 建管理员；然后按 §5.2 用管理员备份恢复旧云端数据。
- 恢复完成后重启/等防抖，数据落到 MySQL；之后不再依赖云服务。
- **不要**让旧云托管服务端再往同一个新库写（它不会；但如果还连着旧云，旧数据会继续更新，迁移前先停用旧端或至少快照最新数据）。

---

## 5. 数据备份与恢复手册

### 5.1 备份（三选一，推荐前两种）

```bash
# ① 云数据库只读直连导出（整库快照 payload；不经过服务端，最快）
bash scripts/cloud-db.sh export ~/keeprich-snapshot-$(date +%F).json

# ② 管理后台 / 管理员 API 导出（含 tables/counts/exportedAt）
curl -sS "https://<域名>/api/admin/backup?sharecode=<SHARECODE>" \
  -H "X-Finance-Token: <管理员 accessToken>" > ~/keeprich-backup-$(date +%F).json

# ③ 自建 MySQL 逻辑备份
docker exec finance-mysql mysqldump -ufinance -p"$DB_PASSWORD" family_finance > ~/keeprich-mysql-$(date +%F).sql

# ④ 本地 SQLite 运行时库（仅本地/云沙箱运行期副本；云端沙箱重置会丢，不是事实源）
cp cloud/finance-server/data/finance.db ~/finance-runtime-$(date +%F).db
```

- 备份文件含真实账本与 bcrypt 口令哈希：**不入 git、不放公开网盘**；本机放 `docs/backups/`（已被 `.gitignore` 排除）或加密保存。

### 5.2 恢复

```bash
# 先登录拿管理员 accessToken（token 15 分钟有效）
TOKEN=$(curl -sS -X POST "https://<域名>/api/auth/login?sharecode=<SHARECODE>" \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"<管理员口令>","deviceName":"migration","platform":"cli"}' \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"]["accessToken"])')

# 把备份转成 restore 需要的 body（{"tables": ...}），旧备份时间早于当前快照，需要 force=true
python3 - <<'PY'
import json, glob
src = sorted(glob.glob('/root/keeprich-admin-backup-*.json'))[-1]   # 换成你的备份文件
d = json.load(open(src))
tables = d.get("data", d).get("tables", d.get("tables"))
json.dump({"tables": tables, "force": True}, open('/tmp/restore.json', 'w'))
print("tables:", len(tables))
PY

curl -sS -X POST "https://<域名>/api/admin/backup/restore?sharecode=<SHARECODE>&force=true" \
  -H "X-Finance-Token: $TOKEN" -H 'Content-Type: application/json' \
  --data-binary @/tmp/restore.json
```

说明：

- 恢复是 **merge（按主键查-插，已存在则跳过）**，幂等，不会清库；要覆盖某行需先在目标库删除/或换空库恢复。
- `force=true` 跳过 `exportedAt` 时间闸门（旧备份默认被拒 409）。
- 恢复后服务端会把整库重新推送到云快照（云托管部署）；用 `bash scripts/cloud-db.sh summary` 核对 `counts`。
- 恢复前建议先在目标端导一次当前备份（保底回滚）。

### 5.3 快照 JSON 的结构（直连导出/导入时参考）

```json
{
  "schemaVersion": 2,
  "appVersion": "1.1.0",
  "exportedAt": 1798263607,
  "counts": { "users": 11, "transactions": 362, "...": 0 },
  "tables": { "users": [ { "id": 1, "username": "admin", "passwordHash": "..." } ], "...": [] }
}
```

- `users` 行含 `passwordHash`（bcrypt）；直接写回云数据库时别丢这个字段。
- 云数据库行 `finance_snapshot(id=1)` 的 `payload` 就是上面整个对象；`PATCH` 时 `updated_at` 必须自己写（RFC3339 UTC）。

---

## 6. 迁移前后检查清单

**迁移前**

- [ ] 列出所有未提交改动：`git status`；本地未推送提交先 `git push origin main`（或 `git bundle create keeprich.bundle --all`）
- [ ] `bash scripts/cloud-db.sh export` 导出最新快照
- [ ] 管理后台导出 `/api/admin/backup`
- [ ] 备份 `app/android/app/upload-keystore.jks` + `key.properties`（离线加密）
- [ ] 备份 `cloud/secrets/cloudsync.local.yaml`、`docs/CREDENTIALS.local.md`
- [ ] 备份 `~/.workbuddy/cloudstudio-deploy-history/`（若继续用 WorkBuddy 发布）
- [ ] 记录 GitHub Secrets 清单与值（`KEYSTORE_*` 4 项 + 现有变量）
- [ ] 确认新旧两端域名/分享码/应用归属

**迁移后（上线验收）**

```bash
curl -sS https://<新地址>/healthz                                   # 200
bash scripts/verify_deploy.sh <新地址> <新SHARECODE>                 # 8/8 PASS（自建无 sharecode 时传空也可以，按脚本适配）
bash scripts/cloud-db.sh summary                                    # 仅云托管：表数/行数与旧一致
# App：登录 admin → 总览数据与旧一致；记一笔测试账 → 看板/账单出现；云托管再查 cloud-db summary transactions +1
# 管理后台：登录成功、用户/家庭/版本列表可见
# 发版链路（如继续用 GitHub）：Actions 三条 workflow 绿；v1.1.0 Release 资产 sha256 与云端下载一致
```

---

## 7. 回滚方案

| 场景 | 回滚做法 |
| --- | --- |
| 新云应用数据恢复失败 | 旧应用先**不要删/不要取消发布**；把 App 服务端地址改回旧地址（含旧 sharecode），旧数据完好 |
| 部署了新版本后异常 | 用上一份 `cloud/finance-server` 备份重新部署（`/tmp/finance-server-old-*` 或重新 `sync.sh` + 回退代码）；云快照是唯一事实源，不会丢 |
| 自建服务器迁移失败 | 停掉自建容器；App 地址改回云托管地址；云端数据未被修改（自建不连云快照） |
| 数据被误改/误删 | 用迁移前导出的备份 `POST /api/admin/backup/restore`（merge 会把缺失行补回；覆盖已改行需先删目标行或空库恢复） |
| 误清云快照 | 用 `finance_snapshot` 历史导出（`scripts/cloud-db.sh export` 留存的备份）重新 PATCH 回 `id=1` 或启动服务后 restore |

---

## 8. 迁移踩坑合集

| # | 坑 | 说明 / 规避 |
| --- | --- | --- |
| 1 | 换账号后旧 appId 不可用 | `does not belong to caller` / `SITES_ACCOUNT_MISMATCH`：必须在新账号下新建应用 + 云服务，重新部署 |
| 2 | 目录→appId 绑定在本机 | `~/.workbuddy/cloudstudio-deploy-history/*.json`；换 appId 前备份/移走旧记录，发布时显式传新 `appId` |
| 3 | 云服务 `applicationMode=create` 需要 `domainPrefix`；同名应用会冲突 | 改名/换前缀；以返回的 endpoint 为准 |
| 4 | sharecode 换应用就变 | 旧 App 全部要改服务端地址（扫码/手输）；`scripts/verify_deploy.sh`、`keeprich-api.sh`、`cloud-db.sh`、文档、sidecar 的 `app.shareCode` 同步更新 |
| 5 | 云托管网关必须带 sharecode | 不带 403；网关还会吞掉请求里的 sharecode，后端读不到，配置下发 |
| 6 | 云数据库 PATCH 约束 | 不发 Origin/Referer；DELETE 被拒；PATCH 204；`updated_at` 自写；根路径 403 |
| 7 | 沙箱重部署重置运行期 SQLite | 数据靠云快照自动拉回；重部署前先导出备份，部署后核对 `verify_deploy.sh` 与 `cloud-db.sh summary` |
| 8 | 本机沙箱拦截敏感文件复制 | `cp` 含密钥/口令的文件可能被「Broker 文件操作被敏感读裁决阻止」；可用 `git archive HEAD backend \| tar -x` 或手工写入等价配置；正常机器不受影响 |
| 9 | `flutter pub get` 网络失败 | 构建命令加 `--no-pub`；admin 构建同样 |
| 10 | JDK 8/11 构建失败 | `source scripts/ensure_jdk17.sh`；报错 `Unrecognized option: --enable-native-access=ALL-UNNAMED` |
| 11 | `cloud/sync.sh` 后 verify 第 6 项 sha256 `ref=` 为空 | 重新生成 `cloud/finance-server/apk/SHA256SUMS.txt`（`cd apk && shasum -a 256 app-*.apk > SHA256SUMS.txt`） |
| 12 | 沙箱现场 `go build` 失败 | 沙箱 Go 1.22 vs `go.mod` 1.26（会下载工具链超时）+ 旧残留文件；用 `sync.sh` 预编译二进制 + `installCmd=""` + `startCmd`（`PORT=${PORT:-3000}`） |
| 13 | 自定义 startCmd 未传 PORT | 二进制默认 8080，平台探活 3000 → `SITES_START_FAILED`；startCmd 必须 `PORT=${PORT:-3000} APP_PORT=${PORT:-3000}` |
| 14 | 丢失 keystore | 已装用户无法覆盖升级，只能卸载重装；务必离线备份 |
| 15 | GitHub 仓库是 PUBLIC | 任何密钥/备份不入库；`docs/CREDENTIALS.local.md`、`key.properties`、`*.jks`、`.env`、`cloud/secrets/*`、`docs/backups/*.json` 均已在 `.gitignore` |
| 16 | 自建忘记关云同步 | 带着 `cloudsync.local.yaml` 启动会把本地库拉成旧云快照；自建不要放 sidecar 或 `CLOUD_SYNC_ENABLED=false` |
| 17 | 版本号只增不减 | 发新版必须 bump `app/pubspec.yaml` 的 `X.Y.Z+N` 并打新 tag；同号覆盖老用户收不到更新（见 `RELEASE.md`） |
| 18 | 本地 uid 与登录会话 | App 用 `X-Finance-UID`；管理后台/Web 用登录 token（`X-Finance-Token`）；换域名后旧 token 失效，重新登录即可 |

---

## 9. 附录：文件与凭证速查

| 要什么 | 去哪找 |
| --- | --- |
| 全部凭证真实值 | `docs/CREDENTIALS.local.md`（不入库） |
| 凭证清单与轮换说明 | `docs/CREDENTIALS.md` |
| 云服务直连（数据库） | `docs/CLOUD_SERVICE.md`、`scripts/cloud-db.sh` |
| 业务 API（外部调用） | `docs/API_EXTERNAL.md`、`scripts/keeprich-api.sh` |
| 发版流程 | `docs/RELEASE.md` |
| 云端部署参数（本机成功参数） | `docs/HANDOVER.md` §5.4 |
| 项目现状与坑 | `docs/HANDOVER.md` §5 / §9 |
| 历史交接（v0.5.0 时期） | `docs/archive/HANDOVER-2026-11-09.md` |
| 文档导航 | `docs/README.md` |
