import 'dart:convert';
import 'dart:io';

import 'package:family_finance_app/config.dart';
import 'package:family_finance_app/services/api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// flutter_test 默认把全部 HttpClient 请求变成 400；本文件用本地 HttpServer
/// 模拟 401 响应，需要真实网络栈。
class _RealHttpOverrides extends HttpOverrides {}

/// token 机制已撤销（用户口径：登录一次拿 uid，之后只凭 uid 同步）。
/// 本文件验证：服务端再回 40110 / 40111（会话闲置 / 已撤销）时，
///   - 不会去请求 /auth/refresh；
///   - 不会清掉 uid 身份；
///   - 后续请求依旧带着 X-Finance-UID。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  final seenPaths = <String>[];
  final seenUidHeaders = <String?>[];

  setUp(() async {
    seenPaths.clear();
    seenUidHeaders.clear();
    HttpOverrides.global = _RealHttpOverrides();
    SharedPreferences.setMockInitialValues(<String, Object>{'fw_uid': 7});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    await AppConfig.init();
    await AppConfig.setServerHost('http://127.0.0.1:${server.port}');
    ApiClient.instance.rebuild();
    await ApiClient.instance.loadIdentity();
  });

  tearDown(() async {
    await server.close(force: true);
  });

  void serveCode(int code, String message) {
    server.listen((HttpRequest req) async {
      seenPaths.add(req.uri.path);
      seenUidHeaders.add(req.headers.value('X-Finance-UID'));
      req.response.statusCode = 401;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(<String, dynamic>{
        'code': code,
        'message': message,
      }));
      await req.response.close();
    });
  }

  Future<void> fireBusinessRequest() async {
    try {
      await ApiClient.instance.overview();
    } catch (_) {
      // 401 由业务页自行兜底；本用例只关心 uid 身份与是否走 refresh。
    }
  }

  for (final entry in <(int, String)>[
    (40110, '已超过 24 小时未使用，请重新验证身份'),
    (40111, '登录已失效，请重新登录'),
  ]) {
    test('${entry.$1} 不再刷新 token、不清 uid、不踢登录', () async {
      serveCode(entry.$1, entry.$2);
      await fireBusinessRequest();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 1) 绝不请求 /auth/refresh
      expect(seenPaths.where((p) => p.contains('/auth/refresh')), isEmpty,
          reason: 'token 机制已撤销，不应再有任何 refresh 请求');
      // 2) uid 身份必须还在
      expect(ApiClient.instance.hasIdentity, isTrue);
      expect(ApiClient.instance.uid, 7);
      // 3) 请求只带 X-Finance-UID
      expect(seenUidHeaders.first, '7');

      // 4) 再发一次仍然带 uid 身份（不会因为上一次 401 变成匿名）
      final before = seenPaths.length;
      await fireBusinessRequest();
      expect(seenPaths.length, greaterThan(before));
      expect(seenUidHeaders.last, '7');
      expect(ApiClient.instance.uid, 7);
    });
  }

  test('loadIdentity 会清掉旧版本残留的 token 落盘', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'fw_uid': 7,
      'access_token': 'legacy-access',
      'refresh_token': 'legacy-refresh',
      'tok_access_token': 'legacy-web-access',
      'tok_refresh_token': 'legacy-web-refresh',
    });
    FlutterSecureStorage.setMockInitialValues(<String, String>{
      'access_token': 'secure-access',
      'refresh_token': 'secure-refresh',
      'access_expire_at': '1799999999000',
    });

    await ApiClient.instance.loadIdentity();

    expect(ApiClient.instance.uid, 7);
    final p = await SharedPreferences.getInstance();
    expect(p.getString('access_token'), isNull);
    expect(p.getString('refresh_token'), isNull);
    expect(p.getString('tok_access_token'), isNull);
    expect(p.getString('tok_refresh_token'), isNull);
    const secure = FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true));
    expect(await secure.read(key: 'access_token'), isNull);
    expect(await secure.read(key: 'refresh_token'), isNull);
    expect(await secure.read(key: 'access_expire_at'), isNull);
  });

  test('uid 身份下登录接口只认 uid：登录成功即写入身份，不落 token', () async {
    server.listen((HttpRequest req) async {
      seenPaths.add(req.uri.path);
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(<String, dynamic>{
        'code': 0,
        'message': 'ok',
        'data': <String, dynamic>{
          'accessToken': 'server-still-issues-tokens',
          'refreshToken': 'server-still-issues-refresh',
          'expiresIn': 900,
          'uid': 42,
          'role': 'user',
          'nickname': 'n',
          'avatar': '',
        },
      }));
      await req.response.close();
    });

    final r = await ApiClient.instance.login('alice', 'secret123');
    expect(r.ok, isTrue);
    expect(ApiClient.instance.uid, 42);
    expect(ApiClient.instance.hasIdentity, isTrue);
    final p = await SharedPreferences.getInstance();
    final secure = FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true));
    // 服务端即使还返回 token，客户端也一律不落盘（撤销 token 机制的硬断言）
    expect(p.containsKey('access_token'), isFalse);
    expect(await secure.read(key: 'access_token'), isNull);
    expect(await secure.read(key: 'refresh_token'), isNull);
  });
}