---
name: 永远富裕 KeepRich
description: 星夜玻璃（Starlit Glass）——静态金色星空上的磨砂浮层与烟色玻璃账本
colors:
  night-0: "#0A0A10"
  night-1: "#12101A"
  night-2: "#1A1520"
  gold: "#FFC65C"
  gold-deep: "#C79A4B"
  action-blue: "#0A84FF"
  action-blue-light: "#0071EC"
  gain-red: "#FF726D"
  loss-green: "#52D49A"
  ink-text: "#F7F4ED"
  ink-dim: "#B9B6AE"
  glass-dark: "#A612121C"
  glass-dark-strong: "#C212121C"
  glass-panel-top: "#CC1D1D29"
  glass-panel-bottom: "#B312121B"
  paper-bg: "#F2F2F7"
  paper-panel: "#F8F8FC"
  paper-ink: "#17171D"
typography:
  display:
    fontFamily: "Noto Sans SC"
    fontSize: "42px"
    fontWeight: 700
    lineHeight: 1.05
    letterSpacing: "-1.6px"
  big-number:
    fontFamily: "Noto Sans SC"
    fontSize: "30px"
    fontWeight: 600
    lineHeight: 1.12
    letterSpacing: "-0.8px"
  title:
    fontFamily: "Noto Sans SC"
    fontSize: "22px"
    fontWeight: 700
    lineHeight: 1.2
  body:
    fontFamily: "Noto Sans SC"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.4
  subtitle:
    fontFamily: "Noto Sans SC"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.35
  label:
    fontFamily: "Noto Sans SC"
    fontSize: "12px"
    fontWeight: 600
    lineHeight: 1.2
    letterSpacing: "0.6px"
  caption:
    fontFamily: "Noto Sans SC"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.3
rounded:
  control: "14px"
  panel: "20px"
  dialog: "26px"
  sheet: "26px"
  nav: "32px"
  pill: "22px"
spacing:
  xs: "8px"
  s: "12px"
  m: "16px"
  l: "20px"
  xl: "24px"
  section: "26px"
components:
  glass-appbar:
    backgroundColor: "{colors.glass-dark}"
    typography: "{typography.title}"
    height: "56px"
  bottom-nav-capsule:
    backgroundColor: "{colors.glass-dark-strong}"
    rounded: "{rounded.nav}"
    height: "64px"
  bottom-nav-indicator:
    backgroundColor: "{colors.action-blue}"
    rounded: "{rounded.pill}"
    height: "46px"
  glass-panel:
    backgroundColor: "{colors.glass-panel-top}"
    rounded: "{rounded.panel}"
    padding: "18px"
  detail-dialog:
    backgroundColor: "{colors.glass-dark-strong}"
    rounded: "{rounded.dialog}"
    padding: "18px"
  login-card:
    backgroundColor: "{colors.glass-dark-strong}"
    rounded: "{rounded.dialog}"
    padding: "24px"
  fab-add:
    backgroundColor: "{colors.action-blue}"
    textColor: "#FFFFFF"
    rounded: "50%"
    size: "56px"
  wealth-number:
    textColor: "{colors.gold}"
    typography: "{typography.display}"
---

# Design System: 永远富裕 KeepRich — 星夜玻璃 Starlit Glass

## Overview

**Creative North Star: "夜空下的一块冷玻璃"**

App 的最底层永远是那张用户亲自定下的**静态金色星空**（`HourglassSandBackground` / `StarFieldPainter`：深墨蓝渐变 #0A0A10 → #12101A → #1A1520 + 110 颗左右金色星尘，一次绘制、零重绘）。在这片星空之上，只有**浮层**——顶栏、底部导航胶囊、侧栏、明细弹窗、底部弹层、登录 / 注册卡、中间无顾虑单笔球——是真正被磨砂的玻璃（`dart:ui` BackdropFilter：blur σ=22 + saturate 1.8）；内容区是**烟色玻璃**面板：半透渐变 + 1px 顶部高光描边 + 柔和偏移阴影，不做逐卡模糊，保证滚动帧率。

动效是「玻璃受压与滑动」的物理感：按压缩放 0.97、底部导航选中胶囊滑动、总财富数字从 0 滚动到位、首屏条目交错淡入、tab 切换淡入 + 6px 上浮；系统开启「移除动画 / 减弱动态效果」时全部退化为即时或仅透明度变化。深色是主场景（夜间看账），浅色主题用纸白底 + 白色玻璃，结构与令牌一致。

