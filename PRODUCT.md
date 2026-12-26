# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

个人与家庭记账用户（中国内地，中文界面，人民币计价）。典型场景：下班路上或睡前用一台 Android 手机（真机 realme RMX6688，1280×2800）快速记一笔、看本月还能花多少、看家庭总财富和四桶（储蓄 / 投资 / 应急 / 养老）进度；偶尔在平板上看宽屏布局。同一账号会在手机、Web、桌面小卡片之间交替使用。

## Product Purpose

「永远富裕（KeepRich）」：本地优先的个人 / 家庭双空间财务 App。把「本月还能放心花多少（无顾虑单笔）」「剩余待支配」「本月可消费」「总财富与四桶分布」「大件购买规划」「未来财务折现」放到一个随时可看的主屏上，记账之后各口径即时重算。成功 = 断网也能看能记、联网静默同步、用户不用反复登录。

## Positioning

记账 + 预算 + 长期财务统筹（四桶、大件计划、未来财务、贷款、投资汇算）合一，并且 App 本地优先、登录一次拿 uid 后长期有效（撤销 token 机制），不靠账号会话有效期来打断用户。

## Operating Context

- 数据流：App 本地快照（ApiCache / LocalLedger / OfflineQueue）⇄ Go 后端 `/api/**` ⇄ 云数据库 `finance_snapshot(id=1)`。
- 鉴权（2026-12-26 起）：登录 / 注册 / 邀请码注册成功即返回 uid，之后所有请求只带 `X-Finance-UID`；`api_key`、JWT 仍由后端支持（管理后台 `admin/` 仍用 JWT），但 App 内不再保存、刷新、校验任何 token。
- 跨设备同步：WebSocket `/api/ws`（仅通知），离线队列补发；同步状态轮询 `/api/sync/status`。
- 设计评审与截图证据来自已连接真机（adb 序列号 `3B157S0053500000`），`adb exec-out screencap -p`。

## Capabilities and Constraints

- 页面路由：/splash、/login、/register、/overview、/future、/bookkeeping、/settings、/family、/plan、/big-purchase、/security、/users、/devices，及 /admin 管理台。
- 底部导航 4 个目的地（总览 / 未来 / 记账 / 设置）+ 中间「无顾虑单笔」圆球；宽屏（≥720dp）用 NavigationRail。
- 既有视觉承诺（用户明确认可，必须保留）：`HourglassSandBackground` 静态金色星空底（`StarFieldPainter`，无动态背景、无粒子），登录前饱满、登录后变淡。
- 用户明确要求（本轮）：彻底重构 UI，做**磨砂玻璃**与**动态效果**；玻璃只用于浮层（顶栏、底部导航 / 侧栏、sheet / dialog / popover、悬浮工具栏、登录卡），正文区不做满屏模糊；动效只动 transform / opacity，尊重系统「移除动画 / 减弱动态效果」。
- 平台约束：Android 原生（Flutter），Material 3 结构（返回手势、edge-to-edge insets、≥48dp 触控目标、sp 字号）；本机工具链 Flutter 3.50.1 / Dart 3.14.0，JDK 17。
- 深浅双主题均须可用（主题跟随系统 / 浅色 / 深色，设置页可切）。
- 后端 JWT 不能删（admin 管理台依赖）；App 侧不保存 token。
- 未获用户明确「发布」授权前不得 git push / tag / Release / 部署生产。

## Brand Commitments

- 名称：永远富裕 / KeepRich；包名 `com.yourname.family_finance_app`。
- 金色 = 财富数字与标识；蓝 = 操作；红 = 收入、绿 = 支出（国内习惯）。
- 背景：静态金色星空（不改成动态背景）。
- 中文界面、人民币口径。

## Evidence on Hand

- 源码：`app/`（Flutter App）、`backend/`（Go）、`admin/`（Flutter Web 管理台）。
- 文档：`docs/HANDOVER.md`、`docs/MIGRATION.md`、`docs/CREDENTIALS.md`（真实值在 `docs/CREDENTIALS.local.md`，不入库）。
- 现有设计令牌：`app/lib/design.dart`（Quiet Luxury 色板）、`app/lib/theme.dart`（AppTheme M3 主题）。
- 现网生产地址与 sharecode 见本地凭证文件，不在本文件重复。
- 无外部品牌素材 / 插画；图标全部来自 Material Icons。

## Product Principles

1. 本地优先：先显示本地已有内容，网络同步静默在后台补上。
2. 登录一次即长期有效：uid 是身份，不因会话过期打断用户。
3. 一屏一个主角：总财富大数字与「本月还能花多少」优先，其余退到次级层级。
4. 数字可信：等宽数字（tabular figures）、口径说明可查（点开有明细弹窗）。
5. 深色为主场景（夜间 / 暗处看账本），浅色同样完整可用。

## Accessibility & Inclusion

- 正文对比度 ≥ 4.5:1，大字 / 粗体 ≥ 3:1；玻璃上的文字在深浅主题下都按此校验。
- 触控目标 ≥ 48×48 dp，间距 ≥ 8 dp；支持系统字体放大（sp），不裁切关键标签。
- 尊重系统「减弱动态效果 / 移除动画」（`MediaQuery.disableAnimations`）：关闭位移与缩放，保留必要的颜色 / 透明度反馈。