import 'package:flutter/widgets.dart';

/// 让 HomePage 内的 tab 页面（总览等）直接切换外壳 tab。
///
/// 背景：/overview、/future、/bookkeeping、/settings 是「同一个 HomePage 外壳 +
/// 不同初始 tab」。壳内跳转如果走 `context.push('/future')`，会再压一个新
/// HomePage 路由（还带返回箭头），页面 Scaffold 都是透明的，转场时新旧两页叠在
/// 一起（重叠/重影）。通过本 InheritedWidget 调用外壳的 `switchTab` 只切
/// IndexedStack 下标，不新增路由。
class HomeShell extends InheritedWidget {
  const HomeShell({
    super.key,
    required this.switchTab,
    required super.child,
  });

  /// tab 下标：0 总览 / 1 未来 / 2 记账 / 3 设置（与 HomePage.tab 一致）
  final ValueChanged<int> switchTab;

  static HomeShell? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HomeShell>();

  @override
  bool updateShouldNotify(HomeShell oldWidget) => false;
}