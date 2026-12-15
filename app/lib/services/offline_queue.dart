import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 离线写队列：网络不通时，记账/编辑/删除先落本地，联网后自动补发。
///
/// 设计口径（用户要求）：任何时候打开 App 都能先看到本地数据并继续记账，
/// 网络恢复后再同步，不让用户等在网络上。
class OfflineQueue {
  OfflineQueue._();
  static final OfflineQueue instance = OfflineQueue._();

  static const _key = 'fw_offline_outbox';

  Future<List<Map<String, dynamic>>> all() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> enqueue({
    required String method,
    required String path,
    Object? body,
    Map<String, dynamic>? query,
  }) async {
    final items = await all();
    items.add(<String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch,
      'method': method,
      'path': path,
      'body': body,
      'query': query ?? <String, dynamic>{},
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    await _save(items);
  }

  /// 修改队列里某条待同步操作的 body（编辑离线新增的账单时用）
  Future<void> updateBody(int id, Map<String, dynamic> body) async {
    final items = await all();
    for (final e in items) {
      if ((e['id'] as num?)?.toInt() == id) {
        e['body'] = body;
        break;
      }
    }
    await _save(items);
  }

  Future<void> remove(int id) async {
    final items = await all();
    items.removeWhere((e) => (e['id'] as num?)?.toInt() == id);
    await _save(items);
  }

  Future<int> get count async => (await all()).length;

  Future<void> clear() => _save(<Map<String, dynamic>>[]);

  Future<void> _save(List<Map<String, dynamic>> items) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode(items));
    } catch (_) {}
  }
}
