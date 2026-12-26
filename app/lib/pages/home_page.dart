import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'bookkeeping_page.dart';
import 'future_finance_page.dart';
import 'overview_page.dart';
import 'settings_page.dart';
import '../design.dart';
import '../home_shell.dart';
import '../glass.dart';
import '../services/api.dart';
import '../services/notify.dart';
import '../services/updater.dart';
import '../theme.dart';
import '../widgets/sync_status_banner.dart';
import '../widgets/update_banner.dart';
import '../services/data_bus.dart';

class HomePage extends StatefulWidget {
  final int tab;
  const HomePage({super.key, this.tab = 0});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  /// tab 切换的淡入 + 轻上浮（保活 IndexedStack，不销毁页面状态）
  late final AnimationController _tabCtrl = AnimationController(
    vsync: this,
    duration: Motion.slow,
    value: 1,
  );
  late final Animation<double> _tabCurve =
      CurvedAnimation(parent: _tabCtrl, curve: Motion.easeOut);

  void _switchTab(int i) {
    if (i == _index) return;
    setState(() => _index = i);
    if (!Motion.reduced(context)) _tabCtrl.forward(from: 0);
  }

  void _onDataChanged() {
    if (mounted) _loadWorryFree();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    dataVersion.removeListener(_onDataChanged);
    super.dispose();
  }

  late int _index = widget.tab;
  double _worryFreePersonal = 0;
  double _worryFreeFamily = 0;
  bool _loadingWorry = true;

