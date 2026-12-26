import 'dart:io';

import 'package:dio/dio.dart';
import 'package:family_finance_app/config.dart';
import 'package:family_finance_app/services/accounts.dart';
import 'package:family_finance_app/services/api.dart';
import 'package:family_finance_app/services/auth.dart';
import 'package:family_finance_app/services/device_auth.dart';
import 'package:family_finance_app/services/device_identity.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// v1.2.0 App 侧端到端契约验收（需要本地后端）：
///   cd backend && APP_PORT=28083 CLOUD_SYNC_ENABLED=false SQLITE_PATH=/tmp/kr_e2e.db \
///       go run -tags sqlite .
///   cd app && KEEPRICH_E2E=1 env -u HTTP_PROXY -u HTTPS_PROXY flutter test --no-pub test/e2e_contract_test.dart
///
/// 覆盖：管理员 uid 身份生成邀请码 → 邀请码注册 → 拿到 uid 直接进业务 →
/// 不落任何 token → 冷启动只凭 uid 恢复 → AuthState bootstrap 免登录进壳 →
/// 账号卡一键进入 → 改密后本地回到登录页、新密码再用 uid 登录。
/// flutter_test 默认把全部 HttpClient 请求变成 400；本用例要打真实本地后端，
/// 用基类实现（返回真实 _HttpClient）覆盖掉全局 Mock。
class _RealHttpOverrides extends HttpOverrides {}

void main() {
  const secure = FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));
  const base = 'http://127.0.0.1:28083';

  test(
    'v1.2.0 全链路契约：登录一次拿 uid，之后只凭 uid 同步（无 token）',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = _RealHttpOverrides();
      SharedPreferences.setMockInitialValues(<String, Object>{});
      FlutterSecureStorage.setMockInitialValues(<String, String>{});

      await AppConfig.init();
      await AppConfig.setServerHost(base);
      ApiClient.instance.rebuild();
      await ApiClient.instance.clearPersisted();

      final did = await DeviceIdentity.id();
      final dname = await DeviceIdentity.name();
      const dplatform = 'android';

      // ---- 0. 管理员登录（uid 身份）+ 生成邀请码：裸 Dio 同样只用 X-Finance-UID ----
      final admin = await ApiClient.instance.login(
        'admin',
        'admin123456',
        deviceId: did,
        deviceName: dname,
        platform: dplatform,
      );
      expect(admin.ok, isTrue, reason: admin.message);
      final adminUid = admin.data!.uid;
      expect(ApiClient.instance.uid, adminUid, reason: '登录成功即写入 uid 身份');
      final adminDio = Dio(BaseOptions(
        baseUrl: '$base/api',
        headers: <String, dynamic>{'X-Finance-UID': '$adminUid'},
      ));
      final gen = await adminDio.post('/admin/invite-codes',
          data: <String, dynamic>{
            'count': 2,
            'maxUses': 5,
            'expiresInDays': 7,
            'note': 'app-e2e',
          });
      expect(gen.data['code'], 0);
      final String inviteCode =
          gen.data['data']['codes'][0]['code'] as String;
      expect(inviteCode.length, 8);

      // ---- 1. 邀请码注册 → 直接拿到 uid（注册即登录）----
      final username =
          'e2e${DateTime.now().millisecondsSinceEpoch % 1000000}';
      final reg = await ApiClient.instance.register(
        inviteCode: inviteCode,
        username: username,
        password: 'abc12345',
        confirmPassword: 'abc12345',
        nickname: '联调小满',
        email: 'e2e@example.com',
        deviceId: did,
        deviceName: dname,
        platform: dplatform,
      );
      expect(reg.ok, isTrue, reason: reg.message);
      final uid = reg.data!.uid;
      expect(uid, greaterThan(0));
      expect(ApiClient.instance.uid, uid);
      expect(ApiClient.instance.hasIdentity, isTrue);

      // 硬断言：客户端不落任何 token（服务端响应里即使还带 token 也不落盘）
      expect(await secure.read(key: 'access_token'), isNull);
      expect(await secure.read(key: 'refresh_token'), isNull);
      expect(await secure.read(key: 'access_expire_at'), isNull);

      // ---- 2. 只凭 uid 调业务接口 ----
      final me = await ApiClient.instance.me();
      expect(me.ok, isTrue, reason: me.message);
      expect(me.data!.id, uid);
      expect(me.data!.username, username);
      expect(me.data!.nickname, '联调小满');
      final overview = await ApiClient.instance.overview();
      expect(overview.ok, isTrue, reason: overview.message);
      final family = await ApiClient.instance.getFamily();
      expect(family.data?['family'], isNull,
          reason: '邀请码不绑定家庭：注册出的账号应无家庭');

      // ---- 3. 模拟杀进程重启：只从本地 uid 恢复，免登录 ----
      ApiClient.instance.dropIdentityInMemory();
      expect(ApiClient.instance.hasIdentity, isFalse);
      await ApiClient.instance.loadIdentity();
      expect(ApiClient.instance.uid, uid);
      expect(ApiClient.instance.hasIdentity, isTrue);
      final meAfterRestart = await ApiClient.instance.me();
      expect(meAfterRestart.ok, isTrue, reason: meAfterRestart.message);
      expect(meAfterRestart.data!.username, username);

      // ---- 4. AuthState 全链路：账号卡 + 冷启动 bootstrap 直接进壳 ----
      final accounts = AccountsRepo();
      final deviceAuth = DeviceAuthService();
      accounts.onAccountRemoved = deviceAuth.clearDeviceToken;
      deviceAuth.onCredentialChanged = accounts.markCredential;
      final auth = AuthState(accounts: accounts, deviceAuth: deviceAuth);
      final loggedIn = await auth.login(username, 'abc12345');
      expect(loggedIn, isTrue, reason: auth.lastLoginError ?? '');
      expect(accounts.defaultAccount?.uid, uid);
      expect(accounts.defaultAccount?.username, username);
      expect(accounts.defaultAccount?.nickname, '联调小满');

      // 切走 → 账号卡仍在 → bootstrap 走本地账号卡秒进（不依赖网络）
      await auth.switchAccount();
      expect(auth.isLoggedIn, isFalse);
      expect(accounts.defaultAccount?.uid, uid);
      await auth.bootstrap();
      expect(auth.isLoggedIn, isTrue);
      expect(auth.user?.id, uid);
      expect(auth.user?.nickname, '联调小满');

      // 账号卡一键进入：本地 uid 直接切身份，不发任何请求
      await auth.switchAccount();
      final entered = await auth.enterAccount(accounts.defaultAccount!);
      expect(entered, isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect(ApiClient.instance.uid, uid);

      // ---- 5. 改密：后端撤销会话与设备凭据；客户端本地回登录页，新密码重新拿 uid ----
      final changed =
          await ApiClient.instance.changePassword('abc12345', 'def67890');
      expect(changed.ok, isTrue, reason: changed.message);
      await auth.passwordChanged();
      expect(auth.isLoggedIn, isFalse);
      expect(auth.sessionExpireReason, 'revoked');
      expect(accounts.defaultAccount?.username, username);
      expect(await secure.read(key: 'device_cred_$uid'), isNull);

      final relogin = await auth.login(username, 'def67890');
      expect(relogin, isTrue, reason: auth.lastLoginError ?? '');
      expect(auth.isLoggedIn, isTrue);
      expect(ApiClient.instance.uid, uid);
    },
    skip: Platform.environment['KEEPRICH_E2E'] == '1'
        ? false
        : '需要本地后端（KEEPRICH_E2E=1 + 28083 端口）',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}