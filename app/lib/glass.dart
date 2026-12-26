import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'design.dart';
import 'widgets/hourglass_sand.dart';

/// 星夜玻璃（Starlit Glass）设计系统的玻璃与动效令牌。
///
/// 规则（用户口径，见 `.impeccable/surfaces/app-lib-design-dart.md`）：
/// - 真磨砂（BackdropFilter）只用于浮层：顶栏、底栏 / 侧栏、sheet、dialog、登录卡、悬浮球；
/// - 正文卡片用「烟色玻璃」：半透渐变 + 1px 高光描边 + 柔和外阴影，不逐卡模糊；
/// - 动效只动 transform / opacity；`MediaQuery.disableAnimationsOf(context)` 为真时
///   位移与缩放全部关掉，只保留颜色 / 透明度变化。
class Glass {
  Glass._();

  // ------------------------------------------------------------ 模糊 / 饱和
  /// 磨砂模糊半径（用户 token：blur 20–24px）
  static const double blurSigma = 22;

  /// 饱和系数（用户 token：saturate(180%)）
  static const double saturation = 1.8;

  /// 饱和度矩阵（s = 1.8）
  static const List<double> _saturateMatrix = <double>[
    1.62992, -0.57216, -0.05776, 0, 0, //
    -0.17008, 1.22784, -0.05776, 0, 0, //
    -0.17008, -0.57216, 1.74224, 0, 0, //
    0, 0, 0, 1, 0, //
  ];

  /// 磨砂滤镜：先 blur 再提饱和（失败时退回纯 blur 由平台兜底）
  static ui.ImageFilter get blurFilter => ui.ImageFilter.compose(
        outer: const ColorFilter.matrix(_saturateMatrix),
        inner: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
      );

  // ------------------------------------------------------------ 圆角
  static const double radiusPanel = 20;
  static const double radiusControl = 14;
  static const double radiusSheet = 26;
  static const double radiusDialog = 26;
  static const double radiusNav = 32;

  // ------------------------------------------------------------ 玻璃色（深浅两套）
  /// 深色浮层玻璃底色（半透墨色）
  static const Color darkTint = Color(0xA612121C); // 65%
  static const Color darkTintStrong = Color(0xC212121C); // 76%（顶栏 / 弹窗）
  static const Color lightTint = Color(0xB8FFFFFF); // 72%
  static const Color lightTintStrong = Color(0xD9FFFFFF); // 85%

  static Color tintOf(BuildContext context, {bool strong = false}) =>
      Design.isDark(context)
          ? (strong ? darkTintStrong : darkTint)
          : (strong ? lightTintStrong : lightTint);

  /// 玻璃描边（1px，白 16% / 黑 8%）
  static Color borderOf(BuildContext context) => Design.isDark(context)
      ? const Color(0x2EFFFFFF)
      : const Color(0x14000000);

  /// 高光描边渐变的亮端（顶部偏左）
  static Color highlightOf(BuildContext context) => Design.isDark(context)
      ? const Color(0x59FFFFFF) // 35%
      : const Color(0xCCFFFFFF); // 80%

  /// 玻璃上的主文字（浮层里始终高对比）
  static Color textOf(BuildContext context) =>
      Design.isDark(context) ? const Color(0xFFF7F4ED) : const Color(0xFF17171D);

  /// 玻璃上的次文字
  static Color dimTextOf(BuildContext context) => Design.isDark(context)
      ? const Color(0xCCB9B6AE) // 80% 暖灰，≥4.5:1 on darkTint
      : const Color(0xFF5C5C68);

  /// 浮层外阴影（柔和、带偏移，不是零偏移光环）
  static List<BoxShadow> shadowOf(BuildContext context) => Design.isDark(context)
      ? [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.46),
            blurRadius: 30,
            offset: const Offset(0, 14),
          ),
        ]
      : [
          BoxShadow(
            color: const Color(0xFF1A1A2E).withValues(alpha: 0.10),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ];

  /// 烟色玻璃面板渐变（正文卡片，不模糊）
  static List<Color> panelGradient(BuildContext context) => Design.isDark(context)
      ? const [Color(0xCC1D1D29), Color(0xB312121B)] // 80% → 70%
      : const [Color(0xF2FFFFFF), Color(0xE8F6F6FA)];

  /// 烟色玻璃次级块（面板内的条 / 胶囊）
  static List<Color> insetGradient(BuildContext context) => Design.isDark(context)
      ? const [Color(0x661E1E2B), Color(0x4D14141E)]
      : const [Color(0x99FFFFFF), Color(0x66EFEFF4)];
}

