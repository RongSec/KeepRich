import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// 本地优先缓存：把成功 GET 的原始响应存到 SharedPreferences。
///
/// 目标（用户口径）：网络慢时先秒开本地数据，后台再同步；离线也能看到上次的数据。
/// key 统一用「请求路径 + 关键参数」，不含 sharecode/token。
class ApiCache {
  ApiCache._();
  static final ApiCache instance = ApiCache._();

  static const _prefix = 'fw_cache_';

  /// 缓存寿命：7 天。超过就视为过期，不再用于首屏。
  static const Duration _maxAge = Duration(days: 7);

  Future<void> write(String key, Map<String, dynamic> json) async {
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
      // 缓存失败绝不能影响业务请求
    }
  }

  /// 读出缓存并还原成和业务请求同构的 ApiResponse。
  Future<ApiResponse<T>?> read<T>(
    String key,
    T Function(dynamic) parse,
  ) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('$_prefix$key');
      if (raw == null) return null;
      final envelope = jsonDecode(raw) as Map<String, dynamic>;
      final t = envelope['t'];
      if (t is! num) return null;
      final age = DateTime.now().difference(
          DateTime.fromMillisecondsSinceEpoch(t.toInt()));
      if (age > _maxAge || age.inMilliseconds < -60000) return null;
      final v = envelope['v'];
      if (v is! Map<String, dynamic>) return null;
      return ApiResponse<T>(
        code: (v['code'] as num?)?.toInt() ?? 0,
        message: (v['message'] as String?) ?? '',
        data: v['data'] == null ? null : parse(v['data']),
      );
    } catch (_) {
      return null;
    }
  }

  /// 直接取原始 JSON（网络层短路用）
  Future<Map<String, dynamic>?> readRaw(String key) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('$_prefix$key');
      if (raw == null) return null;
      final envelope = jsonDecode(raw) as Map<String, dynamic>;
      final t = envelope['t'];
      if (t is! num) return null;
      final age = DateTime.now()
          .difference(DateTime.fromMillisecondsSinceEpoch(t.toInt()));
      if (age > _maxAge || age.inMilliseconds < -60000) return null;
      final v = envelope['v'];
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// 清空全部缓存（写操作成功后调用，避免读到旧数据）
  Future<void> clearAll() async {
    try {
      final p = await SharedPreferences.getInstance();
      final keys = p.getKeys().where((k) => k.startsWith(_prefix)).toList();
      for (final k in keys) {
        await p.remove(k);
      }
    } catch (_) {}
  }

  /// 是否有可用缓存
  Future<bool> has(String key) async => (await readRaw(key)) != null;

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
