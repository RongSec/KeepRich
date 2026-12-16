import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 桶余额本地快照（按口径：family / personal）。
///
/// 任何一次成功的 `/overview` 响应都会把各桶余额写到本地；
/// 记账表单打开时同步读这份快照渲染「支出来源 · 余额」，
/// 不依赖打开那一刻的 overview 请求是否成功。
class BucketStore {
  BucketStore._();
  static final BucketStore instance = BucketStore._();

  static const _key = 'fw_bucket_balances';

  final Map<String, Map<String, double>> _byScope = {};
  bool _loaded = false;

  Future<void> preload() async {
    if (_loaded) return;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw != null) {
        final m = jsonDecode(raw);
        if (m is Map) {
          m.forEach((k, v) {
            if (v is Map) {
              final out = <String, double>{};
              v.forEach((kk, vv) {
                if (vv is num) out[kk.toString()] = vv.toDouble();
              });
              if (out.isNotEmpty) _byScope[k.toString()] = out;
            }
          });
        }
      }
    } catch (_) {}
    _loaded = true;
  }

  /// 同步取某口径的余额快照；没有则 null
  Map<String, double>? balancesFor(String scope) {
    final m = _byScope[scope];
    return (m == null || m.isEmpty) ? null : Map<String, double>.from(m);
  }

  /// 从 /overview 的 data 里提取各桶余额并落盘
  void saveFromOverview(String scope, Map<String, dynamic> data) {
    double d(String k) => (data[k] as num?)?.toDouble() ?? 0;
    _byScope[scope] = <String, double>{
      'cash': d('remainingBudget'),
      'saving': d('savingBalance'),
      'investment': d('investmentBalance'),
      'emergency': d('emergencyBalance'),
      'pension': d('pensionBalance'),
      'housing_fund': d('totalHousingFund'),
      'consumption': d('consumptionBalance'),
    };
    try {
      SharedPreferences.getInstance()
          .then((p) => p.setString(_key, jsonEncode(_byScope)));
    } catch (_) {}
  }
}
