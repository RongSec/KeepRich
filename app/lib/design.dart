import 'package:flutter/material.dart';

import 'glass.dart';

/// Quiet Luxury — 记账 App 的设计系统。
///
/// 目标：功能不变，视觉重做。原则（apple-design-skill / Apple HIG）：
/// 1. 一屏一个主角：大号数字是主角，其余信息退到次级层级
/// 2. 留白与 8pt 网格，少卡片、多分组
/// 3. 语义色克制：金 = 财富，蓝 = 操作，红/绿 = 收支（国内习惯）
/// 4. 深色下所有正文 ≥ 4.5:1，触控目标 ≥ 44pt
/// 5. 数字用等宽字形（tabular figures），对齐才高级
class Design {
  Design._();

  // ------------------------------------------------------------ 色板
  static const Color ink900 = Color(0xFF08080C);
  static const Color ink850 = Color(0xFF0E0E14);
  static const Color ink800 = Color(0xFF14141B);
  static const Color ink700 = Color(0xFF1C1C25);
  static const Color ink600 = Color(0xFF262631);

  static const Color paper50 = Color(0xFFFAFAFC);
  static const Color paper100 = Color(0xFFF2F2F6);
  static const Color paper200 = Color(0xFFE8E8EF);

  static const Color gold = Color(0xFFF3CE86);
  static const Color goldDeep = Color(0xFFC79A4B);
  static const Color blue = Color(0xFF4DA3FF);
  static const Color blueDeep = Color(0xFF0062CE);
  static const Color gain = Color(0xFFFF726D); // 红：警示 / 亏损（历史命名，勿用于收支）
  static const Color loss = Color(0xFF52D49A); // 绿：通过 / 达成（历史命名，勿用于收支）

  /// 收支语义色（用户口径 2026-12-26）：收入 = 绿，支出 = 红。
  /// 记账 tab、记账列表、记一笔表单统一用这两个，不再借用 gain/loss。
  static const Color income = Color(0xFF52D49A);
  static const Color expense = Color(0xFFFF726D);

  static const Color warmWhite = Color(0xFFF7F4ED);
  static const Color warmGray = Color(0xFFA9A69E);
  static const Color slate = Color(0xFF6E6E78);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  /// 页面底：深色让星空透出（透明），浅色保持纸白。
  static Color bg(BuildContext context) =>
      isDark(context) ? Colors.transparent : paper50;
  /// 烟色玻璃面板（半透，星空隐约透出）
  static Color panel(BuildContext context) =>
      isDark(context) ? const Color(0xB8141420) : const Color(0xE6FFFFFF);
  static Color panelAlt(BuildContext context) =>
      isDark(context) ? const Color(0x99222230) : const Color(0xCCF1F1F6);
  static Color hairline(BuildContext context) => isDark(context)
      ? const Color(0x22FFFFFF)
      : const Color(0x14000000);
  static Color primaryText(BuildContext context) =>
      isDark(context) ? warmWhite : const Color(0xFF17171D);
  static Color secondaryText(BuildContext context) =>
      isDark(context) ? warmGray : const Color(0xFF60606B);
  static Color accent(BuildContext context) =>
      isDark(context) ? blue : blueDeep;
  static Color wealth(BuildContext context) =>
      isDark(context) ? gold : const Color(0xFF8A6417);

  /// 页面背景渐变：深色不是纯黑，而是带一点暖度的墨色。
  static LinearGradient pageGradient(BuildContext context) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark(context)
            ? const [Color(0xFF12121A), ink850, ink900]
            : const [Colors.white, paper50, paper100],
        stops: const [0, 0.45, 1],
      );

  // ------------------------------------------------------------ 字号
  static TextStyle display(BuildContext context, {Color? color}) =>
      TextStyle(
        fontSize: 42,
        height: 1.05,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.6,
        color: color ?? primaryText(context),
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle bigNumber(BuildContext context, {Color? color}) =>
      TextStyle(
        fontSize: 30,
        height: 1.12,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.8,
        color: color ?? primaryText(context),
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle title(BuildContext context) => TextStyle(
        fontSize: 22,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: primaryText(context),
      );

  static TextStyle subtitle(BuildContext context) => TextStyle(
        fontSize: 15,
        height: 1.35,
        color: secondaryText(context),
      );

  static TextStyle body(BuildContext context) => TextStyle(
        fontSize: 16,
        height: 1.4,
        color: primaryText(context),
      );

  static TextStyle label(BuildContext context) => TextStyle(
        fontSize: 12,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
        color: secondaryText(context),
      );

  static TextStyle caption(BuildContext context) => TextStyle(
        fontSize: 12,
        height: 1.3,
        color: secondaryText(context),
      );

  static TextStyle money(BuildContext context,
          {double size = 17, Color? color, bool bold = true}) =>
      TextStyle(
        fontSize: size,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        color: color ?? primaryText(context),
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

/// 页面底：渐变背景 + 安全区，替代普通 Scaffold 的平铺底色
class AppCanvas extends StatelessWidget {
  const AppCanvas({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(gradient: Design.pageGradient(context)),
      child: SafeArea(
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
  }
}

/// 分组标题：小号全大写 eyebrow + 可选操作
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.action,
    this.onAction,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: Design.label(context)),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(subtitle!, style: Design.caption(context)),
                ],
              ],
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

/// 高级面板：极细描边 + 柔和阴影，取代到处都是的彩色卡片
class SoftPanel extends StatelessWidget {
  const SoftPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.accent,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    // 烟色玻璃面板：半透渐变 + 1px 高光描边 + 柔和阴影 + 按压缩放
    return GlassPanel(
      padding: padding,
      accent: accent,
      onTap: onTap,
      child: child,
    );
  }
}

/// 顶部大数字 + 说明：一屏的主角
class HeroNumber extends StatelessWidget {
  const HeroNumber({
    super.key,
    required this.value,
    required this.caption,
    this.accent,
    this.footer,
  });

  final String value;
  final String caption;
  final Color? accent;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(caption.toUpperCase(), style: Design.label(context)),
        const SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: Design.display(context, color: accent),
            maxLines: 1,
          ),
        ),
        if (footer != null) ...[
          const SizedBox(height: 12),
          footer!,
        ],
      ],
    );
  }
}