/// 动效令牌：一次只动 transform / opacity；系统关闭动画时全部退化为即时。
class Motion {
  Motion._();

  static const Duration fast = Duration(milliseconds: 120);
  static const Duration base = Duration(milliseconds: 200);
  static const Duration slow = Duration(milliseconds: 320);
  static const Duration nav = Duration(milliseconds: 260);
  static const Duration overlay = Duration(milliseconds: 340);

  /// 自然减速（exponential ease-out）
  static const Curve easeOut = Cubic(0.16, 1, 0.3, 1);
  static const Curve standard = Curves.easeOutCubic;

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;
}

/// 玻璃描边画笔：顶部亮、底部暗的 1px 渐变描边 + 顶部细高光。
class _GlassBorderPainter extends CustomPainter {
  const _GlassBorderPainter({
    required this.radius,
    required this.highlight,
    required this.shadowEdge,
  });

  final double radius;
  final Color highlight;
  final Color shadowEdge;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1 || size.height <= 1) return;
    final rect = Offset.zero & size;
    // 圆角不得超过最短边的一半，否则 RRect 断言失败（小尺寸 / 胶囊 / 正圆都要兜住）
    final safeRadius = radius.clamp(0.0, (size.shortestSide - 1) / 2);
    final rrect = RRect.fromRectAndRadius(
        rect.deflate(0.5), Radius.circular(safeRadius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [highlight, shadowEdge],
        stops: const [0.0, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _GlassBorderPainter old) =>
      old.radius != radius ||
      old.highlight != highlight ||
      old.shadowEdge != shadowEdge;
}

/// 玻璃边框 + 顶部光泽（叠在内容之上，不拦截点击）。
class _GlassFinish extends StatelessWidget {
  const _GlassFinish({required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _GlassBorderPainter(
          radius: radius,
          highlight: Glass.highlightOf(context),
          shadowEdge: Glass.borderOf(context),
        ),
        child: SizedBox.expand(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.34, 0.35, 1.0],
                colors: Design.isDark(context)
                    ? const [
                        Color(0x14FFFFFF),
                        Color(0x00FFFFFF),
                        Color(0x00FFFFFF),
                        Color(0x14000000),
                      ]
                    : const [
                        Color(0x80FFFFFF),
                        Color(0x00FFFFFF),
                        Color(0x00FFFFFF),
                        Color(0x08000000),
                      ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 真磨砂玻璃浮层（BackdropFilter + 半透底 + 1px 高光描边 + 柔和阴影）。
class FrostedGlass extends StatelessWidget {
  const FrostedGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(Glass.radiusPanel)),
    this.padding,
    this.blur = true,
    this.strong = false,
    this.tint,
    this.shadows,
    this.width,
    this.height,
    this.borderRadiusTopOnly = false,
    this.borderRadiusBottomOnly = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool blur;
  final bool strong;
  final Color? tint;
  final List<BoxShadow>? shadows;
  final double? width;
  final double? height;

  /// 顶部圆角、底部直角（用于底部弹层）
  final bool borderRadiusTopOnly;

  /// 底部圆角、顶部直角
  final bool borderRadiusBottomOnly;

  BorderRadius get _effectiveRadius {
    if (borderRadiusTopOnly) {
      return BorderRadius.vertical(top: Radius.circular(borderRadius.topLeft.x));
    }
    if (borderRadiusBottomOnly) {
      return BorderRadius.vertical(
          bottom: Radius.circular(borderRadius.bottomLeft.x));
    }
    return borderRadius;
  }

  @override
  Widget build(BuildContext context) {
    final radius = _effectiveRadius;
    final r = radius.topLeft.x;
    final bg = tint ?? Glass.tintOf(context, strong: strong);
    Widget core = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
      ),
      padding: padding,
      child: child,
    );
    if (blur) {
      core = BackdropFilter(
        filter: Glass.blurFilter,
        child: core,
      );
    }
    core = ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          core,
          Positioned.fill(child: _GlassFinish(radius: r)),
        ],
      ),
    );
    final sh = shadows ?? Glass.shadowOf(context);
    return Container(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: sh),
      child: core,
    );
  }
}

