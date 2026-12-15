import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../design.dart';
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
  ChartData? _chart;
  String _scope = 'personal';
  String _chartPeriod = 'month'; // month 或 year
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

  /// 有家庭的用户默认看家庭范围（用户反馈）；无家庭保持个人。
  Future<void> _initScope() async {
    final r = await ApiClient.instance.getFamily();
    if (mounted && r.ok && r.data != null) {
      setState(() => _scope = 'family');
    }
    _load();
  }

  Future<void> _load() async {
    // 本地优先：先秒显缓存，网络同步放后台（HIG Loading：show something as soon as possible）
    final cached = await ApiCache.instance.read<OverviewData>(
      'overview?scope=$_scope',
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
    // 图表与概览**并行**发起，且概览一到就出画面（图表后到再补），
    // 少一次串行往返，首屏就能早几百毫秒看到数字。
    final chartF =
        ApiClient.instance.overviewChart(scope: _scope, period: _chartPeriod);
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
    final cr = await chartF;
    if (!mounted) return;
    if (cr.ok && cr.data != null) {
      setState(() => _chart = cr.data);
    }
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

  Future<void> _reloadChart() async {
    final cr = await ApiClient.instance
        .overviewChart(scope: _scope, period: _chartPeriod);
    if (!mounted) return;
    setState(() {
      _chart = cr.ok ? cr.data : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('总览'),
        actions: [
          if (_ov != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'family', label: Text('家庭')),
                    ButtonSegment(value: 'personal', label: Text('个人'))
                ],
                selected: {_scope},
                onSelectionChanged: (s) {
                  setState(() => _scope = s.first);
                  _load();
                },
              ),
            ),
          const SizedBox(width: 8),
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
                  _hero(),
                  const SizedBox(height: 26),
                  SectionHeader(
                    title: '可用资金',
                    subtitle: '点按任一项查看明细',
                  ),
                  _availableStrip(),
                  const SizedBox(height: 26),
                  SectionHeader(title: '财务统筹', subtitle: '五桶资产分布'),
                  _bucketPanel(),
                  const SizedBox(height: 26),
                  _topPurchasesCard(theme),
                  const SizedBox(height: 12),
                  _trendChartCard(theme),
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
    return const Center(child: CircularProgressIndicator());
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
          child: Text(
            f.format(ov.totalWealth),
            style: Design.display(context, color: Design.wealth(context)),
            maxLines: 1,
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
            label: '未来财富（折现）',
            value: f.format(ov.futureWealth),
            onTap: () => context.push('/future'),
          ),
        ],
      ),
    );
  }

  /// 五桶资产：极简条目 + 细进度条
  Widget _bucketPanel() {
    final f = NumberFormat('#,##0.00');
    final ov = _ov!;
    final items = <(String, double, IconData, Color)>[
      ('储蓄', ov.savingBalance, Icons.savings_outlined, Design.wealth(context)),
      ('投资', ov.investmentBalance, Icons.trending_up, Design.blue),
      ('应急备用金', ov.emergencyBalance, Icons.shield_outlined, Design.gain),
      ('养老金', ov.pensionBalance, Icons.umbrella_outlined, Design.loss),
      ('公积金', ov.totalHousingFund, Icons.account_balance_outlined, Design.slate),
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text('大件购买规划（前 5 优先级）', style: theme.textTheme.titleMedium),
              const Spacer(),
              TextButton(
                onPressed: () => context.push('/big-purchase'),
                child: const Text('查看全部'),
              ),
            ]),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('暂无大件规划'),
              )
            else
              ...list.map((p) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text('P${p.priority + 1}')),
                    title: Text(p.name),
                    subtitle: Text('${f.format(p.price)} 元'),
                    trailing: Text(
                      p.achievable
                          ? '可购买'
                          : (p.estimatedMonths < 0
                              ? '需配置'
                              : '约 ${p.estimatedMonths} 个月'),
                      style: TextStyle(
                        color: p.achievable
                            ? const Color(0xFF7EE0A6)
                            : theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  // 家庭总财富趋势
  Widget _trendChartCard(ThemeData theme) {
    final w = _chart?.wealth ?? [];
    if (w.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text('暂无财富数据', style: theme.textTheme.titleMedium),
        ),
      );
    }
    double maxV = 0;
    double minV = double.infinity;
    for (final p in w) {
      if (p.totalWealth > maxV) maxV = p.totalWealth;
      if (p.totalWealth < minV) minV = p.totalWealth;
    }
    if (maxV == 0) maxV = 1;
    if (minV == double.infinity) minV = 0;
    final spots = <FlSpot>[];
    for (var i = 0; i < w.length; i++) {
      spots.add(FlSpot(i.toDouble(), w[i].totalWealth));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text('家庭总财富曲线', style: theme.textTheme.titleMedium),
              const Spacer(),
              _legendDot(theme.colorScheme.primary, '总财富'),
              const SizedBox(width: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'month',
                      label: Text('月', style: TextStyle(fontSize: 12))),
                  ButtonSegment(
                      value: 'year',
                      label: Text('年', style: TextStyle(fontSize: 12))),
                ],
                selected: {_chartPeriod},
                onSelectionChanged: (s) {
                  setState(() => _chartPeriod = s.first);
                  _reloadChart();
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ]),
            const SizedBox(height: 6),
            SizedBox(
              height: 200,
              child: LineChart(
                LineChartData(
                  minY: minV < 0 ? minV * 1.1 : 0,
                  maxY: maxV * 1.1,
                  gridData:
                      const FlGridData(show: true, drawVerticalLine: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (v, _) => Text(
                          v.abs() >= 1000
                              ? '${(v / 1000).toStringAsFixed(0)}k'
                              : v.toStringAsFixed(0),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= w.length) {
                            return const SizedBox.shrink();
                          }
                          final label = w[i].month;
                          // month 格式 "YYYY-MM"（月视图）或 "YYYY"（年视图），按长度安全截取
                          final text =
                              label.length > 5 ? label.substring(5) : label;
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(text,
                                style: const TextStyle(fontSize: 10)),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      barWidth: 2,
                      color: theme.colorScheme.primary,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        color:
                            theme.colorScheme.primary.withValues(alpha: 0.15),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendDot(Color c, String text) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 12)),
    ]);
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
    final lastYear = d['lastYear'] ?? 0;
    final targetRate = (d['targetRate'] as num? ?? 0).toDouble();
    final actualRate = (d['actualRate'] as num? ?? 0).toDouble();
    final totalPrincipal = (d['totalPrincipal'] as num? ?? 0).toDouble();
    final totalProfit = (d['totalProfit'] as num? ?? 0).toDouble();
    final expectedProfit = (d['expectedProfit'] as num? ?? 0).toDouble();
    final deficit = (d['deficit'] as num? ?? 0).toDouble();
    final monthlyDeduction = (d['monthlyDeduction'] as num? ?? 0).toDouble();

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(children: [
          const Icon(Icons.trending_up, color: Colors.indigo),
          const SizedBox(width: 8),
          Text('$lastYear年投资汇算'),
        ]),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detailRow('投入本金', f.format(totalPrincipal), Colors.indigo),
              _detailRow('实际收益', f.format(totalProfit),
                  totalProfit >= 0 ? Colors.green : Colors.red),
              _detailRow('实际年化', '${(actualRate * 100).toStringAsFixed(2)}%',
                  actualRate >= targetRate ? Colors.green : Colors.red),
              const Divider(),
              _detailRow('预期年化', '${(targetRate * 100).toStringAsFixed(2)}%',
                  AppTheme.textDim),
              _detailRow('预期收益', f.format(expectedProfit), AppTheme.textDim),
              const Divider(),
              if (deficit > 0) ...[
                _detailRow('缺失收益', f.format(deficit), Colors.red),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(Icons.info_outline,
                            size: 16, color: Colors.orange.shade700),
                        const SizedBox(width: 6),
                        Text('补差方案',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: Colors.orange.shade700)),
                      ]),
                      const SizedBox(height: 4),
                      Text(
                          '${lastYear + 1}年每月从消费桶扣除 ${f.format(monthlyDeduction)} 元，自动转入投资桶',
                          style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green.shade200),
                  ),
                  child: Row(children: [
                    Icon(Icons.check_circle,
                        size: 16, color: Colors.green.shade700),
                    const SizedBox(width: 6),
                    Text('收益达标，无需补差',
                        style: TextStyle(color: Colors.green.shade700)),
                  ]),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
        ],
      ),
    );
  }

  // 消费额度明细弹窗
  void _showConsumptionDetail(BuildContext context) {
    final f = NumberFormat('#,##0.00');
    final ov = _ov!;

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(children: [
          Icon(Icons.account_balance_wallet, color: Colors.green.shade700),
          const SizedBox(width: 8),
          const Text('消费额度明细'),
        ]),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detailRow('本月自动入账', f.format(ov.consumptionAutoIn), Colors.indigo),
              _detailRow('上月结转入', f.format(ov.consumptionCarryIn),
                  ov.consumptionCarryIn >= 0 ? Colors.green : Colors.red),
              _detailRow('本月已支出', f.format(ov.consumptionSpend), Colors.red),
              const Divider(),
              _detailRow('当前余额', f.format(ov.consumptionBalance),
                  ov.consumptionBalance >= 0 ? Colors.green : Colors.red),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline,
                      size: 14, color: Colors.green.shade700),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      '消费额度每月按比例自动入账，无需手动存钱；月末余额一半转入下月、一半回待支配，超支则全额结转扣减下月。',
                      style: TextStyle(fontSize: 11, color: Color(0xFF2E7D32)),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
          TextButton(
              onPressed: () {
                Navigator.pop(context);
                context.push('/bookkeeping');
              },
              child: const Text('去记账')),
        ],
      ),
    );
  }

  /// "剩余待支配"弹窗：现金池口径明细
  ///
  /// 待支配 = 工资 + 意外收入 + 投资收益 + 过往存款（进现金池）
  ///        − 分配进桶（转账）− 实际支出（含消费额度桶花的钱）
  /// 消费额度是「本月可花多少」的动态预算，不从现金里扣；
  /// 真正花出去的钱才扣。公积金有独立账户，不参与。
  Future<void> _showDisposableDetail(BuildContext context) async {
    if (_ov == null) return;
    final ov = _ov!;
    final f = NumberFormat('#,##0.00');

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(children: [
          Icon(Icons.account_balance_wallet_outlined,
              color: Colors.green.shade400),
          const SizedBox(width: 8),
          const Text('剩余待支配明细'),
        ]),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('进入待支配的收入（累计）',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: AppTheme.textDim)),
              _detailRow('  工资 + 意外收入 + 投资收益 + 过往存款',
                  f.format(ov.cashPoolIncome), Colors.green),
              const Divider(),
              Text('已分配与已支出（累计）',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: AppTheme.textDim)),
              _detailRow('  分配进桶（储蓄/投资/应急/养老）',
                  f.format(ov.cashPoolTransfer), Colors.orange),
              _detailRow('  实际支出（含消费额度桶里花的）',
                  f.format(ov.cashPoolExpense), Colors.red),
              const Divider(),
              _detailRow('剩余待支配（现金池余额）', f.format(ov.remainingBudget),
                  ov.remainingBudget >= 0 ? Colors.green : Colors.red),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline,
                      size: 14, color: Colors.green.shade700),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      '分配进桶后的钱属于桶；花桶里的钱不会再扣减待支配。公积金有独立账户，不计入待支配。',
                      style: TextStyle(fontSize: 11, color: Color(0xFF2E7D32)),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
          TextButton(
              onPressed: () {
                Navigator.pop(context);
                context.push('/plan');
              },
              child: const Text('去分配')),
        ],
      ),
    );
  }

  Future<void> _showWealthDetail(BuildContext context) async {
    if (_ov == null) return;
    final ov = _ov!;
    final f = NumberFormat('#,##0.00');

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(children: [
          Icon(Icons.account_balance,
              color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(_scope == 'personal' ? '个人总财富明细' : '家庭总财富明细'),
        ]),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('资产构成',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: AppTheme.textDim)),
              _detailRow('  待支配额度（现金池）', f.format(ov.remainingBudget), Colors.green),
              _detailRow('  公积金', f.format(ov.totalHousingFund), Colors.blue),
              _detailRow('  储蓄桶', f.format(ov.savingBalance), Colors.orange),
              _detailRow(
                  '  投资桶', f.format(ov.investmentBalance), Colors.indigo),
              _detailRow(
                  '  应急桶', f.format(ov.emergencyBalance), Colors.deepOrange),
              _detailRow('  养老桶', f.format(ov.pensionBalance), Colors.teal),
              const Divider(),
              _detailRow('总财富', f.format(ov.totalWealth),
                  Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline,
                      size: 14, color: Colors.blue.shade700),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text(
                    '总财富 = 待支配额度 + 公积金 + 储蓄桶 + 投资桶 + 应急桶 + 养老桶 − 待还款',
                    style: TextStyle(fontSize: 11, color: Colors.blue.shade700),
                  )),
                ]),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标签允许换行并让出空间，否则长标签 + 长金额会把行撑出弹窗（右侧溢出）
          Expanded(child: Text(label, style: TextStyle(color: AppTheme.textDim))),
          const SizedBox(width: 12),
          Text(value,
              style: TextStyle(fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}
