import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'offline_queue.dart';

/// 本地账本：保存上一次联网同步回来的账单（按 id 合并），叠加「待同步队列」，
/// 任何页面、任何时候都能立即读到数据并继续记账，不依赖网络。
///
/// - 读：query() 在本地按与后端一致的语义过滤 / 求和 / 分页
/// - 写：applyCreate/Update/Delete 先改本地（入队），联网后由 ApiClient.syncPending 补发
class LocalLedger {
  LocalLedger._();
  static final LocalLedger instance = LocalLedger._();

  static const _key = 'fw_ledger_tx';
  static const int _cap = 800;

  final Map<int, Map<String, dynamic>> _server = {};
  bool _loaded = false;
  bool _dirty = false;

  bool get hasData => _server.isNotEmpty;

  /// 本地是否有任何可用数据（服务端快照或待同步的账单操作）
  Future<bool> hasAny() async {
    if (_server.isNotEmpty) return true;
    final ops = await OfflineQueue.instance.all();
    return ops.any((e) => (e['path'] as String? ?? '').contains('/transactions'));
  }

  Future<void> preload() async {
    if (_loaded) return;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final e in list) {
            if (e is Map) {
              final m = Map<String, dynamic>.from(e);
              final id = (m['id'] as num?)?.toInt();
              if (id != null) _server[id] = m;
            }
          }
        }
      }
    } catch (_) {}
    _loaded = true;
  }

  Future<void> _persist() async {
    try {
      final p = await SharedPreferences.getInstance();
      final list = _server.values.toList()
        ..sort((a, b) {
          final x = (a['occurredAt'] as num?)?.toInt() ?? 0;
          final y = (b['occurredAt'] as num?)?.toInt() ?? 0;
          return y.compareTo(x);
        });
      final capped = list.length > _cap ? list.sublist(0, _cap) : list;
      await p.setString(_key, jsonEncode(capped));
    } catch (_) {}
  }

  /// 合并服务端返回的账单（按 id 取新的）
  void upsertAll(List<dynamic> list) {
    for (final e in list) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        final id = (m['id'] as num?)?.toInt();
        if (id != null && id > 0) {
          _server[id] = m;
          _dirty = true;
        }
      }
    }
    if (_dirty) {
      _dirty = false;
      _persist();
    }
  }

  void remove(int id) {
    if (_server.remove(id) != null) _persist();
  }

  Future<void> clear() async {
    _server.clear();
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key);
    } catch (_) {}
  }

  /// 完整本地视图：服务端快照 + 待同步队列叠加（含未联网的新增/修改/删除）
  Future<List<Map<String, dynamic>>> view() async {
    final byId = <int, Map<String, dynamic>>{
      for (final e in _server.entries)
        e.key: Map<String, dynamic>.from(e.value),
    };
    final pending = await OfflineQueue.instance.all();
    for (final op in pending) {
      final path = op['path'] as String? ?? '';
      final method = op['method'] as String? ?? '';
      final body = op['body'];
      if (method == 'POST' && path.endsWith('/transactions')) {
        if (body is! Map) continue;
        final b = Map<String, dynamic>.from(body);
        final tid = -((op['id'] as num?)?.toInt() ?? 0);
        if (tid == 0) continue;
        byId[tid] = <String, dynamic>{
          'id': tid,
          'uid': 0,
          'scope': b['scope'] ?? 'personal',
          'type': b['type'] ?? 'expense',
          'category': b['category'] ?? '',
          'amount': (b['amount'] as num?) ?? 0,
          'note': b['note'] ?? '',
          'occurredAt': (b['occurredAt'] as num?) ??
              ((op['at'] as num?)?.toInt() ?? 0) ~/ 1000,
          'overWorry': false,
          'sourceBucket': b['sourceBucket'] ?? '',
          'targetBucket': b['targetBucket'] ?? '',
          'sourceDetails': b['sourceDetails'] is List
              ? jsonEncode(b['sourceDetails'])
              : (b['sourceDetails'] ?? ''),
          'pending': true,
        };
      } else if (path.contains('/transactions/')) {
        final id = int.tryParse(path.split('/').last) ?? 0;
        if (method == 'DELETE') {
          byId.remove(id);
        } else if (method == 'PUT' && body is Map) {
          final cur = byId[id];
          if (cur != null) {
            final b = Map<String, dynamic>.from(body);
            byId[id] = <String, dynamic>{
              ...cur,
              ...b,
              'sourceDetails': b['sourceDetails'] is List
                  ? jsonEncode(b['sourceDetails'])
                  : (b['sourceDetails'] ?? cur['sourceDetails'] ?? ''),
              'pending': true,
            };
          }
        }
      }
    }
    return byId.values.toList();
  }

  /// 本地查询：返回结构与后端 /transactions 一致
  Future<Map<String, dynamic>> query({
    String scope = 'personal',
    String? type,
    String? category,
    String? recorder,
    int? memberUid,
    int? startAt,
    int? endAt,
    String? exceedWorry,
    int page = 1,
    int size = 30,
    double worryPerBuy = 0,
    int? myUid,
    Set<int>? familyMemberIds,
  }) async {
    final all = await view();
    bool match(Map<String, dynamic> t) {
      final uid = (t['uid'] as num?)?.toInt() ?? 0;
      if (scope == 'personal') {
        // 个人 = 我记的账（含我记的家庭账）；不知道我是谁时不过滤
        if (myUid != null && myUid > 0 && uid != myUid) return false;
      } else {
        // 家庭 = 成员的个人账 + 家庭账（与后端口径一致）
        final isFamily = t['scope'] == 'family';
        final isMember = familyMemberIds == null ||
            familyMemberIds.isEmpty ||
            familyMemberIds.contains(uid);
        if (!isFamily && !isMember) return false;
      }
      if (category != null && category.isNotEmpty && t['category'] != category) {
        return false;
      }
      if (memberUid != null &&
          memberUid > 0 &&
          (t['uid'] as num?)?.toInt() != memberUid) {
        return false;
      }
      if (recorder != null &&
          recorder.isNotEmpty &&
          recorder != 'all' &&
          recorder != '-1') {
        final u = (t['username'] ?? '').toString();
        final n = (t['nickname'] ?? '').toString();
        if (u != recorder && n != recorder) return false;
      }
      final at = (t['occurredAt'] as num?)?.toInt() ?? 0;
      if (startAt != null && at < startAt) return false;
      if (endAt != null && at > endAt) return false;
      if (exceedWorry == '1' && t['overWorry'] != true) return false;
      if (exceedWorry == '0' && t['overWorry'] == true) return false;
      return true;
    }

    final base = all.where(match).toList();
    double sumOf(String ty) => base
        .where((e) => e['type'] == ty)
        .fold<double>(0, (s, e) => s + ((e['amount'] as num?)?.toDouble() ?? 0));

    final filtered = type == null || type.isEmpty
        ? base
        : base.where((e) => e['type'] == type).toList();
    filtered.sort((a, b) {
      final x = (a['occurredAt'] as num?)?.toInt() ?? 0;
      final y = (b['occurredAt'] as num?)?.toInt() ?? 0;
      if (y != x) return y.compareTo(x);
      return ((b['id'] as num?)?.toInt() ?? 0)
          .compareTo((a['id'] as num?)?.toInt() ?? 0);
    });
    final total = filtered.length;
    final start = (page - 1) * size;
    final pageList = start >= total
        ? <Map<String, dynamic>>[]
        : filtered.sublist(start, (start + size) > total ? total : start + size);

    return <String, dynamic>{
      'list': pageList,
      'total': total,
      'page': page,
      'size': size,
      'sumIncome': sumOf('income'),
      'sumExpense': sumOf('expense'),
      'sumTransfer': sumOf('transfer'),
      'worryPerBuy': worryPerBuy,
    };
  }

  // ------------------------------------------------------------ 本地写（乐观）

  /// 新增：入队并立刻在本地可见，返回临时 id（负数）
  Future<int> applyCreate(Map<String, dynamic> body) async {
    await OfflineQueue.instance.enqueue(
        method: 'POST', path: '/transactions', body: body);
    final ops = await OfflineQueue.instance.all();
    final last = ops.isNotEmpty ? (ops.last['id'] as num).toInt() : 0;
    return -last;
  }

  Future<void> applyUpdate(int id, Map<String, dynamic> body) async {
    if (id < 0) {
      // 改的是一条还没同步的新增：直接改队列里的那条 POST
      final want = -id;
      final ops = await OfflineQueue.instance.all();
      final op = ops.where((e) => (e['id'] as num?)?.toInt() == want);
      if (op.isNotEmpty) {
        await OfflineQueue.instance.updateBody(want, body);
        return;
      }
    }
    await OfflineQueue.instance.enqueue(
        method: 'PUT', path: '/transactions/$id', body: body);
  }

  Future<void> applyDelete(int id) async {
    if (id < 0) {
      // 删一条还没同步的新增：直接撤掉队列里那条 POST
      await OfflineQueue.instance.remove(-id);
      return;
    }
    remove(id);
    await OfflineQueue.instance.enqueue(
        method: 'DELETE', path: '/transactions/$id');
  }
}
