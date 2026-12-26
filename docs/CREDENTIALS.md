# 凭证与连接信息清单（脱敏版 · 入库）

> 本仓库是 **PUBLIC**，因此本文件只列「有哪些凭证、干什么用、放哪、怎么拿/怎么换」，**不写明文**。
> 明文真实值统一放在本机不入库的 **`docs/CREDENTIALS.local.md`**（`.gitignore` 已排除），
> 以及以下本机/平台位置：
>
> | 明文位置 | 是否入库 | 内容 |
> | --- | --- | --- |
> | `docs/CREDENTIALS.local.md` | 否 | 全部凭证真实值 + 当前部署参数 + 账号/数据现状（2026-12-26 采集） |
> | `cloud/secrets/cloudsync.local.yaml` | 否 | 云服务 `publishableKey` + sharecode（`sync.sh` 注入部署目录） |
> | `app/android/key.properties` + `app/android/app/upload-keystore.jks` | 否 | Android 正式签名 |
> | `.env`（仓库根） | 否 | 本地 Docker Compose / MySQL / JWT 开发值 |
> | `~/.keeprich/config` | 否 | `scripts/keeprich-api.sh` 登录后的 uid / 外部访问密钥 |
> | GitHub → Settings → Secrets and variables → Actions | 平台 | `KEYSTORE_BASE64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD` |
> | WorkBuddy 客户端 →「设置 → 数据管理 → 应用」 | 平台 | 云应用 / 云服务（查看状态、用量、计费、重置配置） |
> | `~/.workbuddy/cloudstudio-deploy-history/*.json` | 本机 | 云部署记录（目录→appId、sandboxId） |

## 1. 云端生产环境

| 凭证 / 连接 | 用途 | 存放位置 | 获取 / 轮换 |
| --- | --- | --- | --- |
| 域名 `https://keeprich-finance.app.workbuddy.host` | 主应用 Web + API + 管理后台 + 云数据库 | 代码/文档 | 绑定在 WorkBuddy 应用 `永远富裕` |
| 云托管分享码 `sharecode` | 网关必带参数（`?sharecode=` 或 `X-Share-Code`），缺了 403 | `cloud/secrets/cloudsync.local.yaml` 的 `app.shareCode`；`scripts/verify_deploy.sh`、`scripts/keeprich-api.sh` 默认值；`docs` | 换应用/重建时由平台重新分配，需同步改 App 内地址、脚本、文档 |
| 云应用 `appId`（`wbapp_…`） | 云托管应用 + 云服务 + 发布共用同一身份 | `.wbapp_<appId>.genie`、`.workbuddy/applications.yaml`、`~/.workbuddy/cloudstudio-deploy-history/`、`docs/` | 换账号/重建应用后变化，见 `MIGRATION.md` §3 |
| 云服务 `resourceId`（`wbcs_…`） | WorkBuddy 云服务环境 id | `docs/`、`CREDENTIALS.local.md` | 控制台 / `workbuddy_cloud_service` 的 `inspect` |
| 云服务 `publishableKey`（`wbpk_…`） | 访问云数据库（`finance_snapshot`）的访问密钥；**当前等价于该表全权读写** | `cloud/secrets/cloudsync.local.yaml` → `cloudSync.apiKey`；部署目录 `config/cloudsync.local.yaml` | 控制台复制；泄露后按平台能力重置并同步 sidecar |
| `cloudSync.endpoint` | 云数据库快照 REST 地址（含表名 `finance_snapshot`） | 同上 `cloudSync.endpoint` | 换应用/域名时同步更新 |
| 云数据库表 `finance_snapshot(id=1)` | **全库唯一事实源**（JSON 快照，含全部账本与用户口令哈希） | 云服务数据库 | 只读直连用 `scripts/cloud-db.sh`；写入只走服务端/业务 API |
| WorkBuddy 云服务管理面板 | 查看云服务状态、注册用户统计、计费与配置 | WorkBuddy 客户端「设置 → 数据管理 → 应用 → 永远富裕」 | — |

## 2. 业务 API 与外部访问凭证

| 凭证 | 用途 | 存放位置 | 说明 |
| --- | --- | --- | --- |
| 云服务 `publishableKey`（同上） | 云数据库直连（`docs/CLOUD_SERVICE.md`） | sidecar | 只读分析推荐 `scripts/cloud-db.sh` |
| 外部访问密钥 `kr_…`（API Key） | 脚本/第三方/其他工具调用业务 API（`docs/API_EXTERNAL.md`） | 服务端只存 HMAC 指纹（`api_tokens` 表）；明文只在创建响应出现一次，CLI 存 `~/.keeprich/config` | 在 App 内用 uid 身份或登录会话创建：`bash scripts/keeprich-api.sh login` → `token create` |
| `X-Finance-UID` | App 本地优先身份（uid 即身份） | App 本机（`fw_uid`） | 仅本机调试用，不要写进第三方工具 |
| `X-Finance-Token` / 登录 token | Web / 管理后台登录会话 | 客户端本地 | 15 分钟 access + 24h 闲置 refresh；`JWT_ACCESS_SECRET/JWT_REFRESH_SECRET` 签发 |
| 云端 JWT 密钥 | 签发上面两种 token | 由 `backend/config/config.yaml`（云部署时剥离 database 段）提供 | ⚠️ 目前仍是开发默认值，**待轮换**（见 `CREDENTIALS.local.md` §6） |
| 管理员账号 `admin` | App / Web / 管理后台管理员 | 数据库 `users` 表 | 初始口令为 SeedAdmin 默认值；**如未改密请立即修改** |
| 活跃普通账号 / 家庭码 / 邀请码 | 家庭协作与注册 | 数据库（`users`/`families`/`invite_codes`） | 家庭码、邀请码会变，以 `GET /api/family`、管理后台为准；新用户注册需管理员先生成邀请码 |

