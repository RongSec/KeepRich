import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design.dart';
import '../glass.dart';
import '../home_shell.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/api_cache.dart';
import '../services/home_widget_service.dart';
import '../theme.dart';
import '../services/data_bus.dart';

class OverviewPage extends StatefulWidget {
  const OverviewPage({super.key});
  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage>
    with WidgetsBindingObserver {
  void _onDataChanged() {
    if (mounted) _load();
  }

  /// 跨月准时刷新：不加这个只能等用户切后台再回来才换月
  void _scheduleMonthTick() {
    _monthTimer?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1, 1);
    var wait = next.difference(now);
    if (wait.isNegative) wait = const Duration(minutes: 1);
    _monthTimer = Timer(wait + const Duration(seconds: 2), () {
      _loadedMonth = _monthKey(DateTime.now());
      _load();
      _scheduleMonthTick();
    });
  }

  @override
  void dispose() {
    _monthTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    dataVersion.removeListener(_onDataChanged);
    super.dispose();
  }

  bool _loading = true;
  OverviewData? _ov;
  String _scope = 'personal';
  String? _error;
  /// 当前显示的是本地缓存（后台正在同步）
  bool _fromCache = false;
  /// 上次加载时所属的月份（年-月），用于跨月自动切换
  String _loadedMonth = _monthKey(DateTime.now());
  /// 每月 1 日 00:00 的定时器：App 一直开着也要准时换成新月份口径
  Timer? _monthTimer;

