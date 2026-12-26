import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models.dart';
import 'accounts.dart';
import 'api.dart';
import 'api_cache.dart';
import 'local_ledger.dart';
import 'offline_queue.dart';
import 'data_bus.dart';
import 'device_auth.dart';
import 'device_identity.dart';

/// 登录/注册请求统一携带的设备三元组（失败时全空，绝不阻断登录）。
class _DeviceFields {
  const _DeviceFields(this.id, this.name, this.platform);

  final String id;
  final String name;
  final String platform;
}

/// 鉴权状态：会话、当前用户、本机账号卡与设备凭据的统一编排入口。
class AuthState extends ChangeNotifier {
  AuthState({AccountsRepo? accounts, DeviceAuthService? deviceAuth})
      : _accounts = accounts ?? AccountsRepo(),
        _deviceAuth = deviceAuth ?? DeviceAuthService();

  final AccountsRepo _accounts;
  final DeviceAuthService _deviceAuth;

  UserProfile? _user;
  bool _loading = true;

  UserProfile? get user => _user;
  bool get loading => _loading;
  bool get isLoggedIn => _user != null;

  /// 最后一次登录/注册失败的服务器 message（全中文，直接展示）。
  String? lastLoginError;

  /// 会话失效原因：`idle` / `revoked` / `device` / null。登录页据此显示提示条。
  String? sessionExpireReason;

  AccountsRepo get accounts => _accounts;
  DeviceAuthService get deviceAuth => _deviceAuth;

  void clearSessionReason() {
    if (sessionExpireReason == null) return;
    sessionExpireReason = null;
    notifyListeners();
  }

