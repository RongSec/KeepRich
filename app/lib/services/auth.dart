import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models.dart';
import 'accounts.dart';
import 'api.dart';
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
      await ApiClient.instance.loadTokens();
    } catch (_) {
      // 读不到本地登录态：按未登录处理
    }
    if (!ApiClient.instance.hasToken) {
      _loading = false;
      notifyListeners();
      return;
    }
    // 关键：先用**本地账号卡**恢复登录态，不等网络。
    // 开屏和小组件直达要的是"快"：本地有卡就立刻进壳，
    // 会话是否真的有效交给后台 _validateSession 校验，
    // 失效了照样会走登录页（只是晚几百毫秒，不会让用户干等）。
    final cached = _accounts.defaultAccount;
    if (cached != null && cached.uid > 0) {
      enterFromLocal(cached);
      return;
    }
    if (ApiClient.instance.hasToken) {
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final r = await ApiClient.instance.me();
          if (r.ok && r.data != null) {
            _user = r.data;
            break;
          }
          // 只有鉴权类错误才真失效；5xx/限流等只是服务端暂时不可用，
          // 不能把本地登录态清掉（否则一次波动就要重新登录/重新指纹）。
          if (_isAuthCode(r.code)) {
            ApiClient.instance.clearTokens();
            await ApiClient.instance.clearPersisted();
            break;
          }
        } catch (_) {
          // 网络失败：保留 token，进 App 后各页面会自行重试/走 401 刷新
        }
        if (attempt < 2) {
          await Future<void>.delayed(
              Duration(milliseconds: 300 * (attempt + 1)));
        }
      }
    }
    _loading = false;
    notifyListeners();
  }

  /// 用本地账号卡直接进壳（不碰网络）：指纹/面容通过、或冷启动已有会话时调用。
  /// 会话是否真的有效交给后台 _validateSession 校验，失效照样会回登录页。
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

  /// 后台校验会话（不阻塞首屏）：成功就用服务端资料覆盖本地缓存，
  /// 鉴权失败则清会话并回登录页。
  Future<void> _validateSession() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await ApiClient.instance.me();
        if (r.ok && r.data != null) {
          _user = r.data;
          notifyListeners();
          return;
        }
        if (_isAuthCode(r.code)) {
          ApiClient.instance.clearTokens();
          await ApiClient.instance.clearPersisted();
          _user = null;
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
    return _finishLogin(r.data!);
  }

  /// 指纹/面容解锁成功后，用服务端签发的设备凭据换会话。
  /// 40112（凭据失效）时删本机凭据，由登录页降级到密码表单。
  Future<bool> loginWithDeviceCredential(LocalAccount account) async {
    lastLoginError = null;
    final token = await _deviceAuth.deviceTokenFor(account.uid);
    if (token == null || token.isEmpty) {
      lastLoginError = '设备凭据已失效，请用密码登录';
      notifyListeners();
      return false;
    }
    final dev = await _deviceFields();
    final r = await ApiClient.instance.deviceLogin(
      deviceId: dev.id,
      deviceToken: token,
      deviceName: dev.name,
    );
    if (!r.ok || r.data == null) {
      lastLoginError = r.message.isNotEmpty
          ? r.message
          : '设备凭据已失效，请用密码登录';
      if (r.code == 40112 || r.code == 40111) {
        await _deviceAuth.clearDeviceToken(account.uid);
      }
      notifyListeners();
      return false;
    }
    return _finishLogin(r.data!);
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
    return _finishLogin(r.data!);
  }

  /// 登录/注册/设备登录共用的收尾：拉 /auth/me → 写账号卡 → 存设备凭据 → 清旧密码。
  /// 是否属于「会话/凭据无效」类错误码（只有这类才该清登录态）。
  static bool _isAuthCode(int code) =>
      code == 401 ||
      code == 40100 ||
      code == 40101 ||
      code == 40110 ||
      code == 40111 ||
      code == 40112;

  Future<bool> _finishLogin(LoginResult result) async {
    // 用户反馈「第一次指纹提示登录过期、第二次才进得去」：换到新 token 后
    // 立刻 me() 偶发失败，重试一次即可恢复，避免白折腾一次验证。
    // 换成新 token 后立刻 me() 偶发失败（弱网 / 服务端重启 / 网关 5xx）。
    // 最多试 3 次；只有真正的鉴权失败才算会话失效 ——
    // 否则会出现「指纹刚验证通过，却提示登录已失效」的矛盾。
    ApiResponse<UserProfile>? me;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await ApiClient.instance.me();
        me = r;
        if (r.ok && r.data != null) break;
        // 鉴权类失败重试无意义
        if (_isAuthCode(r.code)) break;
      } catch (_) {
        me = null;
      }
      if (attempt < 2) {
        await Future<void>.delayed(
            Duration(milliseconds: 400 * (attempt + 1)));
      }
    }
    if (me == null) {
      // 全程网络异常：保留刚换好的凭据，让用户直接重试（不必重新指纹）
      lastLoginError = '网络异常，请稍后重试';
      notifyListeners();
      return false;
    }
    if (!me.ok || me.data == null) {
      if (_isAuthCode(me.code)) {
        // 真会话失效：清干净并回登录页
        ApiClient.instance.clearTokens();
        await ApiClient.instance.clearPersisted();
        _user = null;
        lastLoginError =
            me.message.isNotEmpty ? me.message : '登录已失效，请重新登录';
      } else {
        // 服务端暂时不可用（5xx / 限流等）：不清凭据，提示重试即可
        lastLoginError = '服务器暂时不可用，请稍后重试';
      }
      notifyListeners();
      return false;
    }
    _user = me.data;
    lastLoginError = null;
    sessionExpireReason = null;
    // 登录成功即广播一次数据变更，让仍在错误态/旧数据的页面重新拉取，
    // 避免「指纹已经进去了，页面还是登录已失效」。
    try {
      markDataChanged();
    } catch (_) {}
    try {
      await _rememberLogin(result, me.data!);
    } catch (_) {
      // 本机存储异常不能把已成功的登录打回去。
    }
    // 登录成功即开始计 15 分钟免验证宽限（大退后不用重新指纹）
    try {
      await _deviceAuth.markAuthed();
    } catch (_) {}
    notifyListeners();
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

  /// 退出登录：删当前账号卡 + 删其设备凭据 + best-effort 通知服务端撤销。
  /// 网络失败不阻塞本地清理（PRD §3.7 / R-15 ①）。
  Future<void> logout() async {
    final uid = _user?.id;
    // 接口需要 JWT，必须带着 token 先发请求；失败也不影响本机清理。
    try {
      await ApiClient.instance.logout(revokeDevice: true);
    } catch (_) {}
    ApiClient.instance.clearTokens();
    await ApiClient.instance.clearPersisted();
    _user = null;
    sessionExpireReason = null;
    if (uid != null) {
      await _accounts.remove(uid);
    }
    _deviceAuth.resetFailCount();
    await _deviceAuth.clearLastAuth(); // 主动登出后不得再走 15 分钟免验证
    notifyListeners();
  }

  /// 切换账号：结束当前会话，但**保留**全部账号卡与设备凭据（R-14 ② / R-15 ②）。
  /// 同时清掉落盘的会话 token，避免下次冷启动又被 bootstrap 自动登回旧账号。
  Future<void> switchAccount() async {
    ApiClient.instance.clearTokens();
    await ApiClient.instance.clearPersisted();
    _user = null;
    sessionExpireReason = null;
    _deviceAuth.resetFailCount();
    notifyListeners();
  }

  /// 会话被服务端判定过期（refresh 也失败）：清掉本地登录态，让路由跳回登录页。
  /// 会话失效 ≠ 退出登录：账号卡与设备凭据一律保留。
  void sessionExpired(String reason) {
    _user = null;
    _loading = false;
    sessionExpireReason = reason;
    notifyListeners();
  }

  /// 修改密码成功：后端已 `RevokeAll` 撤销该账号全部会话与设备凭据。
  ///
  /// 本机会话必须立刻作废，否则下一次请求只会拿到 40111 卡在原页；
  /// 当前账号的设备凭据也已失效，一并删除（账号卡保留，仍可密码登录）。
  /// 带上 `revoked` 原因回登录页，由登录页显示「登录已失效，请重新登录」。
  Future<void> passwordChanged() async {
    // 极端情况下（会话已被 401 先清掉）_user 可能为空，回退到最近登录的账号，
    // 保证那份已失效的设备凭据一定被删掉。
    final uid = _user?.id ?? _accounts.defaultAccount?.uid;
    ApiClient.instance.clearTokens();
    await ApiClient.instance.clearPersisted();
    if (uid != null) {
      await _deviceAuth.clearDeviceToken(uid);
    }
    _user = null;
    _loading = false;
    sessionExpireReason = 'revoked';
    notifyListeners();
  }

  /// 回到前台时调用：access 剩余不足 5 分钟主动刷一次，避免第一屏先吃 401。
  Future<void> refreshIfIdle() async {
    if (!isLoggedIn) return;
    final tokenBefore = ApiClient.instance.accessToken;
    final reason = await ApiClient.instance.refreshIfNeeded();
    if (reason.isEmpty || reason == 'network') return;
    // 陈旧刷新守卫：刷新在途期间若已重新登录（如指纹登录换新会话），
    // 这次失败属于旧会话，绝不能清掉新 token（用户反馈「指纹后依旧 token 过期」）。
    if (ApiClient.instance.accessToken != tokenBefore) return;
    ApiClient.instance.clearTokens();
    await ApiClient.instance.clearPersisted();
    sessionExpired(reason);
  }

  void setUser(UserProfile u) {
    _user = u;
    notifyListeners();
  }
}
