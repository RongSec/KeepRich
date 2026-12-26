import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'glass.dart';
import 'pages/admin/admin_home_page.dart';
import 'pages/admin/admin_login_page.dart';
import 'pages/big_purchase_page.dart';
import 'pages/bookkeeping_page.dart';
import 'pages/devices_page.dart';
import 'pages/family_page.dart';
import 'pages/home_page.dart';
import 'pages/login_page.dart';
import 'pages/plan_page.dart';
import 'pages/register_page.dart';
import 'pages/security_page.dart';
import 'pages/settings_page.dart' show UserManagementPage;
import 'pages/splash_page.dart';
import 'services/accounts.dart';
import 'services/api.dart';
import 'services/api_cache.dart';
import 'services/bucket_store.dart';
import 'services/local_ledger.dart';
import 'services/widget_link.dart';
import 'services/auth.dart';
import 'services/device_auth.dart';
import 'services/notify.dart';
import 'services/sync_status.dart';
import 'services/theme_controller.dart';
import 'services/web_updater.dart';
import 'theme.dart';
import 'widgets/hourglass_sand.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 全局错误兜底：框架异常与未捕获异步错误（如托管网关不支持 WebSocket 时
  // 浏览器抛的 onerror）记录即止，绝不让它们打断 UI 或冒成页面级错误
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  runZonedGuarded(() async {
    // 只支持竖屏：手机开启自动旋转时，横过来也不跟着转。
    // Android 侧另有 AndroidManifest 的 screenOrientation="portrait" 兜底。
    if (!kIsWeb) {
      await SystemChrome.setPreferredOrientations(
        const [DeviceOrientation.portraitUp],
      );
    }
    // 先读本地保存的服务端地址，再建连接（否则会先连到默认地址）
    await AppConfig.init();
    runApp(const AppRoot());
  }, (e, s) {
    assert(() {
      // ignore: avoid_print
      print('[uncaught] $e');
      return true;
    }());
  });
}

class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> with WidgetsBindingObserver {
  final _accounts = AccountsRepo();
  final _deviceAuth = DeviceAuthService();
  final _notify = NotifyService();
  final _theme = ThemeController();
  late final AuthState _auth;
  /// 离线队列周期补发（网络恢复后无需重启 App）
  Timer? _offlineSyncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // 双向同步：账号被移除/淘汰时删设备凭据；凭据写/删时更新账号卡标志。
    _accounts.onAccountRemoved = _deviceAuth.clearDeviceToken;
    _deviceAuth.onCredentialChanged = _accounts.markCredential;
    _auth = AuthState(accounts: _accounts, deviceAuth: _deviceAuth);
    _bootstrap();
    _notify.initLocalNotifications();
    _offlineSyncTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_auth.isLoggedIn) unawaited(ApiClient.instance.syncPending());
    });
    _auth.addListener(_onAuthChanged);
    // Web 端：检查是否有新的前端构建，有则提示刷新
    WebUpdater.instance.start();
  }

  /// 本机账号仓库与设备能力先就绪，再恢复会话（冷启动 ≤1.5s 纯本地渲染）。
  Future<void> _bootstrap() async {
    // 本地快照先预加载进内存：后面所有数据读取都能同步命中，零等待
    await ApiCache.instance.preload();
    await LocalLedger.instance.preload();
    await BucketStore.instance.preload();
    await _accounts.load();
    await _deviceAuth.init();
    await _auth.bootstrap();
    // 离线队列补发 + 静默暖机同步：都不阻塞首屏
    unawaited(ApiClient.instance.syncPending());
    ApiClient.instance.warmUp();
    // 主题偏好（跟随系统/浅色/深色），失败静默走默认
    await _theme.load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_auth.isLoggedIn) {
        // token 机制已撤销：不再做「token 快过期 → 刷新 → 失败踢登录」这一套。
        // 回前台直接静默同步数据即可。
        // 同步状态轮询在后台被暂停过，这里清零失败计数并立刻拉一次，
        // 否则会先弹一条「云端同步暂时失败」的假故障。
        unawaited(SyncStatusService.instance.resume());
        unawaited(ApiClient.instance.syncPending());
        ApiClient.instance.warmUp();
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // 后台暂停轮询，避免系统挂起网络后连续失败被误判为同步失败
      SyncStatusService.instance.pause();
    }
  }

  void _onAuthChanged() {
    if (_auth.isLoggedIn) {
      _notify.connect();
      _notify.loadUnreadCount();
      // 云端快照同步状态：登录后开始 60s 轮询（R-11）
      SyncStatusService.instance.start();
    } else {
      _notify.disconnect();
      SyncStatusService.instance.stop();
    }
  }

  @override
  void dispose() {
    _offlineSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _auth.removeListener(_onAuthChanged);
    _notify.dispose();
    _theme.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _auth),
        ChangeNotifierProvider.value(value: _notify),
        ChangeNotifierProvider.value(value: _accounts),
        ChangeNotifierProvider.value(value: _deviceAuth),
        ChangeNotifierProvider.value(value: _theme),
      ],
      child: _AppShell(auth: _auth),
    );
  }
}