  static String _monthKey(DateTime d) => '${d.year}-${d.month}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    dataVersion.addListener(_onDataChanged);
    _scheduleMonthTick();
    _initScope();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台时若已经跨月：本月可消费/本月已花等必须按新月份重算
    if (state == AppLifecycleState.resumed &&
        _monthKey(DateTime.now()) != _loadedMonth) {
      _loadedMonth = _monthKey(DateTime.now());
      _load();
    }
  }

  /// 上次看的是家庭还是个人（同步提速：下次启动直接用它渲染缓存，不等 /family）
  static const String _kScopeKey = 'overview_scope';

  /// 有家庭的用户默认看家庭范围（用户反馈）；无家庭保持个人。
  /// 已保存过范围：立刻用本地缓存渲染，不再等 /family 往返。
  Future<void> _initScope() async {
    String? saved;
    try {
      final p = await SharedPreferences.getInstance();
      saved = p.getString(_kScopeKey);
    } catch (_) {}
    if (!mounted) return;
    if (saved == 'family' || saved == 'personal') {
      _scope = saved!;
      unawaited(_load());
      return;
    }
    final r = await ApiClient.instance.getFamily();
    if (mounted && r.ok && r.data != null) {
      setState(() => _scope = 'family');
    }
    _load();
  }

  Future<void> _saveScope(String s) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kScopeKey, s);
    } catch (_) {}
  }

  Future<void> _load() async {
    // 本地优先：先秒显缓存，网络同步放后台（HIG Loading：show something as soon as possible）
    final cached = await ApiCache.instance.read<OverviewData>(
      ApiCache.keyFor('/overview', {'scope': _scope}),
      (d) => OverviewData.fromJson(d as Map<String, dynamic>),
    );
    if (!mounted) return;
    if (cached != null && cached.ok && cached.data != null) {
      setState(() {
        _ov = cached.data;
        _fromCache = true;
        _loading = false;
        _error = null;
      });
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    var r = await ApiClient.instance.overview(scope: _scope);
    if (!mounted) return;
    if (!r.ok) {
      // 先自动重试一次：多半是 token 刚换新 / 网络抖动，
      // 直接停在错误页会让用户以为「指纹登录没生效」。
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
      r = await ApiClient.instance.overview(scope: _scope);
      if (!mounted) return;
    }
    if (!r.ok) {
      setState(() {
        _error = r.message;
        _loading = false;
      });
      return;
    }
    setState(() {
      _ov = r.data;
      _fromCache = false;
      _loading = false;
    });
    // 同步桌面小卡片（失败不影响主流程，服务内部已兜底）。
    // 卡片显示「剩余可消费 / 当月已消费」，家庭/个人两口径都写入，
    // 卡片上切换范围时原生侧换 key 读取，因此这里顺带取另一口径的数据。
    final ov = r.data;
    if (ov != null) {
      final other = _scope == 'family' ? 'personal' : 'family';
      ApiClient.instance.overview(scope: other).then((orr) {
        HomeWidgetService.updateBothScopes(
          scope: _scope,
          left: ov.consumptionBalance,
          spent: ov.consumptionSpend,
          otherScope: orr.ok ? other : null,
          otherLeft: orr.ok ? orr.data?.consumptionBalance : null,
          otherSpent: orr.ok ? orr.data?.consumptionSpend : null,
        );
      }).catchError((_) {
        HomeWidgetService.updateBothScopes(
          scope: _scope,
          left: ov.consumptionBalance,
          spent: ov.consumptionSpend,
        );
      });
    }
  }



  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: GlassAppBar(
        title: const Text('总览'),
        actions: [
          if (_ov != null)
            GlassScopeToggle(
              scope: _scope,
              onChanged: (v) {
                setState(() => _scope = v);
                _saveScope(v);
                _load();
              },
            ),
          const SizedBox(width: 4),
          if (_fromCache)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text('更新中',
                  style: TextStyle(fontSize: 11, color: AppTheme.textDim)),
            ),
          if (_loading && _ov != null)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _ov == null
          ? _stateBody()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                children: [
                  StaggeredAppear(index: 0, child: _hero()),
                  const SizedBox(height: 26),
                  StaggeredAppear(
                    index: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionHeader(
                          title: '可用资金',
                          subtitle: '现金 · 消费额度 · 公积金',
                        ),
                        _availableStrip(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 26),
                  StaggeredAppear(
                    index: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionHeader(title: '财务统筹', subtitle: '四桶资产分布'),
                        _bucketPanel(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 26),
                  StaggeredAppear(
                      index: 3, child: _topPurchasesCard(theme)),
                  const SizedBox(height: 28),
                ],
              ),
            ),
    );
  }

  Widget _stateBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyHint(
                  icon: Icons.cloud_off_outlined,
                  title: _error!,
                  detail: _fromCache ? '正在显示本地缓存' : '检查网络后重试'),
              const SizedBox(height: 8),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    return _skeleton();
  }

  /// 首次无缓存时的骨架屏：照着真实首屏的骨架（财富大数字 → 可用资金 → 财务统筹 → 大件规划）占位。
  Widget _skeleton() {
    Widget bar(double width, double height, {double radius = 8}) => Align(
          alignment: Alignment.centerLeft,
          child: SkeletonBox(width: width, height: height, radius: radius),
        );
    return GlassSkeleton(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        children: [
          bar(88, 13),
          const SizedBox(height: 14),
          bar(232, 40, radius: 12),
          const SizedBox(height: 12),
          bar(156, 12),
          const SizedBox(height: 28),
          bar(96, 15),
          const SizedBox(height: 8),
          bar(148, 11),
          const SizedBox(height: 12),
          _skeletonPanel(3),
          const SizedBox(height: 26),
          bar(96, 15),
          const SizedBox(height: 8),
          bar(130, 11),
          const SizedBox(height: 12),
          _skeletonPanel(2),
          const SizedBox(height: 26),
          _skeletonPanel(3),
        ],
      ),
    );
  }

  Widget _skeletonPanel(int rows) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          for (var i = 0; i < rows; i++) ...[
            if (i > 0) const SizedBox(height: 18),
            const Row(
              children: [
                SkeletonBox(width: 36, height: 36, radius: 12),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 98, height: 12),
                      SizedBox(height: 8),
                      SkeletonBox(width: 64, height: 10),
                    ],
                  ),
                ),
                SizedBox(width: 12),
                SkeletonBox(width: 70, height: 16),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 一屏的主角：总财富大数字 + 一句话说明
  Widget _hero() {
    final f = NumberFormat('#,##0.00');
    final ov = _ov!;
    return GestureDetector(
      onTap: () => _showWealthDetail(context),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _scope == 'family' ? '家庭总财富' : '个人总财富',
          style: Design.label(context),
        ),
        const SizedBox(height: 12),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: CountUpText(
            ov.totalWealth,
            formatter: f.format,
            style: Design.display(context, color: Design.wealth(context)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Icon(Icons.account_balance_outlined,
                size: 15, color: Design.secondaryText(context)),
            const SizedBox(width: 6),
            Text(
              '含公积金 ${f.format(ov.totalHousingFund)} 元 · 年薪 ${f.format(ov.annualIncome)} 元',
              style: Design.caption(context),
            ),
          ],
        ),
      ],
      ),
    );
  }

  /// 三个常用数字：待支配 / 可消费 / 未来财富，紧凑一行
  Widget _availableStrip() {
    final f = NumberFormat('#,##0.00');
    final ov = _ov!;
    return SoftPanel(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
      child: Column(
        children: [
          StatLine(
            label: '剩余待支配',
            value: f.format(ov.remainingBudget),
            valueColor: ov.remainingBudget < 0 ? Design.gain : null,
            onTap: () => _showDisposableDetail(context),
          ),
          Divider(height: 1, color: Design.hairline(context)),
          StatLine(
            label: '本月可消费',
            value: f.format(ov.consumptionBalance),
            valueColor: ov.consumptionBalance < 0 ? Design.gain : null,
            onTap: () => _showConsumptionDetail(context),
          ),
          Divider(height: 1, color: Design.hairline(context)),
          StatLine(
            label: '公积金',
            value: f.format(ov.totalHousingFund),
          ),
          Divider(height: 1, color: Design.hairline(context)),
          StatLine(
            label: '未来财富（折现）',
            value: f.format(ov.futureWealth),
            onTap: () => _openTab(context, 1),
          ),
        ],
      ),
    );
  }

  /// 四桶资产（储蓄/投资/应急/养老）：极简条目 + 细进度条
  Widget _bucketPanel() {
    final f = NumberFormat('#,##0.00');
    final ov = _ov!;
    final items = <(String, double, IconData, Color)>[
      ('储蓄', ov.savingBalance, Icons.savings_outlined, Design.wealth(context)),
      ('投资', ov.investmentBalance, Icons.trending_up, Design.blue),
      ('应急备用金', ov.emergencyBalance, Icons.shield_outlined, Design.gain),
      ('养老金', ov.pensionBalance, Icons.umbrella_outlined, Design.loss),
    ];
    return SoftPanel(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, color: Design.hairline(context)),
            _bucketLine(
              items[i].$1, items[i].$2, items[i].$3, items[i].$4, f,
              onTap:
                  items[i].$1 == '投资' ? () => _showInvestmentDetail(context) : null,
              thisMonth: _monthlyFor(items[i].$1),
              monthTarget: _monthTargetFor(items[i].$1),
              totalTarget: _totalTargetFor(items[i].$1),
            ),
          ],
        ],
      ),
    );
  }

  double _monthlyFor(String name) {
    final a = _ov!.allocation;
    switch (name) {
      case '储蓄':
        return a.savingThisMonth;
      case '投资':
        return a.investmentThisMonth;
      case '应急备用金':
        return a.emergencyThisMonth;
      case '养老金':
        return a.pensionThisMonth;
      default:
        return 0;
    }
  }

  double _monthTargetFor(String name) {
    final a = _ov!.allocation;
    switch (name) {
      case '储蓄':
        return a.savingTarget;
      case '投资':
        return a.investmentTarget;
      case '应急备用金':
        return a.emergencyTarget;
      case '养老金':
        return a.pensionTarget;
      default:
        return 0;
    }
  }

  double? _totalTargetFor(String name) {
    switch (name) {
      case '应急备用金':
        return _ov!.emergencyTarget;
      case '养老金':
        return _ov!.pensionTarget;
      default:
        return null;
    }
  }

  Widget _bucketLine(String name, double value, IconData icon, Color color,
      NumberFormat f, {VoidCallback? onTap, double thisMonth = 0,
      double monthTarget = 0, double? totalTarget}) {
    final monthPct = monthTarget > 0 ? (thisMonth / monthTarget).clamp(0.0, 1.0) : 0.0;
    final done = monthTarget > 0 && thisMonth >= monthTarget - 0.005;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 10),
                Expanded(child: Text(name, style: Design.body(context))),
                Text(f.format(value),
                    style: Design.money(context, size: 16, color: color)),
              ],
            ),
            const SizedBox(height: 10),
            // 本月应存入进度
            _bar(
              ratio: monthPct,
              barColor: done ? Design.loss : color,
              left: '本月存入',
              right: monthTarget > 0
                  ? '${f.format(thisMonth)} / ${f.format(monthTarget)}'
                  : (thisMonth > 0
                      ? '本月已存 ${f.format(thisMonth)}'
                      : '本月尚未发薪'),
              sub: monthTarget > 0
                  ? (done
                      ? '本月应存已存满'
                      : '本月还差 ${f.format(monthTarget - thisMonth)} 元')
                  : null,
            ),
            // 总目标进度（应急/养老等有目标值的桶才有）
            if (totalTarget != null && totalTarget > 0) ...[
              const SizedBox(height: 7),
              _bar(
                ratio: (value / totalTarget).clamp(0.0, 1.0),
                barColor: Design.secondaryText(context),
                left: '总目标',
                right:
                    '${((value / totalTarget) * 100).clamp(0, 100).toStringAsFixed(1)}%',
                faint: true,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _bar({
    required double ratio,
    required Color barColor,
    required String left,
    required String right,
    bool faint = false,
    String? sub,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(left,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Design.caption(context)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: Design.caption(context).copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: faint ? 2 : 4,
            backgroundColor: Design.hairline(context),
            valueColor: AlwaysStoppedAnimation(
                faint ? barColor.withValues(alpha: 0.45) : barColor),
          ),
        ),
        if (sub != null) ...[
          const SizedBox(height: 4),
          Text(sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Design.caption(context).copyWith(
                  color: doneColor(context),
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ],
    );
  }

  /// 「还差」提示色：未存满用暖色，存满用绿
  Color doneColor(BuildContext context) => Design.wealth(context);


  // 2x2 卡片阵列：4 个关键指标（手机系统小卡片风格）
  Widget _topPurchasesCard(ThemeData theme) {
    final f = NumberFormat('#,##0.00');
    final list = _ov!.topPurchases;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('大件购买规划',
                        style: Design.subtitle(context)
                            .copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('按优先级展示前 5 项', style: Design.caption(context)),
                  ],
                ),
              ),
              PressableScale(
                scale: 0.94,
                onTap: () => context.push('/big-purchase'),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Design.blue.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: Design.blue.withValues(alpha: 0.32),
                        width: 0.8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('查看全部',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Design.blue)),
                      SizedBox(width: 1),
                      Icon(Icons.chevron_right, size: 16, color: Design.blue),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.savings_outlined,
                      size: 18, color: Design.secondaryText(context)),
                  const SizedBox(width: 8),
                  Text('暂无大件规划', style: Design.caption(context)),
                ],
              ),
            )
          else
            ...list.map((p) => _purchaseRow(p, f)),
        ],
      ),
    );
  }

  Widget _purchaseRow(PurchaseProjection p, NumberFormat f) {
    final String status;
    final Color statusColor;
    if (p.achievable) {
      status = '可购买';
      statusColor = Design.income;
    } else if (p.estimatedMonths < 0) {
      status = '需配置';
      statusColor = Design.gold;
    } else {
      status = '约 ${p.estimatedMonths} 个月';
      statusColor = Design.blue;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Design.blue.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                  color: Design.blue.withValues(alpha: 0.28), width: 0.8),
            ),
            child: Text('P${p.priority + 1}',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700, color: Design.blue)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Design.body(context)
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w500)),
                const SizedBox(height: 1),
                Text('${f.format(p.price)} 元',
                    style: Design.caption(context).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()])),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
              border:
                  Border.all(color: statusColor.withValues(alpha: 0.32), width: 0.7),
            ),
            child: Text(status,
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: statusColor)),
          ),
        ],
      ),
    );
  }

  // 投资年度汇算细则弹窗
  Future<void> _showInvestmentDetail(BuildContext context) async {
    final f = NumberFormat('#,##0.00');
    showDialog(
      context: context,
      builder: (_) => const Center(child: CircularProgressIndicator()),
      barrierDismissible: false,
    );
    final r = await ApiClient.instance.investmentSettlement(scope: _scope);
    if (!mounted) return;
    Navigator.pop(context); // 关闭 loading

    if (!r.ok || r.data == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('加载投资汇算数据失败')));
      return;
    }
    final d = r.data!;
    final year = (d['year'] as num?)?.toInt() ??
        ((d['lastYear'] as num?)?.toInt() ?? DateTime.now().year);
    final targetRate = (d['targetRate'] as num? ?? 0).toDouble();
    final actualRate = (d['actualRate'] as num? ?? 0).toDouble();
    final totalPrincipal = (d['totalPrincipal'] as num? ?? 0).toDouble();
    final totalProfit = (d['totalProfit'] as num? ?? 0).toDouble();
    final expectedProfit = (d['expectedProfit'] as num? ?? 0).toDouble();
    final deficit = (d['deficit'] as num? ?? 0).toDouble();
    final monthlyDeduction = (d['monthlyDeduction'] as num? ?? 0).toDouble();
    // 今年有没有投资记录：没有本金也没有收益时不能判「达标」
    final hasRecords = (d['hasRecords'] as bool?) ??
        (totalPrincipal > 0 || totalProfit.abs() > 0.005);
    final beat = hasRecords && actualRate >= targetRate;
    final heroColor = !hasRecords
        ? Design.secondaryText(context)
        : (beat ? Design.loss : Design.gain);

    showDetailDialog(
      context,
      title: '$year年投资汇算',
      icon: Icons.trending_up,
      children: [
        DetailHero(
          label: '实际年化 · 目标 ${(targetRate * 100).toStringAsFixed(2)}%',
          value: hasRecords
              ? '${(actualRate * 100).toStringAsFixed(2)}%'
              : '—',
          color: heroColor,
        ),
        const DetailSectionTitle('收益'),
        DetailRow('投入本金', f.format(totalPrincipal)),
        DetailRow('实际收益', f.format(totalProfit),
            color: totalProfit >= 0 ? Design.loss : Design.gain),
        DetailRow('预期收益', f.format(expectedProfit)),
        if (!hasRecords) ...[
          const SizedBox(height: 10),
          const DetailNote('今年还没有投资记录，暂无实际年化；转入投资桶的金额会作为本金参与汇算。'),
        ] else if (deficit > 0) ...[
          DetailRow('缺失收益', f.format(deficit), color: Design.gain),
          const SizedBox(height: 10),
          DetailNote(
              '补差方案：${year + 1}年每月从消费桶扣除 ${f.format(monthlyDeduction)} 元，自动转入投资桶'),
        ] else ...[
          const SizedBox(height: 10),
          const DetailNote('收益达标，无需补差'),
        ],
      ],
    );
  }

  // 消费额度明细弹窗
  void _showConsumptionDetail(BuildContext context) {
    final f = NumberFormat('#,##0.00');
    final ov = _ov!;
    showDetailDialog(
      context,
      title: '消费额度明细',
      icon: Icons.account_balance_wallet,
      children: [
        DetailHero(
          label: '当前余额',
          value: f.format(ov.consumptionBalance),
          color: ov.consumptionBalance >= 0
              ? Design.wealth(context)
              : Design.gain,
        ),
        const DetailSectionTitle('本月流水'),
        DetailRow('本月自动入账', '+ ${f.format(ov.consumptionAutoIn)}',
            color: Design.income),
        DetailRow(
            '上月结转入',
            '${ov.consumptionCarryIn < 0 ? '-' : '+'} ${f.format(ov.consumptionCarryIn.abs())}',
            color: ov.consumptionCarryIn >= 0 ? Design.income : Design.expense),
        DetailRow('本月已支出', '- ${f.format(ov.consumptionSpend)}',
            color: Design.expense),
        // 消费桶负债：月末把当月余额与消费负债桶合并后对半分，一半结转入本月
        // 扣减额度，另一半仍留在消费负债桶（未分配），下月月初再合并分配。
        // 这里把「累计欠债 = 已结转 + 未分配」一并列出，避免只看到一半的负数。
        if (ov.consumptionOverspend < 0 || ov.consumptionDebt < 0) ...[
          const DetailSectionTitle('消费桶负债'),
          DetailRow('累计消费欠债', '- ${f.format(ov.consumptionOverspend.abs())}',
              color: Design.expense),
          DetailRow('本月已结转', '- ${f.format(ov.consumptionCarryIn.abs())}',
              color: Design.expense),
          DetailRow('当前桶负债（未分配）', '- ${f.format(ov.consumptionDebt.abs())}',
              color: Design.expense),
        ],
        const SizedBox(height: 12),
        const DetailNote(
            '消费额度每月按比例自动入账，无需手动存钱。月末把消费桶余额与消费负债桶合并：'
            '合计为负时对半分，一半结转入下月扣减额度，另一半留在消费负债桶，下月月初再合并参与分配；'
            '合计为正时，一半转入下月、一半回待支配。'),
      ],
      primaryLabel: '去记账',
      onPrimary: () => _openTab(context, 2),
    );
  }

  /// 切换 HomePage 外壳的 tab（0 总览 / 1 未来 / 2 记账 / 3 设置）。
  ///
  /// 以前这里用 context.push('/future' | '/bookkeeping')，会给外壳再压一个
  /// 新 HomePage 路由：页面 Scaffold 透明 → 转场时旧总览透出来（重叠），
  /// 目标页还多出返回箭头。壳内跳转必须只切 tab，不产生新路由。
  void _openTab(BuildContext context, int index) {
    final shell = HomeShell.maybeOf(context);
    if (shell != null) {
      shell.switchTab(index);
      return;
    }
    // 兜底：脱离 HomePage 单独挂载（如测试）时走路由切换，不抛错。
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    const paths = ['/overview', '/future', '/bookkeeping', '/settings'];
    router.go(paths[index.clamp(0, paths.length - 1)]);
  }

  Future<void> _showDisposableDetail(BuildContext context) async {
    if (_ov == null) return;
    final ov = _ov!;
    final f = NumberFormat('#,##0.00');
    showDetailDialog(
      context,
      title: '剩余待支配明细',
      icon: Icons.account_balance_wallet_outlined,
      iconColor: Design.wealth(context),
      children: [
        DetailHero(
          label: '剩余待支配 · 现金池余额',
          value: f.format(ov.remainingBudget),
          color: ov.remainingBudget >= 0 ? Design.wealth(context) : Design.gain,
        ),
        // 当月口径：继承（本月以前的待支配）+ 本月收入 − 本月存钱 − 本月支出
        DetailRow(
            '继承',
            '${ov.cashPoolCarryIn < 0 ? '-' : '+'} ${f.format(ov.cashPoolCarryIn.abs())}',
            color: ov.cashPoolCarryIn < 0 ? Design.expense : Design.income),
        DetailRow('本月收入', '+ ${f.format(ov.cashPoolIncomeMonth)}',
            color: Design.income),
        const DetailSectionTitle('已分配'),
        DetailRow('存钱', '- ${f.format(ov.cashPoolTransferMonth)}'),
        DetailRow('支出', '- ${f.format(ov.cashPoolExpenseMonth)}',
            color: Design.expense),
        const SizedBox(height: 12),
        const DetailNote('分配进桶后的钱属于桶；花桶里的钱不会再扣减待支配。公积金有独立账户，不计入待支配。'),
      ],
      primaryLabel: '去分配',
      onPrimary: () => context.push('/plan'),
    );
  }

  Future<void> _showWealthDetail(BuildContext context) async {
    if (_ov == null) return;
    final ov = _ov!;
    final f = NumberFormat('#,##0.00');
    showDetailDialog(
      context,
      title: _scope == 'personal' ? '个人总财富明细' : '家庭总财富明细',
      icon: Icons.account_balance_outlined,
      iconColor: Design.wealth(context),
      children: [
        DetailHero(
          label: '总财富',
          value: f.format(ov.totalWealth),
          color: Design.wealth(context),
        ),
        const DetailSectionTitle('资产构成'),
        DetailRow('待支配额度（现金池）', f.format(ov.remainingBudget)),
        DetailRow('公积金', f.format(ov.totalHousingFund)),
        DetailRow('储蓄桶', f.format(ov.savingBalance)),
        DetailRow('投资桶', f.format(ov.investmentBalance)),
        DetailRow('应急桶', f.format(ov.emergencyBalance)),
        DetailRow('养老桶', f.format(ov.pensionBalance)),
        const SizedBox(height: 12),
        const DetailNote(
            '总财富 = 待支配额度 + 公积金 + 储蓄桶 + 投资桶 + 应急桶 + 养老桶 − 待还款'),
      ],
    );
  }


}
