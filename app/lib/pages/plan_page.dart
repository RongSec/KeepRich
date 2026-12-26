import '../glass.dart';
import 'package:flutter/material.dart';

import '../design.dart';
import 'package:provider/provider.dart';

import '../services/api.dart';
import '../services/auth.dart';
import '../theme.dart';

class PlanPage extends StatefulWidget {
  const PlanPage({super.key});
  @override
  State<PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<PlanPage> {
  String _scope = 'personal';
  // 基础参数
  final _emergencyTarget = TextEditingController(text: '100000');
  final _pensionTarget = TextEditingController(text: '500000');
  final _survival = TextEditingController(text: '3000');
  final _bigPurchase = TextEditingController(text: '0.5');
  final _annualRate = TextEditingController(text: '0.05');
  // 寿命规划
  final _currentAge = TextEditingController(text: '30');
  final _lifeExpectancy = TextEditingController(text: '80');
  // 6 大分配桶占比（新默认值）
  final _loan = TextEditingController(text: '0.4');
  final _saving = TextEditingController(text: '0.2');
  final _investment = TextEditingController(text: '0.05');
  final _emergency = TextEditingController(text: '0.05');
  final _pension = TextEditingController(text: '0.05');
  final _consumption = TextEditingController(text: '0.25');
  bool _loading = false;

  /// 当前用户是否家庭管理员（家庭范围下控制能否保存）。
  /// 未判定前默认 false（先禁用，避免非管理员误改）。
  bool _isFamilyAdmin = false;
  bool _inFamily = false;
  /// 是否只读：加入家庭且非管理员 → 规划跟家庭管理员设置，自己不能改
  bool _readOnly = false;

  @override
  void dispose() {
    _emergencyTarget.dispose();
    _pensionTarget.dispose();
    _survival.dispose();
    _bigPurchase.dispose();
    _annualRate.dispose();
    _currentAge.dispose();
    _lifeExpectancy.dispose();
    _loan.dispose();
    _saving.dispose();
    _investment.dispose();
    _emergency.dispose();
    _pension.dispose();
    _consumption.dispose();
    super.dispose();
  }

  /// 0.05 → "5"（去掉多余小数零）
  static String _pctText(double v) {
    final s = (v * 100).toStringAsFixed(2);
    return s.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // 不再让用户选口径：有家庭就用家庭规划，没家庭用自己的个人规划
    await _checkFamilyAdmin();
    _scope = _inFamily ? 'family' : 'personal';
    _readOnly = _inFamily && !_isFamilyAdmin;
    final r = await ApiClient.instance.getPlan(scope: _scope);
    if (r.ok && r.data != null) {
      final d = r.data!;
      _emergencyTarget.text = (d['emergencyTarget'] ?? 100000).toString();
      _pensionTarget.text = (d['pensionTarget'] ?? 500000).toString();
      _survival.text = (d['monthlySurvivalCost'] ?? 0).toString();
      // 大件可占用储蓄比例按百分比输入（50 = 50% → 储蓄桶达价格 2 倍可买）
      _bigPurchase.text = _pctText((d['bigPurchaseRatio'] as num? ?? 0.5).toDouble());
      // 输入按百分比（5 = 5%），存储仍为小数 0.05
      _annualRate.text = _pctText((d['investAnnualRate'] as num? ?? 0.05).toDouble());
      _currentAge.text = (d['currentAge'] ?? 30).toString();
      _lifeExpectancy.text = (d['lifeExpectancy'] ?? 80).toString();
      _loan.text = (d['loanRatio'] ?? 0.4).toString();
      _saving.text = (d['savingRatio'] ?? 0.2).toString();
      _investment.text = (d['investmentRatio'] ?? 0.05).toString();
      _emergency.text = (d['emergencyRatio'] ?? 0.05).toString();
      _pension.text = (d['pensionRatio'] ?? 0.05).toString();
      _consumption.text = (d['consumptionRatio'] ?? 0.25).toString();
    }
    setState(() => _loading = false);
  }

  /// 判定当前用户是否家庭管理员（家庭范围下控制保存权限）。
  Future<void> _checkFamilyAdmin() async {
    final me = context.read<AuthState>().user;
    final r = await ApiClient.instance.familyMembers();
    if (r.ok && r.data != null && me != null) {
      final mine = r.data!.where((m) => m.userId == me.id).toList();
      _inFamily = mine.isNotEmpty;
      _isFamilyAdmin = mine.isNotEmpty && mine.first.isAdmin;
    } else {
      _inFamily = false;
      _isFamilyAdmin = false;
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_scope == 'family' && !_isFamilyAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('非家庭管理员，无法修改家庭财务预规划')));
      return;
    }
    final sum = _sum();
    if ((sum - 1).abs() > 0.001) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('收入占比合计必须等于 1，当前=${sum.toStringAsFixed(2)}')));
      return;
    }
    setState(() => _loading = true);
    final r = await ApiClient.instance.savePlan({
      'scope': _scope,
      'emergencyTarget': double.tryParse(_emergencyTarget.text) ?? 0,
      'pensionTarget': double.tryParse(_pensionTarget.text) ?? 0,
      'monthlySurvivalCost': double.tryParse(_survival.text) ?? 0,
      'bigPurchaseRatio': ((double.tryParse(_bigPurchase.text.trim()) ?? 50) / 100).clamp(0.0, 1.0),
      'investAnnualRate': ((double.tryParse(_annualRate.text.trim()) ?? 5) / 100).clamp(0.0, 1.0),
      'currentAge': int.tryParse(_currentAge.text) ?? 30,
      'lifeExpectancy': int.tryParse(_lifeExpectancy.text) ?? 80,
      'loanRatio': double.tryParse(_loan.text) ?? 0,
      'savingRatio': double.tryParse(_saving.text) ?? 0,
      'investmentRatio': double.tryParse(_investment.text) ?? 0,
      'emergencyRatio': double.tryParse(_emergency.text) ?? 0,
      'pensionRatio': double.tryParse(_pension.text) ?? 0,
      'consumptionRatio': double.tryParse(_consumption.text) ?? 0,
    });
    setState(() => _loading = false);
    if (r.ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存')));
    } else if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(r.message)));
    }
  }

  double _sum() {
    return [_loan, _saving, _investment, _emergency, _pension, _consumption]
        .fold<double>(0, (s, c) => s + (double.tryParse(c.text) ?? 0));
  }

  /// 其余各项比例之和
  double _othersSum() => [_saving, _investment, _emergency, _pension, _consumption]
      .fold<double>(0, (s, c) => s + (double.tryParse(c.text) ?? 0));

  /// 「贷款还款」不是独立可填项：恒等于当前分配下的剩余（1 − 其余之和）。
  /// 它对应贷款计算器的可用还贷额，必须与其它分配严格互补。
  void _syncLoan() {
    final rest = 1 - _othersSum();
    final v = rest <= 0 ? 0.0 : rest;
    final s = v.toStringAsFixed(2);
    if (_loan.text != s) _loan.text = s;
  }

  void _resetDefaults() {
    setState(() {
      _loan.text = '0.4';
      _saving.text = '0.2';
      _investment.text = '0.05';
      _emergency.text = '0.05';
      _pension.text = '0.05';
      _consumption.text = '0.25';
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GlassAppBar(
        title: const Text('财务预规划'),
        actions: [
          TextButton(
              onPressed: _readOnly ? null : _resetDefaults,
              child: const Text('恢复默认')),
          IconButton(
            onPressed: _readOnly ? null : _save,
            icon: const Icon(Icons.save),
            tooltip: _readOnly ? '仅家庭管理员可修改财务预规划' : '保存',
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // 不再区分个人/家庭口径：无家庭改自己的，有家庭就跟管理员设置
                if (_readOnly)
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0x1AFFB74D),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0x55FFB74D)),
                    ),
                    child: Row(children: [
                      const Icon(Icons.lock_outline,
                          size: 16, color: Color(0xFFFFCC80)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          '你已加入家庭，财务预规划由家庭管理员统一设置，这里只能查看',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ]),
                  ),
                _section('基础参数', [
                  _field(_emergencyTarget, '应急备用金目标', suffix: '元', readOnly: _readOnly),
                  _field(_pensionTarget, '养老金目标', suffix: '元', readOnly: _readOnly),
                  _field(_survival, '每月最低生存成本', suffix: '元', readOnly: _readOnly),
                  _field(_bigPurchase, '大件可占用储蓄比例', suffix: '%', readOnly: _readOnly),
                  _field(_annualRate, '投资规划年收益率', suffix: '%', readOnly: _readOnly),
                ]),
                const SizedBox(height: 16),
                _section('寿命规划', [
                  _field(_currentAge, '当前年龄', suffix: '岁', readOnly: _readOnly),
                  _field(_lifeExpectancy, '预期寿命', suffix: '岁', readOnly: _readOnly),
                ]),
                const SizedBox(height: 16),
                _section('收入分配占比（合计=1，当前=${_sum().toStringAsFixed(2)}）', [
                  _field(_loan, '贷款还款（自动=剩余）',
                      hint: '当前分配下的剩余', readOnly: true),
                  _field(_saving, '硬性储蓄', hint: '默认 20%', readOnly: _readOnly),
                  _field(_investment, '投资', hint: '默认 5%', readOnly: _readOnly),
                  _field(_emergency, '应急备用金', hint: '默认 5%', readOnly: _readOnly),
                  _field(_pension, '养老金', hint: '默认 5%', readOnly: _readOnly),
                  _field(_consumption, '消费支出', hint: '默认 25%', readOnly: _readOnly),
                ]),
              ],
            ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: title),
        SoftPanel(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );
  }

  Widget _field(TextEditingController c, String label,
      {String? suffix, String? hint, bool readOnly = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        readOnly: readOnly,
        onChanged: readOnly ? null : (_) => _syncLoan(),
        decoration: InputDecoration(
          labelText: label,
          suffixText: suffix,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
          filled: readOnly,
          fillColor: readOnly ? const Color(0x11FFFFFF) : null,
          labelStyle:
              readOnly ? TextStyle(color: AppTheme.textDim) : null,
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
      ),
    );
  }
}
