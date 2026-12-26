import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// 本地快照缓存：把成功 GET 的原始响应持久化到 SharedPreferences，
/// 启动时一次性预加载进内存，业务代码同步读取、零等待。
///
/// 口径（用户定义）：本地保存上一次联网同步过的数据；联网时后台静默同步覆盖，
/// 断网继续用旧数据。因此这里**不设过期、写操作后也不整库清空**。
class ApiCache {
  ApiCache._();
  static final ApiCache instance = ApiCache._();

  static const _prefix = 'fw_cache_';
  static bool _loaded = false;

  /// 内存快照：key → 原始响应 JSON（含 code/message/data）
  final Map<String, Map<String, dynamic>> _mem = {};

  bool get isLoaded => _loaded;

  /// 启动时预加载（只跑一次）。读盘失败不影响运行。
  Future<void> preload() async {
    if (_loaded) return;
    try {
      final p = await SharedPreferences.getInstance();
      final keys = p.getKeys().where((k) => k.startsWith(_prefix)).toList();
      for (final k in keys) {
        final raw = p.getString(k);
        if (raw == null) continue;
        try {
          final env = jsonDecode(raw);
          if (env is Map && env['v'] is Map) {
            final v = env['v'] as Map;
            _mem[k.substring(_prefix.length)] =
                Map<String, dynamic>.from(v);
          }
        } catch (_) {}
      }
    } catch (_) {}
    _loaded = true;
  }

  /// 同步取快照（网络层短路用，不走 await）
  Map<String, dynamic>? peek(String key) => _mem[key];

  /// 写入快照，返回内容是否发生变化。
  /// 内容与内存里一致时直接跳过落盘与广播（暖机刷新的绝大多数请求都是这种情况）。
  Future<bool> write(String key, Map<String, dynamic> json) async {
    final prev = _mem[key];
    if (prev != null && jsonEncode(_comparable(prev)) == jsonEncode(_comparable(json))) {
      // 内容一致：不落盘、不广播（暖机刷新绝大多数请求走这里）。
      // 注意：只把新值放进内存（保持最新时间戳等派生字段），不再触发 changed。
      _mem[key] = json;
      return false;
    }
    _mem[key] = json;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        '$_prefix$key',
        jsonEncode(<String, dynamic>{
          't': DateTime.now().millisecondsSinceEpoch,
          'v': json,
        }),
      );
    } catch (_) {
      // 落盘失败不影响内存快照
    }
    return true;
  }

  /// 比较用的规范化：剔除服务端「每次都变」的派生字段。
  ///
  /// `estimatedPayoffAt` 在后端是 `time.Now().AddDate(0, 剩余月数, 0)`，
  /// 每次响应都不同；不剔除的话「内容变了才广播」会每次都判成变了，
  /// 页面收到广播又重拉 → 死循环（每 3 秒整页刷新一次）。
  static Map<String, dynamic> _comparable(Map<String, dynamic> src) {
    Map<String, dynamic> strip(Map m) {
      final out = <String, dynamic>{};
      m.forEach((k, v) {
        if (k == 'estimatedPayoffAt') return;
        out[k] = v is Map ? strip(v) : v;
      });
      return out;
    }

    return strip(src);
  }

  /// 读出缓存并还原成和业务请求同构的 ApiResponse。
  Future<ApiResponse<T>?> read<T>(
    String key,
    T Function(dynamic) parse,
  ) async {
    final v = _mem[key];
    if (v == null) return null;
    try {
      return ApiResponse<T>(
        code: (v['code'] as num?)?.toInt() ?? 0,
        message: (v['message'] as String?) ?? '',
        data: v['data'] == null ? null : parse(v['data']),
      );
    } catch (_) {
      return null;
    }
  }

  /// 直接取原始 JSON
  Future<Map<String, dynamic>?> readRaw(String key) async => _mem[key];

  Future<bool> has(String key) async => _mem.containsKey(key);

  /// 清空全部缓存（仅退出登录/切换身份时调用；写操作不再清缓存）
  Future<void> clearAll() async {
    _mem.clear();
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
        await p.remove(k);
      }
    } catch (_) {}
  }

  /// 用请求路径与查询参数生成稳定的缓存 key（过滤掉 sharecode）。
  static String keyFor(String path, Map<String, dynamic> query) {
    final parts = query.entries
        .where((e) => e.key != 'sharecode' && e.value != null)
        .map((e) => '${e.key}=${e.value}')
        .toList()
      ..sort();
    return parts.isEmpty ? path : '$path?${parts.join('&')}';
  }
}