/// 烟色玻璃面板：半透渐变 + 1px 高光描边 + 柔和阴影，不做逐卡 BackdropFilter。
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(Glass.radiusPanel)),
    this.padding,
    this.accent,
    this.onTap,
    this.shadows,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? accent;
  final VoidCallback? onTap;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final r = borderRadius.topLeft.x;
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: Glass.panelGradient(context),
        ),
        borderRadius: borderRadius,
        border: accent == null
            ? null
            : Border.all(color: accent!.withValues(alpha: 0.55), width: 1),
        boxShadow: shadows ?? Glass.shadowOf(context),
      ),
      child: child,
    );
    // 内层：高光描边 + 顶部光泽（裁到圆角内）
    final finished = ClipRRect(
      borderRadius: borderRadius,
      child: Stack(
        children: [
          content,
          Positioned.fill(child: _GlassFinish(radius: r)),
        ],
      ),
    );
    if (onTap == null) return finished;
    return PressableScale(
      onTap: onTap,
      borderRadius: borderRadius,
      child: finished,
    );
  }
}

/// 按压缩放：按下 0.97，松开 / 取消回弹。只观察指针，不抢手势竞技场，
/// 孩子里的 InkWell / GestureDetector 照常工作；系统关闭动画时不动。
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.97,
    this.borderRadius,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final BorderRadius? borderRadius;
  final bool enabled;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _set(bool v) {
    if (!widget.enabled || _pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context) || !widget.enabled;
    Widget child = AnimatedScale(
      scale: _pressed && !reduced ? widget.scale : 1.0,
      duration: reduced ? Duration.zero : Motion.fast,
      curve: Motion.standard,
      child: widget.child,
    );
    if (widget.onTap != null) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: child,
      );
    }
    if (widget.borderRadius != null) {
      child = ClipRRect(borderRadius: widget.borderRadius!, child: child);
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: child,
    );
  }
}

/// 首屏 / 分组交错入场：淡入 + 8px 上浮，只播一次。
/// 超过上限后的延迟被截断（总延迟 ≤ 240ms），不会让人等。
class StaggeredAppear extends StatefulWidget {
  const StaggeredAppear({
    super.key,
    required this.child,
    this.index = 0,
    this.step = const Duration(milliseconds: 45),
    this.maxDelay = const Duration(milliseconds: 220),
    this.offsetY = 10,
    this.scaleFrom = 1,
  });

  final Widget child;
  final int index;
  final Duration step;
  final Duration maxDelay;
  final double offsetY;

  /// 入场起始缩放（1 = 不缩放；登录卡 / 注册卡用 0.96 做轻微「浮起」）。
  final double scaleFrom;

  @override
  State<StaggeredAppear> createState() => _StaggeredAppearState();
}

class _StaggeredAppearState extends State<StaggeredAppear>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  late Animation<double> _curve = const AlwaysStoppedAnimation<double>(1);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.reduced(context)) {
      _curve = const AlwaysStoppedAnimation<double>(1);
      _c.value = 1;
      return;
    }
    // 延迟直接并进同一条控制器的时长（Interval 曲线），不再用 Future.delayed：
    // 少一个计时器，组件销毁时也不会留下待处理的 Timer。
    var delay = widget.step * widget.index;
    if (delay > widget.maxDelay) delay = widget.maxDelay;
    final total = delay + Motion.slow;
    _c.duration = total;
    _curve = CurvedAnimation(
      parent: _c,
      curve: Interval(
        delay.inMilliseconds / total.inMilliseconds,
        1,
        curve: Motion.easeOut,
      ),
    );
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dy = Motion.reduced(context) ? 0.0 : widget.offsetY;
    final from = widget.scaleFrom;
    return FadeTransition(
      opacity: _curve,
      child: AnimatedBuilder(
        animation: _curve,
        child: widget.child,
        builder: (ctx, child) {
          Widget out = Transform.translate(
            offset: Offset(0, dy * (1 - _curve.value)),
            child: child,
          );
          if (from != 1) {
            out = Transform.scale(
              scale: from + (1 - from) * _curve.value,
              child: out,
            );
          }
          return out;
        },
      ),
    );
  }
}

