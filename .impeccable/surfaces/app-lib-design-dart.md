---
version: 1
slug: "app-lib-design-dart"
primary_target: "app/lib/design.dart"
related_targets: []
---

# Surface brief · 星夜玻璃（Starlit Glass）全面 UI 重构

- **Scope:** `app/` Flutter 主应用全部页面（外壳、底栏 / 侧栏、总览、未来、记账、设置、登录 / 注册、明细弹窗、底部弹层）。
- **Mode:** Operate — 用户打开就为了三件事：看总财富 / 本月还能花多少，记一笔，核对明细。
- **Audience & job:** 中国个人与家庭记账用户，夜间在 Android 手机上快速看账、记账。
- **Success:** 第一次打开就认得出是同一个「永远富裕」（静态金色星空底保留），但整体从实色 Quiet Luxury 换成「夜空玻璃」质感；玻璃只出现在浮层，内容仍然清晰可读；动效克制、有反馈、不拖慢操作。
- **Must remain untouched:** 所有功能、路由、口径、文案与数字；`HourglassSandBackground` 静态金色星空（不做动态背景）；深浅双主题都能用；Material 3 结构（返回手势、insets、≥48dp 触控、系统字体缩放）。
- **Constraints:** 满屏 `BackdropFilter` 性能代价高 → 只有浮层用真模糊（blur σ=22 + saturate 1.8 + 1px 内高光描边 + 柔和外阴影），正文卡片用烟色半透玻璃（渐变 + 高光描边，不逐卡模糊）。动效只动 transform / opacity，`MediaQuery.disableAnimations` 时关闭位移与缩放。

## Direction contract

**THESIS:** 一屏是「夜空下的一块冷玻璃」：静态金色星空铺底，只有浮层（顶栏、底栏、弹层、登录卡）是真的被磨砂的玻璃，内容区是半透烟色玻璃板；拒绝平铺实色卡片、拒绝通用的 Material 灰底记账样板。

**OWN-WORLD:** 墨蓝黑星野（#0A0A10 → #12101A → #1A1520）+ 金色星尘；玻璃 = 半透墨色（rgba(18,18,28,0.62)）+ 1px 顶部内高光（rgba(255,255,255,0.22)）+ 底部暗边 + 柔和外阴影；内容面板 = 烟色渐变（rgba(26,26,36,0.78) → rgba(18,18,26,0.70)）无模糊；品牌金 #FFC65C 只给财富数字与标识，操作蓝 #0A84FF（浅色 #0071EC），红涨绿跌；圆角 18/22/26；Noto Sans SC，数字等宽（tabular figures）。

**STORY:** 打开 → 星空与磨砂外壳同时亮起；总财富大数字从 0 滚动到位、下方条目交错淡入；点底部 tab 时玻璃指示胶囊滑到新位置、内容交叉淡入；按压按钮 / 卡片有 0.97 缩放回落；弹明细时玻璃面板从中心轻放大浮现。

**FIRST VIEWPORT:** 顶部是玻璃 AppBar（标题「总览」+ 家庭 / 个人玻璃分段控件），下方是金色总财富大数字（42px 等宽，进入时 count-up + 上浮），紧接着是烟色玻璃面板里的四条核心数字（待支配 / 可消费 / 公积金 / 未来财富）；最底部悬浮玻璃导航胶囊，中间嵌「无顾虑单笔」蓝玻璃球。

**FORM:** seed: none (pinned) — 用户原话「我要动态效果，我还要磨砂玻璃」「就一个星空就好了，金色的星星，不需要动态」，并按上一轮玻璃与动效 token（blur 20–24px + saturate 180%、1px 内高光描边、柔和外阴影、玻璃仅用于浮层；只动 transform/opacity、按压 100–200ms、弹层 ≤400ms、ease-out、首屏一次 stagger、prefers-reduced-motion 全关）。

**FINISH:** "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