**Key Characteristics:**
- 星空是底，玻璃是壳，烟色面板是内容；三层分明，不把模糊铺满正文。
- 金 = 财富数字与标识；蓝 = 操作；红 = 收入 / 上涨；绿 = 支出 / 下跌（国内习惯）。
- 一屏一个主角：总财富大数字（42px 等宽）与「本月还能花多少」。
- Material 3 结构（返回手势、edge-to-edge insets、≥48dp 触控目标、sp 字号）由 `AppTheme` 负责；视觉世界由 `Design` + `Glass` 负责。

## Colors

夜空墨蓝为底、金色只给财富、蓝色只给操作，其余都是带色相的中性玻璃。

### Primary
- **Wealth Gold** (#FFC65C / 浅色 #8A6417): 总财富大数字、四桶里的储蓄桶、财富类明细弹窗图标；`Design.wealth(context)`。
- **Action Blue** (#0A84FF 深色 / #0071EC 浅色): 主按钮、FilledButton、选中态、底部导航指示胶囊、中间球渐变 (#4FA8FF → #0A84FF → #0062CE)、悬浮记账按钮 (#1476E8)。

### Secondary
- **Gain Red** (#FF726D): 收入、上涨、负数待支配告警。
- **Loss Green** (#52D49A): 支出、下跌、达标。

### Neutral
- **Night Ramp** (#0A0A10 → #12101A → #1A1520): 星空画布的渐变底。
- **Ink Text** (#F7F4ED): 深色主文字。
- **Ink Dim** (#B9B6AE，玻璃上次文字用 80% 不透明): 次标签、说明、未选中导航图标。
- **Glass Dark** (#A612121C，65%) / **Glass Dark Strong** (#C212121C，76%): 浮层磨砂玻璃半透底色。
- **Glass Panel Top → Bottom** (#CC1D1D29 → #B312121B): 烟色玻璃面板渐变。
- **Paper** (#F2F2F7 / 面板 #F8F8FC，文字 #17171D): 浅色主题对应值。

**The Glass-Only-On-Floats Rule.** 只有浮层用 `FrostedGlass`（真 BackdropFilter）；正文卡片一律 `GlassPanel`（烟色渐变 + 高光描边），不在滚动列表里逐卡模糊。

**The Gold-Is-Wealth Rule.** 金色只出现在财富数字、储蓄桶、品牌标识与登录页标题；普通按钮、选中态、链接一律用蓝色系。

## Typography

**Display / Body / Label Fonts:** Noto Sans SC（`google_fonts`）；数字一律 `FontFeature.tabularFigures()` 等宽字形。

### Hierarchy
- **Display** (700, 42px, line-height 1.05, letter-spacing -1.6px): 总财富大数字，`FittedBox.scaleDown` 保证不换行。
- **Big Number** (600, 30px, line-height 1.12): 明细弹窗主角数字。
- **Title** (700, 22px / 顶栏 20px w600): 页面标题、弹窗标题、区块标题。
- **Body** (400, 16px, line-height 1.4): 列表行、桶名称。
- **Subtitle** (400, 15px, line-height 1.35, secondary): 次要说明。
- **Label** (600, 12px, letter-spacing 0.6px, 大写英文 / 中文小标): 分组标题（`SectionHeader`）、口径标签。
- **Caption** (400, 12px): 辅助说明、进度条两侧数字。

## Layout

- 页面滚动区水平内边距 20px，垂直 12px；区块间距 26px（`SizedBox(height: 26)`）。
- 底部导航为悬浮胶囊：左右各 16px、高 64px、距屏底 12px，外层高度 96px；中间蓝玻璃球直径 72px 骑在胶囊上沿。
- 宽屏（≥720dp）改用玻璃 `NavigationRail`；≥1024dp 展开（`extended`）。
- 触控目标 ≥ 48dp：导航单项宽约 68dp、高 64dp；`AppTheme.hitTarget = 44` 为控件下限，`GlassAppBar` 按钮 48dp。
- 页面容器深色透明（星空透出），浅色 `#F2F2F7` 纸白。

## Elevation & Depth

三层景深，全部用「偏移 + 大模糊」的柔和阴影，不用零偏移彩色光环：

- **浮层玻璃阴影**：深色 `0 14px 30px rgba(0,0,0,0.46)`；浅色 `0 10px 24px rgba(26,26,46,0.10)`（`Glass.shadowOf`）。
- **烟色面板阴影**：同 `Glass.shadowOf`，配合 1px 渐变描边（顶部 `rgba(255,255,255,0.35)` → 底部 `rgba(255,255,255,0.18)`）。
- **顶部光泽**：`_GlassFinish` 在圆角内叠加顶部 34% 高度的白色 8%（深色）/ 50%（浅色）→ 透明渐变，底部 14% 黑色压边。

## Shapes

- 圆角：控件 14px、烟色面板 20px、弹窗 / 底部弹层 26px、底部导航胶囊 32px、选中指示胶囊 22px、中间球与头像为正圆。
- 描边：1px 渐变（高光 → 半透明边）；分隔线 0.5–0.6px 发丝线（深色 12–22% 白，浅色 8% 黑）。

## Components

- **GlassAppBar** — 真磨砂顶栏，56dp 高 + SafeArea 状态栏留白，半透墨色底 (#8F0E0E16)、底部发丝线、标题 20px w600；替代所有页面 `AppBar`。返回按钮由 `ModalRoute.canPop` 自动给出，保持系统 Back 手势。
- **FrostedGlass** — 通用玻璃浮层容器：`ClipRRect → BackdropFilter(blur 22 + saturate 1.8) → 半透底 → _GlassFinish 高光描边`，外阴影在裁切层之外。
- **GlassPanel / SoftPanel** — 烟色玻璃内容面板：渐变 (#CC1D1D29 → #B312121B)、高光描边、阴影；`onTap` 时包 `PressableScale`。
- **BottomNavWithBall** — 悬浮玻璃胶囊 + 滑动选中指示 (AnimatedAlign, 260ms `Cubic(0.16,1,0.3,1)`) + 4 个导航项 (PressableScale 0.94, 图标 AnimatedScale 1.08) + 中间 72px 蓝玻璃球（FrostedGlass 环 + 蓝渐变内芯）。
- **showDetailDialog** — 真磨砂弹窗：Dialog 透明底 + FrostedGlass(strong, 26px) + 图标标题 + 主次按钮；`DetailHero` / `DetailNote` 用烟色玻璃内嵌块。
- **showGlassSheet** — 玻璃底部弹层：透明 modal + FrostedGlass 顶部圆角 26px + 把手（调用方可关闭）+ `SafeArea(top:false)`。
- **FilledButton / TextButton / OutlinedButton / SegmentedButton / Chip / Switch** — 由 `AppTheme` 统一：主按钮蓝底白字、高 44–48dp、圆角 14 / 10px；分段控件选中蓝底白字；chip 半透底。
- **FloatingActionButton（记账）** — 蓝 #1476E8 圆形，白图标 26px，elevation 6；保持 `FloatingActionButton` 类型（测试与 M3 语义依赖）。
- **PressableScale / StaggeredAppear / CountUpText** — 动效原语：按压缩放 0.97（120ms）、首屏交错淡入 + 10px 上浮（45ms 步进、总延迟 ≤220ms、只播一次）、数字滚动（560ms ease-out）。

## Motion

- **Focal moment:** 底部导航选中指示胶囊在 5 个 20% 槽位间滑动（260ms, `Cubic(0.16, 1, 0.3, 1)`），同时图标放大到 1.08、文字变蓝加粗。
- **Feedback:** 按压 0.97 / 0.94（120ms）；导航项、FAB、卡片点击。
- **Continuity:** tab 切换内容淡入 + 6px 上浮（320ms）；总财富数字 0 → 实际值滚动（560ms）；首屏 4 个区块按 45ms 步进交错入场（最多 220ms 延迟）。
- **Reduced motion:** `MediaQuery.disableAnimationsOf(context)` 为真时，位移 / 缩放 / 交错 / 滚动全部关闭，只保留颜色与即时状态。

## Do's and Don'ts

### Do:
- **Do** 把磨砂 `FrostedGlass` 限制在浮层（顶栏、底栏、弹层、弹窗、登录卡、中间球、记账切换条）。
- **Do** 正文卡片用 `GlassPanel` / `SoftPanel` / 半透 `Card`；颜色用 `Glass.*Of(context)`、`Design.*(context)` 令牌。
- **Do** 动效只动 transform / opacity；时长 120 / 200 / 260 / 320ms，曲线 `Cubic(0.16, 1, 0.3, 1)` 或 `easeOutCubic`。
- **Do** 保留 `HourglassSandBackground` 静态金色星空（无动态背景），深色页面 Scaffold 透明让星空透出。
- **Do** 尊重 `MediaQuery.disableAnimationsOf(context)` 与系统字体缩放（sp）；触控目标 ≥ 48dp。

### Don't:
- **Don't** 在滚动列表里逐卡使用 `BackdropFilter`。
- **Don't** 把动态背景、粒子、星空闪烁加回背景。
- **Don't** 用金色做普通按钮 / 选中态；金色只属于财富数字与品牌标识。
- **Don't** 使用零偏移彩色光环阴影、渐变文字或 emoji 当图标（图标统一 Material Icons）。
- **Don't** 用弹跳 / 弹性曲线（bounce / elastic）做默认转场；退出要比进入快。