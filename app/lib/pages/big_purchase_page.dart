import '../glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/data_bus.dart';

class BigPurchasePage extends StatefulWidget {
  const BigPurchasePage({super.key});
  @override
  State<BigPurchasePage> createState() => _BigPurchasePageState();
}

class _BigPurchasePageState extends State<BigPurchasePage> {
  void _onDataChanged() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    dataVersion.removeListener(_onDataChanged);
    super.dispose();
  }

  String _scope = 'personal';
  List<PurchaseItem> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    dataVersion.addListener(_onDataChanged);
    _initScope();
  }

  static const String _kScopeKey = 'purchase_scope';

  /// 本地记住上次看的范围（与总览/未来页同一套本地优先口径）：
  /// 先按上次的 scope 立刻加载，不等 /family 往返，打开页面不闪「个人 → 家庭」。
  Future<void> _initScope() async {
    String? saved;
    try {
      final p = await SharedPreferences.getInstance();
      saved = p.getString(_kScopeKey);
    } catch (_) {}
    if (saved == 'family' || saved == 'personal') {
      _scope = saved!;
    }
    _load();
    // 后台纠偏：有家庭且没手动选过 → 默认看家庭；无家庭只能看个人
    final r = await ApiClient.instance.getFamily();
    if (!mounted || !r.ok) return;
    final hasFamily = r.data != null;
    final target = hasFamily ? (saved ?? 'family') : 'personal';
    if (target != _scope) {
      setState(() => _scope = target);
      _saveScope(target);
      _load();
    }
  }

  Future<void> _saveScope(String s) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kScopeKey, s);
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await ApiClient.instance.purchaseList(scope: _scope);
    if (!mounted) return;
    if (r.ok) {
      setState(() {
        _list = r.data ?? [];
        _loading = false;
      });
    } else {
      setState(() => _loading = false);
    }
  }

  Future<void> _showForm({PurchaseItem? initial}) async {
    // 用 TextFormField + onChanged 收集输入，不再手动建/销毁 controller。
    // 之前用 TextEditingController 并在 showDialog 返回后立刻 dispose，
    // 但对话框退场动画还在用它们，于是崩在
    // "A TextEditingController was used after being disposed"。
    var nameText = initial?.name ?? '';
    var priceText = initial != null ? initial.price.toString() : '';
    var priorityText = '${initial?.priority ?? 1}';
    var noteText = initial?.note ?? '';
    String? errText; // 就地中文错误提示

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text(initial == null ? '新增大件' : '编辑大件'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: nameText,
                  onChanged: (v) => nameText = v,
                  decoration: const InputDecoration(labelText: '名称'),
                ),
                TextFormField(
                  initialValue: priceText,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))
                  ],
                  onChanged: (v) => priceText = v,
                  decoration: const InputDecoration(
                      labelText: '预算（元）', prefixText: '¥ '),
                ),
                TextFormField(
                  initialValue: priorityText,
                  keyboardType: TextInputType.number,
                  onChanged: (v) => priorityText = v,
                  decoration:
                      const InputDecoration(labelText: '优先级（数字越小越优先）'),
                ),
                TextFormField(
                  initialValue: noteText,
                  onChanged: (v) => noteText = v,
                  decoration: const InputDecoration(labelText: '备注（可选）'),
                ),
                if (errText != null) ...[
                  const SizedBox(height: 8),
                  Text(errText!,
                      style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFB3261E),
                          fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: const Text('取消')),
            FilledButton(
              onPressed: () {
                // 录入合法性：名称必填、预算>0、优先级为有效数字
                if (nameText.trim().isEmpty) {
                  setDialogState(() => errText = '请输入名称');
                  return;
                }
                final price = double.tryParse(priceText);
                if (price == null || price <= 0) {
                  setDialogState(() => errText = '请输入大于 0 的预算金额');
                  return;
                }
                if (int.tryParse(priorityText.trim()) == null) {
                  setDialogState(() => errText = '请输入有效的优先级数字');
                  return;
                }
                Navigator.pop(dialogCtx, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final body = <String, dynamic>{
      'scope': _scope,
      'name': nameText,
      'price': double.tryParse(priceText) ?? 0,
      'priority': int.tryParse(priorityText) ?? 0,
      'note': noteText,
    };
    dynamic r;
    if (initial == null) {
      r = await ApiClient.instance.createPurchase(body);
    } else {
      r = await ApiClient.instance.updatePurchasePlan(initial.id, body);
    }
    if (r.ok) {
      _load();
    } else if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(r.message)));
    }
  }

  Future<void> _delete(PurchaseItem p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('删除大件规划「${p.name}」？该操作不可撤销。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton.tonal(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    final r = await ApiClient.instance.deletePurchasePlan(p.id);
    if (r.ok) {
      _load();
    } else if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(r.message)));
    }
  }

  @override
  @override
  Widget build(BuildContext context) {
    final f = NumberFormat('#,##0.00');
    return Scaffold(
      appBar: GlassAppBar(title: const Text('大件购买规划')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
                  child: Row(
                    children: [
                      GlassScopeToggle(
                        scope: _scope,
                        onChanged: (v) {
                          if (v == _scope) return;
                          setState(() => _scope = v);
                          _saveScope(v);
                          _load();
                        },
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _list.isEmpty
                      ? _empty(context)
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 104),
                          itemCount: _list.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (ctx, i) {
                            final p = _list[i];
                            return StaggeredAppear(
                              index: i,
                              child: GlassPanel(
                                padding: EdgeInsets.zero,
                                child: ListTile(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                        Glass.radiusPanel),
                                  ),
                                  leading: CircleAvatar(
                                    backgroundColor: const Color(0xFF1476E8)
                                        .withValues(alpha: 0.20),
                                    foregroundColor: const Color(0xFF7CC0FF),
                                    child: Text('${p.priority}',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700)),
                                  ),
                                  title: Text(p.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Design.body(context)),
                                  subtitle: Text(
                                      '${f.format(p.price)} 元${p.achieved ? " · 已达成" : ""}',
                                      style: Design.caption(context)),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined,
                                            size: 20),
                                        tooltip: '编辑',
                                        onPressed: () => _showForm(initial: p),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            size: 20, color: Design.gain),
                                        tooltip: '删除',
                                        onPressed: () => _delete(p),
                                      ),
                                      Icon(
                                        p.achieved
                                            ? Icons.check_circle
                                            : Icons.flag,
                                        size: 20,
                                        color: p.achieved
                                            ? Design.income
                                            : Design.secondaryText(context),
                                      ),
                                    ],
                                  ),
                                  onTap: () => _showForm(initial: p),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showForm(),
        icon: const Icon(Icons.add),
        label: const Text('新增'),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: GlassPanel(
          padding: const EdgeInsets.fromLTRB(28, 30, 28, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Design.gold.withValues(alpha: 0.12),
                  border: Border.all(
                      color: Design.gold.withValues(alpha: 0.35), width: 0.8),
                ),
                child: const Icon(Icons.savings_outlined,
                    color: Design.gold, size: 30),
              ),
              const SizedBox(height: 16),
              Text('还没有大件购买规划',
                  style: Design.title(context).copyWith(fontSize: 19)),
              const SizedBox(height: 8),
              Text('把想买的大件拆成计划，按月看看要存多久',
                  textAlign: TextAlign.center,
                  style: Design.body(context).copyWith(
                      fontSize: 14, color: Design.secondaryText(context))),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => _showForm(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新增规划'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