class _AppShell extends StatefulWidget {
  final AuthState auth;
  const _AppShell({required this.auth});

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  /// 用来在跳登录页前清掉上一页残留的错误提示
  static final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    // 热启动深链：App 在后台时点小卡片 → MainActivity.onNewIntent → 这里
    WidgetLinkService.onLink = (uri) {
      if (!widget.auth.isLoggedIn) return;
      try {
        final u = Uri.parse(uri);
        if (u.host == 'new' || u.host == 'bookkeeping') {
          BookkeepingPage.requestAdd();
          _router.go('/bookkeeping');
        } else {
          _router.go('/overview');
        }
      } catch (_) {}
    };
    WidgetLinkService.start();
  }

  /// 路由器只创建一次：主题切换会重建 MaterialApp，若在 build 里 new GoRouter
  /// 会重置导航栈回到首页（模拟器实测抓到的 bug）。
  /// 主题切换时强制路由重建页面：GoRouter 会缓存子页，不刷新则页面颜色
  /// 停留在旧主题（用户反馈"切主题后要刷新一下才准确"）。
  /// late final 首次访问在 build 内，context 可用。
  late final GoRouter _router = GoRouter(
      refreshListenable:
          Listenable.merge([widget.auth, context.read<ThemeController>()]),
      initialLocation: '/splash',
      redirect: (ctx, state) {
        final loc0 = state.matchedLocation;
        // 桌面小卡片深链（foreverrich://…）落地时 go_router 收到的 location 是
        // 空路径 "/"；必须**先于 loading 判断**兜到开屏，否则首帧会闪
        // 「Page Not Found / no routes for location: /」。
        if (loc0 == '/' || loc0.isEmpty) return '/splash';
        if (widget.auth.loading) return null;
        final loc = state.matchedLocation;
        // 开屏页不重定向
        if (loc == '/splash') return null;
        // 管理后台区域独立鉴权
        if (loc.startsWith('/admin')) {
          if (loc == '/admin/login') return null;
          if (!widget.auth.isLoggedIn) return '/admin/login';
          if (widget.auth.user?.role != 'admin') return '/admin/login';
          return null;
        }
        // 未登录可进：登录页 + 注册页
        final openWhenLoggedOut = loc == '/login' || loc == '/register';
        if (!widget.auth.isLoggedIn) return openWhenLoggedOut ? null : '/login';
        // 已登录还停在登录/注册页 → 直接进概览
        if (openWhenLoggedOut) return '/overview';
        return null;
      },
      routes: [
        GoRoute(path: '/splash', builder: (_, __) => SplashPage()),
        // 登录 / 注册也是透明页面：用不透明衬底转场（未登录 → 星空饱满 dimmed:false），
        // 否则 登录→注册 推入时两页互透；登录成功 go('/overview') 也由衬底盖实。
        GoRoute(
            path: '/login',
            pageBuilder: (_, st) =>
                _glassSubPage(st, const LoginPage(), dimmed: false)),
        GoRoute(
            path: '/register',
            pageBuilder: (_, st) =>
                _glassSubPage(st, const RegisterPage(), dimmed: false)),
        GoRoute(
            path: '/admin/login', builder: (_, __) => AdminLoginPage()),
        GoRoute(path: '/admin', builder: (_, __) => AdminShell()),
        // 壳的四个 tab 路由：CustomTransitionPage + 不透明衬底（与子页同一套转场），
        // 壳内跳转已改为 HomeShell.switchTab（不新增路由）；这里兜底深链 / go()。
        GoRoute(
            path: '/overview',
            pageBuilder: (_, st) => _glassSubPage(st, HomePage(tab: 0))),
        GoRoute(
            path: '/future',
            pageBuilder: (_, st) => _glassSubPage(st, HomePage(tab: 1))),
        GoRoute(
            path: '/bookkeeping',
            pageBuilder: (_, st) => _glassSubPage(st, HomePage(tab: 2))),
        GoRoute(
            path: '/settings',
            pageBuilder: (_, st) => _glassSubPage(st, HomePage(tab: 3))),
        GoRoute(
            path: '/family',
            pageBuilder: (_, st) =>
                _glassSubPage(st, const FamilyManagePage())),
        GoRoute(
            path: '/plan',
            pageBuilder: (_, st) => _glassSubPage(st, const PlanPage())),
        GoRoute(
            path: '/big-purchase',
            pageBuilder: (_, st) =>
                _glassSubPage(st, const BigPurchasePage())),
        GoRoute(
            path: '/security',
            pageBuilder: (_, st) => _glassSubPage(st, const SecurityPage())),
        GoRoute(
            path: '/users',
            pageBuilder: (_, st) =>
                _glassSubPage(st, const UserManagementPage())),
        GoRoute(
            path: '/devices',
            pageBuilder: (_, st) => _glassSubPage(st, const DevicesPage())),
      ],
    );

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      scaffoldMessengerKey: scaffoldMessengerKey,
      title: '永远富裕',
      debugShowCheckedModeBanner: false,
      // 三档主题：跟随系统 / 浅色 / 深色（设置页可切，shared_preferences 持久化）
      themeMode: context.watch<ThemeController>().themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      routerConfig: _router,
      // 沙漏背景铺在最底层：登录前饱满、登录后变淡。
      // 同时把当前亮度注入 AppTheme 令牌（text/glass 等运行时 getter），整树随之换色。
      builder: (ctx, child) {
        final brightness = Theme.of(ctx).brightness;
        AppTheme.setBrightness(brightness);
        // 全局状态栏/导航栏样式：无 AppBar 的页面也生效（随主题）
        SystemChrome.setSystemUIOverlayStyle(brightness == Brightness.dark
            ? const SystemUiOverlayStyle(
                statusBarIconBrightness: Brightness.light,
                systemNavigationBarColor: Color(0xF20C0C12),
                systemNavigationBarIconBrightness: Brightness.light,
              )
            : const SystemUiOverlayStyle(
                statusBarIconBrightness: Brightness.dark,
                systemNavigationBarColor: Colors.white,
                systemNavigationBarIconBrightness: Brightness.dark,
              ));
        return Stack(
          fit: StackFit.expand,
          children: [
            HourglassSandBackground(dimmed: widget.auth.isLoggedIn, density: 1.0),
            if (child != null) child,
          ],
        );
      },
    );
  }
}


/// 推入式子页统一转场：不透明星空衬底 + 从右滑入（8% 位移），
/// 280ms ease-out（Cubic(0.16,1,0.3,1)）；系统关闭动画时直接静态切换。
///
/// 为什么不用默认转场：深色模式页面 Scaffold 透明，默认的淡入淡出会让新旧两页
/// 互相透出（重影）；衬底不透明 + 纯位移滑入（不叠淡入，透明度 <1 时旧页会
/// 透出 8% 残影）后，进入 / 返回都干净无叠影。
Page<void> _glassSubPage(GoRouterState state, Widget child,
    {bool dimmed = true}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    name: state.fullPath,
    child: GlassRouteBackdrop(dimmed: dimmed, child: child),
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      final slide = Tween<Offset>(
        begin: const Offset(0.08, 0),
        end: Offset.zero,
      )
          .chain(CurveTween(curve: const Cubic(0.16, 1.0, 0.30, 1.0)))
          .animate(animation);
      return SlideTransition(position: slide, child: child);
    },
  );
}