  @override
  void initState() {
    super.initState();
    dataVersion.addListener(_onDataChanged);
    _loadWorryFree();
    // 启动静默检查在线更新（延迟 2s 让首屏先渲染）
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) UpdaterService.checkAndPrompt(context);
    });
  }

  @override
  void didUpdateWidget(covariant HomePage old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      _index = widget.tab;
      _tabCtrl.value = 1;
      // tab 切换时刷新无顾虑单笔
      _loadWorryFree();
    }
  }

  /// 刷新无顾虑单笔（供外部调用）
  void refreshWorryFree() {
    _loadWorryFree();
  }

  Future<void> _loadWorryFree() async {
    if (!mounted) return;
    setState(() => _loadingWorry = true);
    // 个人 / 家庭两个 overview 并发发出（以前串行，等于多等一个 RTT）；
    // 命中本地快照时两边都是即刻返回。
    final personalF = ApiClient.instance.overview(scope: 'personal');
    final familyF = ApiClient.instance.overview(scope: 'family');
    double personal = 0;
    double family = 0;
    try {
      final p = await personalF;
      if (p.ok && p.data != null) personal = p.data!.worryFreePerBuy;
    } catch (_) {}
    try {
      final f = await familyF;
      if (f.ok && f.data != null) family = f.data!.worryFreePerBuy;
    } catch (_) {}
    if (mounted) {
      setState(() {
        _worryFreePersonal = personal;
        _worryFreeFamily = family;
        _loadingWorry = false;
      });
    }
  }

  // 每次 build 新建页面实例：Flutter 对「同一个 widget 实例」会跳过子级重建，
  // static const 的页面在主题切换后颜色不刷新（状态由 Element 保留，不受影响）。
  List<Widget> get _pages => [
        OverviewPage(),
        FutureFinancePage(),
        BookkeepingPage(),
        SettingsPage(),
      ];

  @override
  Widget build(BuildContext context) {
    // 壳内 tab 页（总览等）通过 HomeShell.switchTab 切 tab，不再 push 新路由。
    return HomeShell(
      switchTab: _switchTab,
      child: LayoutBuilder(
        builder: (ctx, c) {
          final isWide = c.maxWidth >= 720;
          if (isWide) {
            return _wideLayout(context, c);
          }
          return _narrowLayout(context);
        },
      ),
    );
  }

  // ===== 宽屏：玻璃侧栏 =====
  Widget _wideLayout(BuildContext context, BoxConstraints c) {
    final rail = NavigationRail(
      extended: c.maxWidth >= 1024,
      selectedIndex: _index,
      onDestinationSelected: _switchTab,
      backgroundColor: Colors.transparent,
      indicatorColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
      labelType: c.maxWidth >= 1024
          ? NavigationRailLabelType.none
          : NavigationRailLabelType.all,
      destinations: const [
        NavigationRailDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: Text('总览')),
        NavigationRailDestination(
            icon: Icon(Icons.savings_outlined),
            selectedIcon: Icon(Icons.savings),
            label: Text('未来')),
        NavigationRailDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: Text('记账')),
        NavigationRailDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: Text('设置')),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Row(
        children: [
          FrostedGlass(
            strong: true,
            borderRadius: const BorderRadius.all(Radius.circular(Glass.radiusNav)),
            shadows: const [],
            blur: true,
            child: rail,
          ),
          // IndexedStack 保活：切换 tab 不销毁页面状态
          // 顶部提示条（更新提示 / 云端同步失败）必须避开系统状态栏，
          // 否则文案会被系统时间压住（QA 复核 P2）。
          Expanded(
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  const WebUpdateBanner(),
                  const SyncStatusBanner(),
                  Expanded(
                    child: _tabFade(
                      IndexedStack(
                        index: _index,
                        children: _pages,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// tab 切换时的淡入 + 轻上浮（只动 opacity / transform）
  Widget _tabFade(Widget child) {
    if (Motion.reduced(context)) return child;
    return FadeTransition(
      opacity: _tabCurve,
      child: AnimatedBuilder(
        animation: _tabCurve,
        child: child,
        builder: (ctx, c) => Transform.translate(
          offset: Offset(0, 6 * (1 - _tabCurve.value)),
          child: c,
        ),
      ),
    );
  }

  // ===== 窄屏：悬浮玻璃底栏 + 中心无顾虑单笔球 =====
  Widget _narrowLayout(BuildContext context) {
    final unreadCount = context.watch<NotifyService>().unreadCount;
    return Scaffold(
      // 深色透明：星空从底栏后方透出（玻璃模糊的就是星空）；浅色为纸白
      backgroundColor: AppTheme.scaffoldBg,
      // 顶部提示条必须避开系统状态栏（QA 复核 P2）：SafeArea 扣掉 top padding。
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const WebUpdateBanner(),
            const SyncStatusBanner(),
            Expanded(
              child: _tabFade(
                IndexedStack(
                  index: _index,
                  children: _pages,
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _BottomNavWithBall(
        index: _index,
        worryFreePersonal: _worryFreePersonal,
        worryFreeFamily: _worryFreeFamily,
        loading: _loadingWorry,
        unreadCount: unreadCount,
        onTap: (i) {
          _switchTab(i);
          // 切换到任何 tab 时都刷新无顾虑单笔
          _loadWorryFree();
        },
        onBallTap: () {
          // 点击无顾虑单笔球跳转总览
          _switchTab(0);
          _loadWorryFree();
        },
      ),
    );
  }
}

/// 悬浮磨砂玻璃底部导航 + 中心「无顾虑单笔」蓝玻璃球。
/// 选中指示器是一块滑动玻璃胶囊（AnimatedAlign），只动 transform / opacity。
class _BottomNavWithBall extends StatelessWidget {
  final int index;
  final double worryFreePersonal;
  final double worryFreeFamily;
  final bool loading;
  final int unreadCount;
  final ValueChanged<int> onTap;
  final VoidCallback onBallTap;
  const _BottomNavWithBall({
    required this.index,
    required this.worryFreePersonal,
    required this.worryFreeFamily,
    required this.loading,
    required this.unreadCount,
    required this.onTap,
    required this.onBallTap,
  });

  /// tab 下标 → 指示胶囊在 5 等分槽位里的对齐 x（0 总览 / 1 未来 / 2 中间球 / 3 记账 / 4 设置）
  static const List<double> _slotAlign = [-1.0, -0.5, 0.5, 1.0];

  @override
  Widget build(BuildContext context) {
    final align = _slotAlign[index.clamp(0, 3)];
    return SizedBox(
      height: 96,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          // 悬浮玻璃胶囊
          Positioned(
            left: 16,
            right: 16,
            bottom: 12,
            height: 64,
            child: FrostedGlass(
              strong: true,
              borderRadius: BorderRadius.circular(Glass.radiusNav),
              child: Stack(
                children: [
                  // 选中指示器：滑动的玻璃胶囊
                  AnimatedAlign(
                    alignment: Alignment(align, 0),
                    duration: Motion.of(context, Motion.nav),
                    curve: Motion.easeOut,
                    child: FractionallySizedBox(
                      widthFactor: 0.2,
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 9),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.26),
                                Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.10),
                              ],
                            ),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.32),
                              width: 0.8,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                          child: _navItem(context, 0, Icons.dashboard_outlined,
                              Icons.dashboard, '总览')),
                      Expanded(
                          child: _navItem(context, 1, Icons.savings_outlined,
                              Icons.savings, '未来')),
                      const Spacer(), // 中间球位置
                      Expanded(
                          child: _navItem(context, 2, Icons.receipt_long_outlined,
                              Icons.receipt_long, '记账')),
                      Expanded(
                          child: _navItem(context, 3, Icons.settings_outlined,
                              Icons.settings, '设置',
                              badge: unreadCount)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // 中心蓝玻璃球（外圈磨砂玻璃环 + 内芯蓝色渐变）
          Positioned(
            top: 2,
            left: 0,
            right: 0,
            child: Center(
              child: PressableScale(
                onTap: onBallTap,
                scale: 0.93,
                child: FrostedGlass(
                  borderRadius: const BorderRadius.all(Radius.circular(40)),
                  tint: Glass.tintOf(context, strong: true).withValues(alpha: 0.55),
                  shadows: Glass.shadowOf(context),
                  padding: const EdgeInsets.all(8),
                  child: _Ball(
                      worryFreePersonal: worryFreePersonal,
                      worryFreeFamily: worryFreeFamily,
                      loading: loading),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(BuildContext context, int i, IconData icon,
      IconData activeIcon, String label,
      {int badge = 0}) {
    final selected = index == i;
    final scheme = Theme.of(context).colorScheme;
    final active = Design.isDark(context) ? const Color(0xFF7CC0FF) : scheme.primary;
    final idle = Glass.dimTextOf(context);
    final dur = Motion.of(context, Motion.base);
    return PressableScale(
      onTap: () => onTap(i),
      scale: 0.94,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: SizedBox(
          height: 64,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedScale(
                    scale: selected ? 1.08 : 1.0,
                    duration: dur,
                    curve: Motion.standard,
                    child: Icon(selected ? activeIcon : icon,
                        size: 23, color: selected ? active : idle),
                  ),
                  if (badge > 0)
                    Positioned(
                      right: -9,
                      top: -5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        constraints: const BoxConstraints(minWidth: 14),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w600),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              AnimatedDefaultTextStyle(
                duration: dur,
                curve: Motion.standard,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.1,
                  color: selected ? active : idle,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
                child: Text(label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 中心圆球 - 显示无顾虑单笔（个人+家庭）
class _Ball extends StatelessWidget {
  final double worryFreePersonal;
  final double worryFreeFamily;
  final bool loading;
  const _Ball(
      {required this.worryFreePersonal,
      required this.worryFreeFamily,
      required this.loading});

  String _formatAmount(double v) {
    if (v >= 100000000) {
      return '${(v / 100000000).toStringAsFixed(v >= 1000000000 ? 0 : 1)}亿';
    } else if (v >= 10000) {
      return '${(v / 10000).toStringAsFixed(v >= 100000 ? 0 : 1)}万';
    }
    return v.toStringAsFixed(0);
  }

  @override
  Widget build(BuildContext context) {
    const ink = Colors.white;
    return Tooltip(
      message: '个人最大单笔消费：${NumberFormat('#,##0.00').format(worryFreePersonal)} 元\n'
          '家庭最大单笔消费：${NumberFormat('#,##0.00').format(worryFreeFamily)} 元\n点击进入总览',
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(
            colors: [Color(0xFF4FA8FF), Color(0xFF0A84FF), Color(0xFF0062CE)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(color: const Color(0x66FFFFFF), width: 0.8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: loading
            ? const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.flash_on, color: ink, size: 14),
                  SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.5, color: ink)),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 个人
                  Text(
                    _formatAmount(worryFreePersonal),
                    style: const TextStyle(
                        color: ink, fontSize: 10, fontWeight: FontWeight.w700),
                  ),
                  // 分隔线
                  Container(
                    width: 28,
                    height: 1,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    color: ink.withValues(alpha: 0.28),
                  ),
                  // 家庭
                  Text(
                    _formatAmount(worryFreeFamily),
                    style: const TextStyle(
                        color: const Color(0xE6FFFFFF),
                        fontSize: 10,
                        fontWeight: FontWeight.w700),
                  ),
                  const Text(
                    '元/笔',
                    style: TextStyle(color: Color(0x992A1D04), fontSize: 7),
                  ),
                ],
              ),
      ),
    );
  }
}