/// 骨架屏容器：首次无本地缓存时替代转圈加载。
/// 内部所有 [SkeletonBox] 共享同一个 1.4s 循环的微光动画（只动渐变位置）；
/// 系统关闭动画时占位条静态显示。
class GlassSkeleton extends StatefulWidget {
  const GlassSkeleton({super.key, required this.child});

  final Widget child;

  @override
  State<GlassSkeleton> createState() => _GlassSkeletonState();
}

class _GlassSkeletonState extends State<GlassSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SkeletonScope(animation: _c, child: widget.child);
  }
}

class _SkeletonScope extends InheritedWidget {
  const _SkeletonScope({required this.animation, required super.child});

  final Animation<double> animation;

  @override
  bool updateShouldNotify(_SkeletonScope oldWidget) =>
      oldWidget.animation != animation;

  static Animation<double>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SkeletonScope>()?.animation;
}

/// 单根骨架占位条：烟色玻璃底 + 微光扫过；不放在 [GlassSkeleton] 里时静态。
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 14,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Design.isDark(context);
    final base = dark ? const Color(0x1FFFFFFF) : const Color(0x12000000);
    final hi = dark ? const Color(0x3DFFFFFF) : const Color(0x2E000000);
    final anim = _SkeletonScope.maybeOf(context);

    Widget bar(double t) {
      // 微光带宽度约 0.7 个对齐单位，从左外侧扫到右外侧
      final begin = -1.35 + 2.7 * t;
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: anim == null ? base : null,
          gradient: anim == null
              ? null
              : LinearGradient(
                  begin: Alignment(begin, 0),
                  end: Alignment(begin + 0.7, 0),
                  colors: [base, hi, base],
                ),
        ),
      );
    }

    return SizedBox(
      width: width,
      height: height,
      child: anim == null
          ? bar(0)
          : AnimatedBuilder(
              animation: anim,
              builder: (_, __) => bar(Curves.easeInOut.transform(anim.value)),
            ),
    );
  }
}

/// 数字滚动：值变化时从上一次的数字平滑滚到新值（等宽数字）。
/// 系统关闭动画时直接显示终值。
class CountUpText extends StatelessWidget {
  const CountUpText(
    this.value, {
    super.key,
    required this.formatter,
    required this.style,
    this.duration = const Duration(milliseconds: 560),
    this.textAlign,
    this.maxLines = 1,
  });

  final double value;
  final String Function(double) formatter;
  final TextStyle style;
  final Duration duration;
  final TextAlign? textAlign;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) {
      return Text(formatter(value),
          style: style, textAlign: textAlign, maxLines: maxLines);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value),
      duration: duration,
      curve: Motion.easeOut,
      builder: (_, v, __) => Text(
        formatter(v),
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
      ),
    );
  }
}

