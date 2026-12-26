import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:home_widget/home_widget.dart';
import 'package:provider/provider.dart';

import '../services/auth.dart';
import 'bookkeeping_page.dart';
import '../theme.dart';

/// 开屏页：金沙池全景 + 金色标语（背景由全局 GoldSandBackground 提供）
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});
  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with TickerProviderStateMixin {
  late AnimationController _fadeController;
  late AnimationController _slideController;
  late AnimationController _ringController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim1;
  late Animation<Offset> _slideAnim2;
  Future<Uri?>? _launchUri;
  Timer? _minTimer;
  Timer? _safetyTimer;
  VoidCallback? _authListener;
  bool _minElapsed = false;
  bool _ready = false;
  bool _navigated = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _fadeAnim = CurvedAnimation(parent: _fadeController, curve: Curves.easeOut);

    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _slideAnim1 = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(
        CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic));
    _slideAnim2 = Tween<Offset>(
      begin: const Offset(0, 0.5),
      end: Offset.zero,
    ).animate(
        CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic));

    _ringController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();

    _fadeController.forward();
    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted) _slideController.forward();
    });

    // 跳转时机：登录态一就绪就走，最短 700ms、最长 5 秒
    _startGate();
  }

  /// 开屏只做一次短动画：登录态一就绪就跳，不再固定等 3.2 秒。
  /// 最短展示 1 秒（让开屏动画看得完整），最长 5 秒兜底。
  /// 用「计时器 + 监听」而不是轮询等待，结束时能把计时器全部取消，
  /// 否则 widget 测试会因为残留 Timer 判失败。
  void _startGate() {
    // 小组件 deeplink 查询与登录态检查**并行**：串行会让冷启动多等几百毫秒
    _launchUri = HomeWidget.initiallyLaunchedFromHomeWidget()
        .timeout(const Duration(milliseconds: 900), onTimeout: () => null)
        .catchError((_) => null);
    _minTimer = Timer(const Duration(seconds: 1), () {
      _minElapsed = true;
      _go();
    });
    _safetyTimer = Timer(const Duration(seconds: 5), () {
      _ready = true;
      _go();
    });
    final auth = context.read<AuthState>();
    if (!auth.loading) {
      _ready = true;
      _go();
    } else {
      _authListener = () {
        if (!auth.loading) {
          _ready = true;
          _go();
        }
      };
      auth.addListener(_authListener!);
    }
  }

  Future<void> _go() async {
    if (_navigated || !_minElapsed || !_ready || !mounted) return;
    _navigated = true;
    _minTimer?.cancel();
    _safetyTimer?.cancel();
    if (_authListener != null) {
      context.read<AuthState>().removeListener(_authListener!);
    }
    final auth = context.read<AuthState>();
    String dest;
    if (auth.isLoggedIn) {
      // 桌面小卡片深链：加号直达记账并直接弹出表单，其余进总览
      dest = '/overview';
      try {
        final uri = await (_launchUri ??
            HomeWidget.initiallyLaunchedFromHomeWidget());
        if (uri != null && (uri.host == 'new' || uri.host == 'bookkeeping')) {
          dest = '/bookkeeping';
          BookkeepingPage.requestAdd();
        }
      } catch (_) {}
    } else {
      dest = '/login';
    }
    if (!mounted) return;
    // 离场过渡：开屏内容先淡出 + 轻微放大 160ms 再换页，
    // 避免开屏标语与首页内容在同一帧叠在一起闪一下。
    if (!MediaQuery.disableAnimationsOf(context)) {
      setState(() => _leaving = true);
      await Future<void>.delayed(const Duration(milliseconds: 160));
      if (!mounted) return;
    }
    context.go(dest);
  }

  @override
  void dispose() {
    _minTimer?.cancel();
    _safetyTimer?.cancel();
    if (_authListener != null) {
      try {
        context.read<AuthState>().removeListener(_authListener!);
      } catch (_) {}
    }
    _fadeController.dispose();
    _slideController.dispose();
    _ringController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 中心压暗，保证金色标语在金币堆上依然可读
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                radius: 0.8,
                colors: [
                  Color(0xC407070B),
                  Color(0x8C07070B),
                  Color(0x0007070B),
                ],
                stops: [0.0, 0.55, 1.0],
              ),
            ),
          ),
          Center(
            child: AnimatedOpacity(
              opacity: _leaving ? 0 : 1,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              child: AnimatedScale(
                scale: _leaving ? 1.04 : 1,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                child: FadeTransition(
              opacity: _fadeAnim,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedBuilder(
                    animation: _ringController,
                    builder: (_, __) => Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(
                          transform:
                              GradientRotation(_ringController.value * 6.283),
                          colors: const [
                            Color(0xFFFFE9B8),
                            Color(0xFFC8912F),
                            Color(0xFFFFC65C),
                            Color(0xFFC8912F),
                            Color(0xFFFFE9B8),
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.gold.withValues(alpha: 0.45),
                            blurRadius: 30,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(3),
                      child: Container(
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFFFFC65C),
                        ),
                        padding: const EdgeInsets.all(8),
                        // 与登录页一致：圆形裁剪 + cover，方形位图不再露出黑边
                        child: ClipOval(
                          child: Image.asset(
                            'assets/images/icon.png',
                            fit: BoxFit.cover,
                            errorBuilder: (ctx, err, st) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 40),
                  SlideTransition(
                    position: _slideAnim1,
                    child: _goldText('让财务透明', 28),
                  ),
                  const SizedBox(height: 10),
                  SlideTransition(
                    position: _slideAnim2,
                    child: _goldText('让资产永存', 28),
                  ),
                  const SizedBox(height: 46),
                  FadeTransition(
                    opacity: _fadeAnim,
                    child: Text(
                      'F A M I L Y   F I N A N C E',
                      style: TextStyle(
                        color: AppTheme.gold.withValues(alpha: 0.55),
                        fontSize: 11,
                        letterSpacing: 4,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _goldText(String text, double size) {
    // 继承主题字体（Noto Sans SC），否则首帧可能回退成无中文字形的字体
    final base = Theme.of(context).textTheme.headlineMedium;
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (rect) => const LinearGradient(
        colors: [Color(0xFFFFEFC8), Color(0xFFFFC65C), Color(0xFFD9A03A)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(rect),
      child: Text(
        text,
        style: base?.copyWith(
              fontSize: size,
              fontWeight: FontWeight.w300,
              letterSpacing: 8,
            ) ??
            TextStyle(fontSize: size, letterSpacing: 8),
      ),
    );
  }
}
