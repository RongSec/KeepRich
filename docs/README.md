# 永远富裕（KeepRich）· 文档中心

> 仓库：`https://github.com/RongSec/KeepRich`（**PUBLIC** —— 文档不写明文密钥）
> 最近更新：2026-12-26 ｜ 当前版本：**v1.1.0**（`1.1.0+83`）

## 阅读路线

| 你想做什么 | 按顺序读 |
| --- | --- |
| 刚接手项目 | 根目录 `README.md` → 本页 → [`HANDOVER.md`](HANDOVER.md) → [`CREDENTIALS.md`](CREDENTIALS.md)（真实值向交接人要 `CREDENTIALS.local.md`）→ [`MIGRATION.md`](MIGRATION.md) §2 |
| 把项目搬到另一台机器 / 换 WorkBuddy 账号 / 迁到自己的服务器 | [`MIGRATION.md`](MIGRATION.md) |
| 用脚本/其他工具调用业务 API | [`API_EXTERNAL.md`](API_EXTERNAL.md) + `scripts/keeprich-api.sh` |
| 直连 WorkBuddy 云服务（云数据库） | [`CLOUD_SERVICE.md`](CLOUD_SERVICE.md) + `scripts/cloud-db.sh` |
| 发版 / 在线更新 / 签名 / 灰度 | [`RELEASE.md`](RELEASE.md) |
| 业务算法口径（无顾虑单笔、剩余月数等） | [`ESTIMATION_ALGORITHMS.md`](ESTIMATION_ALGORITHMS.md) |
| 看历史设计 / 需求 / 审计 | `design/`、`prd/`、`archive/` |

## 文档目录

```
docs/
├── README.md                  本页：文档导航
├── HANDOVER.md                交接手册：一页速览、架构、目录、环境、生产环境、运维、坑、待办、交接清单
├── MIGRATION.md               迁移手册：换机器 / 换云账号 / 迁自有服务器 / 数据备份恢复 / 回滚 / 坑
├── CREDENTIALS.md             凭证清单（脱敏版，入库）：有哪些凭证、放哪、怎么拿、怎么轮换
├── CREDENTIALS.local.md       凭证真实值（本机专用，.gitignore 排除，不入库）
├── API_EXTERNAL.md            外部调用业务 API：API Key、请求头、接口清单、curl/Python/Node 示例、限流
├── CLOUD_SERVICE.md           云服务直连：云数据库 REST/SDK、表结构、curl/Python/JS 示例、只读脚本、约束
├── RELEASE.md                 发版与在线更新：版本号铁律、tag/CI、GitHub Release、GHCR、灰度/强更、签名、Web 更新
├── ESTIMATION_ALGORITHMS.md   业务算法与公式口径
├── design/                    设计文档
│   ├── DESIGN_v0.4.0_incremental.md   云端快照/备份/签名等设计
│   ├── DESIGN_v0.5.0_incremental.md   会话/设备凭据/邀请码设计
│   ├── class-diagram.mermaid
│   └── sequence-diagram.mermaid
├── prd/                       增量 PRD（v0.4.0 / v0.5.0）
├── archive/                   历史文档（只读参考）
│   ├── HANDOVER-2026-11-09.md         v0.5.0 时期的交接（旧 appId / 旧演示口令，已过时）
│   └── AUDIT_REPORT_2026-10-30.md     v0.1.0 全面审计报告
└── backups/                   数据备份包（含真实用户数据与口令哈希，.gitignore 排除，不入库）
```

## 常用命令速查

```bash
# 发布前核验（8 项，必须全 PASS）
bash scripts/verify_deploy.sh

# 云数据库只读直连（ping / summary / tables / export / raw）
bash scripts/cloud-db.sh ping
bash scripts/cloud-db.sh summary
bash scripts/cloud-db.sh export ./snap.json

# 外部调用业务 API（登录 → 建密钥 → 调用）
bash scripts/keeprich-api.sh login
bash scripts/keeprich-api.sh token create "我的脚本" read 90
bash scripts/keeprich-api.sh overview personal

# 邀请码（管理员）
ADMIN_TOKEN=<token> bash scripts/invite-codes.sh gen -n 2 -u 1 -d 7

# 重新生成云端部署目录（必须输出 SYNC_OK）
bash cloud/sync.sh
```

## 维护约定

1. **密钥不入库**：新增凭证一律先写 `docs/CREDENTIALS.md`（脱敏清单）与本机 `docs/CREDENTIALS.local.md`（真实值）；仓库文件只写占位或路径。
2. **交接/迁移同步更新**：地址、appId、sharecode、版本、部署参数变化时，同步改 `HANDOVER.md`、`MIGRATION.md`、`CREDENTIALS.local.md`。
3. **历史文档不移除**：过期文档进 `docs/archive/` 并标注日期，不直接删除。
4. **备份不提交**：`docs/backups/*.json` 已被 `.gitignore` 排除；需要时用 `scripts/cloud-db.sh export` 现导。