/// 玻璃顶栏（替代 AppBar）：磨砂底 + 底部发丝线 + SafeArea 状态栏留白。
/// 签名与常用 AppBar 参数对齐，页面只需把 `AppBar(` 换成 `GlassAppBar(`。
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({
    super.key,
    this.title,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.titleSpacing = 16,
    this.bottom,
    this.backgroundColor,
    this.foregroundColor,
    this.elevation,
  });

  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final bool? centerTitle;
  final double titleSpacing;
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;

  /// 兼容 AppBar 旧参数：仅用于前景色；玻璃顶栏本身无阴影
  final Color? foregroundColor;
  final double? elevation;

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final dark = Design.isDark(context);
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final Widget? lead = leading ??
        (automaticallyImplyLeading && canPop
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.maybePop(context),
              )
            : null);
    final textStyle = TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      color: foregroundColor ?? Glass.textOf(context),
      height: 1.2,
    );
    final titleWidget = title == null
        ? null
        : DefaultTextStyle(style: textStyle, child: title!);
    final row = SizedBox(
      height: kToolbarHeight,
      child: NavigationToolbar(
        leading: lead,
        middle: titleWidget,
        trailing: actions == null || actions!.isEmpty
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: actions!),
        centerMiddle: centerTitle ?? false,
        middleSpacing: titleSpacing,
      ),
    );
    return ClipRect(
      child: BackdropFilter(
        filter: Glass.blurFilter,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor ??
                (dark
                    ? const Color(0x8F0E0E16) // 56% 墨色，星空透出
                    : const Color(0xB8F4F4F8)),
            border: Border(
              bottom: BorderSide(
                color: dark ? const Color(0x1FFFFFFF) : const Color(0x14000000),
                width: 0.6,
              ),
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                row,
                if (bottom != null) bottom!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 玻璃底部弹层（替代 showModalBottomSheet）：真磨砂 + 顶部圆角 + 顶部把手。
Future<T?> showGlassSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool handle = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (ctx) {
      final maxH = MediaQuery.sizeOf(ctx).height * 0.92;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: FrostedGlass(
          strong: true,
          borderRadiusTopOnly: true,
          borderRadius: const BorderRadius.vertical(
              top: Radius.circular(Glass.radiusSheet)),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (handle) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Glass.dimTextOf(ctx).withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
                Flexible(child: builder(ctx)),
              ],
            ),
          ),
        ),
      );
    },
  );
}
/// 顶栏用的「家庭 / 个人」玻璃分段开关（紧凑、单行）。
/// 不用 Material SegmentedButton：它在 AppBar 尾部会被压到 ~110px 导致「家庭」折行。
class GlassScopeToggle extends StatelessWidget {
  const GlassScopeToggle({
    super.key,
    required this.scope,
    required this.onChanged,
  });

  /// 'family' | 'personal'
  final String scope;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = Design.isDark(context);
    Widget seg(String value, String label) {
      final on = scope == value;
      return PressableScale(
        scale: 0.94,
        onTap: () {
          if (on) return;
          onChanged(value);
        },
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          curve: Motion.standard,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? const Color(0xFF1476E8) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.1,
              fontWeight: FontWeight.w600,
              color: on ? Colors.white : Design.secondaryText(context),
            ),
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      label: '查看范围',
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: dark ? const Color(0x2EFFFFFF) : const Color(0x0F000000),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: dark ? const Color(0x24FFFFFF) : const Color(0x14000000),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [seg('family', '家庭'), seg('personal', '个人')],
        ),
      ),
    );
  }
}


/// 推入式子页的**不透明衬底**：深色模式下自带一份星空底（与全局背景同参），
/// 浅色模式铺实底色。
///
/// 为什么需要：全局星空画在 Navigator 之外，页面 Scaffold 本身透明。
/// 路由转场时新旧两页同时可见，透明页面会互相透出（重影 / 旧页残留在新页上）。
/// 子页自带不透明衬底后，滑入转场可以干净地盖住上一页，星夜观感不变。
class GlassRouteBackdrop extends StatelessWidget {
  const GlassRouteBackdrop({
    super.key,
    required this.child,
    this.dimmed = true,
  });

  final Widget child;

  /// 星空是否按「已登录变淡」口径渲染。已登录页（壳 tab + 子页）用 true，
  /// 与全局背景 `HourglassSandBackground(dimmed: auth.isLoggedIn)` 一致；
  /// 登录 / 注册页（未登录）传 false，保持饱满星空、切页时不闪。
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    if (!Design.isDark(context)) {
      return ColoredBox(color: Design.bg(context), child: child);
    }
    return ColoredBox(
      color: const Color(0xFF0A0A10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          HourglassSandBackground(dimmed: dimmed),
          child,
        ],
      ),
    );
  }
}


/// `Navigator.push` 用的玻璃子页路由：与 GoRouter 的 `_glassSubPage` 同一套
/// 转场（不透明星空衬底 + 8% 位移滑入，280ms ease-out）。
///
/// 只滑入、**不做淡入**：新页一开始就完全不透明盖住旧页；任何 <1 的透明度
/// （早年曾是 0.92→1）都会让旧页内容（尤其弹窗）透过新页看到 8% 的残影。
Route<T> glassRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (_, __, ___) => GlassRouteBackdrop(child: page),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      final slide = Tween<Offset>(
        begin: const Offset(0.08, 0),
        end: Offset.zero,
      )
          .chain(CurveTween(curve: const Cubic(0.16, 1.0, 0.30, 1.0)))
          .animate(animation);
      return SlideTransition(position: slide, child: child);
    },
  );
}