## 3. GitHub / CI / 镜像 / 发布

| 凭证 / 配置 | 用途 | 位置 | 说明 |
| --- | --- | --- | --- |
| GitHub 仓库 `RongSec/KeepRich`（PUBLIC） | 源码 + Actions + Releases + GHCR | GitHub | 公开仓库：绝不提交密钥/备份 |
| 仓库 Secrets `KEYSTORE_BASE64` / `KEYSTORE_PASSWORD` / `KEY_ALIAS` / `KEY_PASSWORD` | `release.yml` 构建正式签名 APK | GitHub Actions Secrets | 值对应 `CREDENTIALS.local.md` §3；`KEYSTORE_BASE64` = keystore 的 base64 |
| 仓库 Variable `API_BASE_URL`（遗留） | 早期自建部署地址 | GitHub Actions Variables | 指向已不可达的旧 IP；`release.yml` 已不注入 |
| `GITHUB_TOKEN`（Actions 自动提供） | `images.yml` 推送 GHCR 镜像 | Actions 运行时 | 权限 `packages: write`，无需额外配置 |
| GHCR 镜像 `ghcr.io/rongsec/family-finance-{backend,app-web,admin-web}` | 自建服务器 Docker 部署 | GHCR | tag 触发或手动触发 `images.yml`；标签 `<version>` 与 `latest` |
| `deploy.yml` 遗留 Secrets `REGISTRY*` / `SERVER_*` | 旧的自建 SSH 部署工作流 | **未配置** | 工作流仅 `workflow_dispatch`，可忽略或删除 |
| 本机 `gh` 登录 | 创建 Release / 上传资产 / 查 Actions | macOS keyring，账号 `RongSec` | 本机工具，不随仓库迁移；新机器 `gh auth login` |

## 4. Android 正式签名（丢失后无法覆盖升级）

| 项 | 值 / 位置 |
| --- | --- |
| keystore 文件 | `app/android/app/upload-keystore.jks`（**不入库**，需离线备份） |
| 本地签名配置 | `app/android/key.properties`（**不入库**） |
| 别名 / 口令 / 指纹 | 见 `CREDENTIALS.local.md` §3（别名 `upload`；RSA 2048，有效期至 2054-03-17） |
| CI 映射 | GitHub Secrets 4 项；fork/贡献者不配也能构建（回退 debug 签名） |
| 更换方式 | 重新 `keytool -genkeypair` → 更新 `key.properties` → 更新 4 个 Secrets → 发新版本（老用户需卸载重装一次） |

## 5. 本地开发 / 自建服务器

| 凭证 | 默认值 | 位置 | 生产是否可用 |
| --- | --- | --- | --- |
| MySQL root / 业务用户 / 库名 | `root/root_pass`、`finance/finance_pass`、`family_finance` | `docker-compose.yml` 默认值 + 根 `.env`（不入库） | ❌ 仅本地 |
| 本地后端 JWT | `dev-access-secret` / `dev-refresh-secret` | `backend/config/config.yaml`；`.env` 里是另一组占位值 | ❌ 云端当前仍在用，待换 |
| 本地管理员 | `admin / admin123456` | `SeedAdmin` 默认值 / `.env` `ADMIN_*` | ❌ 生产务必改 |
| 本地服务端口 | 后端 `28080`（容器 8080）、MySQL `33060`、Nginx `18000/18443` | `docker-compose.yml`、`scripts/dev_local.sh` | — |
| 自建环境变量清单 | `APP_ENV/APP_PORT`、`DB_*`、`JWT_*`、`ADMIN_*`、`AUTH_*`、`CLOUD_SYNC_*`、`GITHUB_REPO` 等 | `backend/config/config.go`（`BindEnv` 清单） | 按需覆盖 |
| 云端快照 sidecar 模板 | 占位符 | `cloud/secrets/cloudsync.local.yaml.example` | 复制为 `cloudsync.local.yaml` 填真实 key |

## 6. 轮换优先级与注意事项

1. **P0 云端 JWT 密钥**：现为仓库默认值 → 换强随机并重部署（`JWT_ACCESS_SECRET` / `JWT_REFRESH_SECRET` 或改 `config.yaml`）；影响 Web/管理后台登录，App 的 uid 身份不受影响。
2. **P0 `admin` 口令**：若仍为出厂值立即修改。
3. **P1 `publishableKey`**：等同一张 `finance_snapshot` 表的全权读写（含 bcrypt 哈希）；只放 sidecar，不写仓库、不进日志；泄露后在云服务控制台重置并更新 sidecar。
4. **P2 sharecode**：随链接公开分发，不是强密钥；真正保护依赖 API 鉴权（uid/API Key/JWT），换应用时记得全端同步。
5. **P2 清理**：删除失效的 GitHub Variable `API_BASE_URL`；停用/删除遗留 `deploy.yml` 或补齐其 Secrets。
6. **交接传递**：`CREDENTIALS.local.md`、`key.properties`、`upload-keystore.jks`、`cloud/secrets/cloudsync.local.yaml`、`docs/backups/` 用加密包/密码管理器单独传递，禁止 git / 群聊 / 截图。