  Future<void> bootstrap() async {
    // 任何一步失败都不能让 _loading 卡在 true —— 那会让整个 Web 卡死在
    // 开屏页永远进不了登录页（secure_storage 在 Web 抛异常曾就是这个效果）。
    try {
      await ApiClient.instance.loadIdentity();
    } catch (_) {
      // 读不到本地身份：按未登录处理
    }
    // 本地优先：本地有账号卡就直接进壳（uid 就是身份，登录一次长期有效）。
    // 数据全部来自本地快照，网络校验与静默同步都在后台完成。
    final cached = _accounts.defaultAccount;
    if (cached != null && cached.uid > 0) {
      await ApiClient.instance.setIdentity(cached.uid);
      enterFromLocal(cached);
      return;
    }
    if (!ApiClient.instance.hasIdentity) {
      _loading = false;
      notifyListeners();
      return;
    }
    // 只有 uid、没有账号卡（异常恢复场景）：拉一次资料；网络不通也照样进壳，
    // 绝不因为一次 /auth/me 失败就把用户踢回登录页。
    final uid = ApiClient.instance.uid!;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await ApiClient.instance.me();
        if (r.ok && r.data != null) {
          _user = r.data;
          break;
        }
      } catch (_) {}
      if (attempt < 2) {
        await Future<void>.delayed(
            Duration(milliseconds: 300 * (attempt + 1)));
      }
    }
    _user ??= UserProfile(
      id: uid,
      username: '',
      nickname: '我的账本',
      avatar: '',
      email: '',
      phone: '',
      role: 'user',
      mfaEnabled: false,
      disabled: false,
    );
    _loading = false;
    notifyListeners();
  }

  /// 用本地账号卡直接进壳（不碰网络）：指纹/面容通过、或冷启动已有身份时调用。
  /// 只做后台资料刷新（_validateSession），任何失败都不会清掉 uid 身份。
  void enterFromLocal(LocalAccount cached) {
    if (cached.uid <= 0) return;
    _user = UserProfile(
      id: cached.uid,
      username: cached.username,
      nickname: cached.nickname,
      avatar: cached.avatar,
      email: '',
      phone: '',
      role: cached.role,
      mfaEnabled: false,
      disabled: false,
    );
    _loading = false;
    notifyListeners();
    unawaited(_validateSession());
  }

  /// 后台刷新资料（不阻塞首屏）：成功就用服务端资料覆盖本地缓存。
  /// token 机制已撤销：即便 /auth/me 返回 401 也只记日志——
  /// uid 是登录一次拿到的长期身份，绝不因为服务端会话判定就把用户踢回登录页。
  Future<void> _validateSession() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await ApiClient.instance.me();
        if (r.ok && r.data != null) {
          _user = r.data;
          notifyListeners();
          return;
        }
      } catch (_) {}
      if (attempt < 2) {
        await Future<void>.delayed(
            Duration(milliseconds: 300 * (attempt + 1)));
      }
    }
  }

  Future<_DeviceFields> _deviceFields() async {
    try {
      return _DeviceFields(
        await DeviceIdentity.id(),
        await DeviceIdentity.name(),
        DeviceIdentity.platform(),
      );
    } catch (_) {
      return const _DeviceFields('', '', '');
    }
  }

  /// 账号密码登录（用户名 或 邮箱，老账号兼容）。
  Future<bool> login(String username, String password,
      {String? mfaCode}) async {
    lastLoginError = null;
    final dev = await _deviceFields();
    final r = await ApiClient.instance.login(
      username,
      password,
      mfaCode: mfaCode,
      deviceId: dev.id,
      deviceName: dev.name,
      platform: dev.platform,
    );
    if (!r.ok || r.data == null) {
      lastLoginError = r.message.isNotEmpty ? r.message : '用户名或密码错误';
      notifyListeners();
      return false;
    }
    return _finishLogin(r.data!, username: username);
  }

  /// 账号卡一键进入：本地账号卡里已经有 uid，直接切身份进壳。
  /// 不再向服务端换会话/设备凭据（token 机制已撤销，uid 长期有效）。
  Future<bool> enterAccount(LocalAccount account) async {
    lastLoginError = null;
    if (account.uid <= 0) {
      lastLoginError = '账号信息不完整，请用密码登录';
      notifyListeners();
      return false;
    }
    await ApiClient.instance.setIdentity(account.uid);
    enterFromLocal(account);
    return true;
  }

  /// 邀请码注册（单页表单）。成功即已登录，直接由调用方跳 /overview。
  Future<bool> register({
    required String inviteCode,
    required String username,
    required String password,
    required String confirmPassword,
    required String nickname,
    String? email,
  }) async {
    lastLoginError = null;
    final dev = await _deviceFields();
    final r = await ApiClient.instance.register(
      inviteCode: inviteCode,
      username: username,
      password: password,
      confirmPassword: confirmPassword,
      nickname: nickname,
      email: email,
      deviceId: dev.id,
      deviceName: dev.name,
      platform: dev.platform,
    );
    if (!r.ok || r.data == null) {
      lastLoginError = r.message.isNotEmpty ? r.message : '注册失败，请稍后再试';
      notifyListeners();
      return false;
    }
    return _finishLogin(r.data!, username: username);
  }

  /// 登录/注册/设备登录共用的收尾：写 uid 身份 → 写账号卡 → 存设备凭据 → 清旧密码。
  Future<bool> _finishLogin(LoginResult result, {String username = ''}) async {
    // 本地优先：登录成功 = 拿到 uid 身份，立即进壳；资料与会话校验放后台。
    await ApiClient.instance.setIdentity(result.uid);
    final local = UserProfile(
      id: result.uid,
      username: username,
      nickname: result.nickname,
      avatar: result.avatar,
      email: '',
      phone: '',
      role: result.role,
      mfaEnabled: false,
    );
    _user = local;
    lastLoginError = null;
    sessionExpireReason = null;
    try {
      markDataChanged();
    } catch (_) {}
    try {
      await _rememberLogin(result, local);
    } catch (_) {}
    try {
      await _deviceAuth.markAuthed();
    } catch (_) {}
    notifyListeners();
    unawaited(_validateSession());
    return true;
  }

  Future<void> _rememberLogin(LoginResult result, UserProfile user) async {
    await _accounts.upsertOnLogin(LocalAccount(
      uid: user.id,
      username: user.username,
      nickname: user.nickname,
      avatar: user.avatar,
      hasDeviceCredential: result.deviceToken != null,
      role: user.role,
    ));
    final token = result.deviceToken;
    if (token != null && token.isNotEmpty) {
      await _deviceAuth.saveDeviceToken(user.id, token);
    }
    // 红线：任何一次成功登录之后，安全存储里不得再存在旧密码凭据。
    await _deviceAuth.clearLegacyPassword();
    _deviceAuth.resetFailCount();
  }

  /// 主动退出登录（本地操作）：清掉 uid 身份、本地快照并移除当前账号卡。
  /// token 机制已撤销，没有服务端会话需要撤销（设备凭据也无从再用）。
  Future<void> _clearLocalSnapshots() async {
    try {
      await ApiCache.instance.clearAll();
      await LocalLedger.instance.clear();
      await OfflineQueue.instance.clear();
    } catch (_) {}
  }

  Future<void> logout() async {
    final uid = _user?.id;
    await ApiClient.instance.clearPersisted();
    _user = null;
    sessionExpireReason = null;
    if (uid != null) {
      // 换身份后不得残留上一个人的本地快照
      await _clearLocalSnapshots();
      await _accounts.remove(uid);
    }
    _deviceAuth.resetFailCount();
    await _deviceAuth.clearLastAuth(); // 主动登出后不得再走 15 分钟免验证
    notifyListeners();
  }

  /// 切换账号：结束当前身份，但**保留**全部账号卡与设备凭据（R-14 ② / R-15 ②）。
  /// uid 身份清掉后，登录页点账号卡即可直接进（不需要密码/网络）。
  Future<void> switchAccount() async {
    await ApiClient.instance.clearPersisted();
    await _clearLocalSnapshots();
    _user = null;
    sessionExpireReason = null;
    _deviceAuth.resetFailCount();
    notifyListeners();
  }

  /// 修改密码成功：本地登录态清掉，回到登录页用新密码重新登录（uid 身份即失效）。
  /// 账号卡保留，仍可密码登录。
  Future<void> passwordChanged() async {
    final uid = _user?.id ?? _accounts.defaultAccount?.uid;
    await ApiClient.instance.clearPersisted();
    if (uid != null) {
      await _deviceAuth.clearDeviceToken(uid);
    }
    // 换身份后不得残留上一个人的本地快照
    await _clearLocalSnapshots();
    _user = null;
    _loading = false;
    sessionExpireReason = 'revoked';
    notifyListeners();
  }

  void setUser(UserProfile u) {
    _user = u;
    notifyListeners();
  }
}
