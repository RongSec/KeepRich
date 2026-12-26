import 'dart:convert';
import 'dart:io';

import 'package:family_finance_app/config.dart';
import 'package:family_finance_app/pages/home_page.dart';
import 'package:family_finance_app/services/api.dart';
import 'package:family_finance_app/services/api_cache.dart';
import 'package:family_finance_app/services/local_ledger.dart';
import 'package:family_finance_app/services/accounts.dart';
import 'package:family_finance_app/services/auth.dart';
import 'package:family_finance_app/services/device_auth.dart';
import 'package:family_finance_app/services/notify.dart';
import 'package:family_finance_app/services/offline_queue.dart';
import 'package:family_finance_app/services/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 回归：总览「未来财富（折现）」/ 消费额度「去记账」曾用 context.push 再压一个
/// HomePage 路由（壳内 tab 重复入栈），两页 Scaffold 透明 → 转场互相透出（重叠），
/// 目标页还多出返回箭头。修复后必须走 HomeShell.switchTab：只切 IndexedStack。
class _RealHttpOverrides extends HttpOverrides {}

Map<String, dynamic> _ok(Object? data) =>
    <String, dynamic>{'code': 0, 'message': '', 'data': data};

Map<String, dynamic> _overviewJson() => <String, dynamic>{
      'consumptionBalance': 300.5,
      'remainingBudget': 500,
      'savingBalance': 1000,
      'investmentBalance': 2000,
      'emergencyBalance': 300,
      'pensionBalance': 400,
      'futureWealth': 12345.6,
      'allocation': <String, dynamic>{
        'monthlyIncome': 10000,
        'consumptionThisMonth': 800,
        'consumptionTarget': 800,
      },
      'topPurchases': <dynamic>[],
    };

Future<void> _respond(HttpRequest req, Map<String, dynamic> body) async {
  req.response.statusCode = 200;
  req.response.headers.contentType = ContentType.json;
  req.response.write(jsonEncode(body));
  await req.response.close();
}

Future<void> _settle(WidgetTester tester, {int rounds = 24}) async {
  for (var i = 0; i < rounds; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<void> _burnPendingTimers(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;

  setUp(() async {
    HttpOverrides.global = _RealHttpOverrides();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    await ApiCache.instance.clearAll();
    await LocalLedger.instance.clear();
    await OfflineQueue.instance.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      if (path.endsWith('/overview/chart')) {
        await _respond(
            req, _ok(<String, dynamic>{'wealth': <dynamic>[], 'categoryPie': <dynamic>[]}));
      } else if (path.endsWith('/overview')) {
        await _respond(req, _ok(_overviewJson()));
      } else if (path.endsWith('/transactions')) {
        await _respond(req, _ok(<String, dynamic>{'list': <dynamic>[], 'total': 0}));
      } else {
        await _respond(req, _ok(<String, dynamic>{}));
      }
    });
    await AppConfig.init();
    await AppConfig.setServerHost('http://127.0.0.1:${server.port}');
    ApiClient.instance.rebuild();
    await ApiClient.instance.setIdentity(1);
  });

  tearDown(() async {
    await server.close(force: true);
  });

  testWidgets('总览点「未来财富（折现）」→ 切到未来 tab，不压新路由', (tester) async {
    tester.view.physicalSize = const Size(1280, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final accounts = AccountsRepo();
    final deviceAuth = DeviceAuthService();
    final auth = AuthState(accounts: accounts, deviceAuth: deviceAuth);
    addTearDown(() {
      auth.dispose();
      accounts.dispose();
      deviceAuth.dispose();
    });
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: NotifyService()),
        ChangeNotifierProvider.value(value: accounts),
        ChangeNotifierProvider.value(value: deviceAuth),
        ChangeNotifierProvider.value(value: ThemeController()),
      ],
      child: const MaterialApp(home: HomePage(tab: 0)),
    ));
    await _settle(tester);

    expect(find.text('未来财富（折现）'), findsOneWidget);

    await tester.tap(find.text('未来财富（折现）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _settle(tester, rounds: 8);

    // 未来财务页成为唯一可见 tab
    expect(find.text('未来财务'), findsOneWidget);
    expect(find.text('未来财富（折现）'), findsNothing, reason: '总览应已离屏');
    // 没有新路由入栈：不能 pop，也没有返回箭头
    final nav = Navigator.of(tester.element(find.byType(HomePage)));
    expect(nav.canPop(), isFalse, reason: '壳内切 tab 不得新增路由');
    expect(find.byType(BackButton), findsNothing);

    await _burnPendingTimers(tester);
  });
}