/// 一组「标签 + 数值」的紧凑行
class StatLine extends StatelessWidget {
  const StatLine({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.onTap,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Expanded(child: Text(label, style: Design.subtitle(context))),
          const SizedBox(width: 12),
          Text(value, style: Design.money(context, color: valueColor)),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 18, color: Design.secondaryText(context)),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: row);
  }
}

/// 空状态：图标 + 一句说明，而不是干巴巴「暂无记录」
class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.icon, required this.title, this.detail});
  final IconData icon;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 46, horizontal: 32),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: Design.panelAlt(context),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 26, color: Design.secondaryText(context)),
          ),
          const SizedBox(height: 16),
          Text(title, style: Design.subtitle(context), textAlign: TextAlign.center),
          if (detail != null) ...[
            const SizedBox(height: 6),
            Text(detail!, style: Design.caption(context), textAlign: TextAlign.center),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ 明细弹窗

/// 弹窗里的「主角数字」块
class DetailHero extends StatelessWidget {
  const DetailHero({
    super.key,
    required this.label,
    required this.value,
    this.color,
  });
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: Design.panelAlt(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: (color ?? Design.wealth(context))
                .withValues(alpha: 0.35),
            width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: Design.label(context)),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: Design.bigNumber(context, color: color)),
          ),
        ],
      ),
    );
  }
}

/// 弹窗里的分组标题
class DetailSectionTitle extends StatelessWidget {
  const DetailSectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 14, 2, 4),
        child: Text(text.toUpperCase(), style: Design.label(context)),
      );
}

/// 弹窗里的一行：左标签、右数值
class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value, {super.key, this.color});
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: Design.subtitle(context))),
          const SizedBox(width: 12),
          Text(value,
              style: Design.money(context, size: 15, color: color)),
        ],
      ),
    );
  }
}

/// 弹窗里的口径说明条
class DetailNote extends StatelessWidget {
  const DetailNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Design.panelAlt(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Design.hairline(context), width: 0.6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline,
              size: 15, color: Design.secondaryText(context)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: Design.caption(context).copyWith(height: 1.45)),
          ),
        ],
      ),
    );
  }
}

/// 统一明细弹窗：圆角面板 + 描边 + 图标标题 + 主/次按钮
Future<void> showDetailDialog(
  BuildContext context, {
  required String title,
  required IconData icon,
  Color? iconColor,
  required List<Widget> children,
  String? primaryLabel,
  VoidCallback? onPrimary,
}) {
  final tint = iconColor ?? Design.accent(context);
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.46),
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Glass.radiusDialog),
      ),
      child: FrostedGlass(
        strong: true,
        blur: true,
        borderRadius: const BorderRadius.all(
            Radius.circular(Glass.radiusDialog)),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: _dialogContent(ctx, tint: tint, title: title, icon: icon, children: children, primaryLabel: primaryLabel, onPrimary: onPrimary),
      ),
    ),
  );
}

Widget _dialogContent(
  BuildContext ctx, {
  required Color tint,
  required String title,
  required IconData icon,
  required List<Widget> children,
  String? primaryLabel,
  VoidCallback? onPrimary,
}) {
  return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 19, color: tint),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title,
                        style: Design.title(ctx).copyWith(fontSize: 18)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    tooltip: '关闭',
                    icon: Icon(Icons.close,
                        size: 20, color: Design.secondaryText(ctx)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (primaryLabel != null && onPrimary != null)
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('关闭'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: FilledButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            onPrimary();
                          },
                          child: Text(primaryLabel),
                        ),
                      ),
                    ),
                  ],
                )
              else
                SizedBox(
                  height: 46,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('关闭'),
                  ),
                ),
            ],
          ),
      );
}
