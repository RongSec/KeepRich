import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// 全局主题：浅色 / 深色 / 跟随系统。
///
/// 设计依据：apple-design-skill（Apple HIG）
/// - 系统语义色，深浅两套，文本对比度 ≥ 4.5:1（小字）/ 3:1（大字与粗体）
/// - 触控目标 ≥ 44×44 pt
/// - 中文字体 Noto Sans SC，字号采用 iOS 文本层级（正文 17、脚注 11）
/// - 分组圆角 14pt，控件圆角 10pt，间距 8/12/16/20/24
///
/// 令牌是亮度感知的运行时 getter：`MaterialApp.builder` 构建期调用
/// [AppTheme.setBrightness] 注入当前亮度，旧用法 `AppTheme.text` 无需改写。
class AppTheme {
  AppTheme._();

  static Brightness _brightness = Brightness.dark;
  static void setBrightness(Brightness b) => _brightness = b;
  static Brightness get brightness => _brightness;
  static bool get isDark => _brightness == Brightness.dark;
  static bool get _isDark => _brightness == Brightness.dark;

  // ---------------------------------------------------------- 品牌色（保留）
  /// 品牌金：仅用于财富数字、图表与标识；不再作为全局主按钮色（对比度不足）
  static const Color gold = Color(0xFFFFC65C);
  static const Color goldLight = Color(0xFFFFE3A3);
  static const Color goldDeep = Color(0xFFC8912F);

  /// 系统蓝（HIG 主操作色，白字对比度达标：light #0071EC / dark #0A84FF）
  static const Color accentLight = Color(0xFF0071EC);
  static const Color accentDark = Color(0xFF0A84FF);

  Color get accent => _isDark ? accentDark : accentLight;
  Color get accentText =>
      _isDark ? const Color(0xFF3F9EFF) : const Color(0xFF0062CE);

  // ------------------------------------------------------------ 语义色
  /// grouped 背景
  static Color get bg =>
      _isDark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);

  /// 卡片 / 分组单元格
  static Color get glass =>
      _isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);

  /// 次级填充（输入框 / chip）
  static Color get glassSoft =>
      _isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EE);

  /// 主标签
  static Color get text =>
      _isDark ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E);

  /// 次标签（rgba(60,60,67,0.73) / rgba(235,235,245,0.6)）
  static Color get textDim =>
      _isDark ? const Color(0x99EBEBF5) : const Color(0xFF3C3C4399);

  /// 分隔线
  static Color get line => _isDark
      ? const Color(0x545458)
      : const Color(0xFF3C3C432E);

  /// 页面底：深色透明让星空透出（星夜玻璃世界），浅色保持 grouped 纸白
  static Color get scaffoldBg => _isDark ? Colors.transparent : bg;
  static Color get navBg =>
      _isDark ? const Color(0xF21C1C1E) : const Color(0xF7FFFFFF);
  static Color get navBorder =>
      _isDark ? const Color(0x3D3D3D) : const Color(0xFFE4E4EA);
  static Color get navShadow => _isDark
      ? Colors.black.withValues(alpha: 0.5)
      : Colors.black.withValues(alpha: 0.08);
  static Color get cardBorder =>
      _isDark ? const Color(0x2C2C2E) : const Color(0xFFE4E4EA);

  /// 财务语义色（国内习惯：涨/收入为红，支出/跌为绿）
  // 收支语义色（用户口径）：收入 = 绿、支出 = 红（与 Design.income/expense 一致）
  static const Color income = Color(0xFF52D49A);
  static const Color expense = Color(0xFFFF726D);

  // ------------------------------------------------------------ 尺寸令牌
  static const double radiusCard = 14;
  static const double radiusControl = 10;
  static const double spaceXS = 8;
  static const double spaceS = 12;
  static const double spaceM = 16;
  static const double spaceL = 20;
  static const double spaceXL = 24;
  static const double hitTarget = 44;

  /// 卡片统一形状（HIG 分组圆角 14，低对比描边）
  static BoxDecoration glassCard({double radius = radiusCard, Color? color}) =>
      BoxDecoration(
        color: color ?? glass,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: cardBorder, width: 0.5),
      );

  // ------------------------------------------------------------ 文本层级
  static TextStyle _type(double size, FontWeight weight, Color color) =>
      GoogleFonts.notoSansSc(
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: 1.35,
      );

  static TextStyle get largeTitle => _type(34, FontWeight.w700, text);
  static TextStyle get title => _type(22, FontWeight.w700, text);
  static TextStyle get headline => _type(20, FontWeight.w600, text);
  static TextStyle get body => _type(17, FontWeight.w400, text);
  static TextStyle get footnote => _type(13, FontWeight.w400, textDim);
  static TextStyle get caption => _type(11, FontWeight.w400, textDim);

  // ------------------------------------------------------------ 主题构建
  static ThemeData dark() => _build(Brightness.dark);
  static ThemeData light() => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final fg = dark ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E);
    final dim = dark ? const Color(0x99EBEBF5) : const Color(0xFF3C3C4399);
    final card = dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
    final grouped = dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
    final separator = dark ? const Color(0x545458) : const Color(0xFF3C3C432E);
    final inputBorder = dark ? const Color(0x38FFFFFF) : const Color(0x24000000);
    final accent = dark ? accentDark : accentLight;
    final accentTxt = dark ? const Color(0xFF3F9EFF) : const Color(0xFF0062CE);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: Colors.white,
      primaryContainer: dark ? const Color(0xFF0B3D76) : const Color(0xFFD6E9FF),
      onPrimaryContainer: fg,
      secondary: accentTxt,
      onSecondary: Colors.white,
      tertiary: goldDeep,
      onTertiary: dark ? const Color(0xFF1C1C1E) : Colors.white,
      surface: card,
      onSurface: fg,
      surfaceContainerHighest:
          dark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EE),
      onSurfaceVariant: dim,
      outline: separator,
      error: dark ? const Color(0xFFFF453A) : const Color(0xFFD32F2F),
      onError: Colors.white,
    );

    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      brightness: brightness,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      // 深色：透明，露出最底层的静态金色星空；浅色：纸白
      scaffoldBackgroundColor: dark ? Colors.transparent : grouped,
      canvasColor: dark ? Colors.transparent : grouped,
    );

    return base.copyWith(
      textTheme: GoogleFonts.notoSansScTextTheme(base.textTheme).apply(
        bodyColor: fg,
        displayColor: fg,
      ),
      iconTheme: IconThemeData(color: dim, size: 22),
      appBarTheme: AppBarTheme(
        // 兜底：App 内页面用 GlassAppBar（真磨砂）；这里给默认 AppBar 半透底
        backgroundColor: dark ? const Color(0x8F0E0E16) : const Color(0xB8F4F4F8),
        surfaceTintColor: Colors.transparent,
        foregroundColor: fg,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: GoogleFonts.notoSansSc(
          color: fg,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          systemNavigationBarColor: dark ? const Color(0xFF0A0A10) : grouped,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        // 烟色玻璃：深色半透（星空隐约透出），浅色纸白
        color: dark ? const Color(0xB8141420) : card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
              color: dark ? const Color(0x24FFFFFF) : separator.withValues(alpha: 0.35),
              width: 0.8),
        ),
        margin: EdgeInsets.zero,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? const Color(0xF214141C) : card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: GoogleFonts.notoSansSc(
          color: fg, fontSize: 20, fontWeight: FontWeight.w600),
        contentTextStyle: GoogleFonts.notoSansSc(color: dim, fontSize: 15),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dark ? const Color(0xF014141C) : card,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: dark ? const Color(0xF014141C) : card,
        elevation: 0,
        modalElevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
      dividerTheme: DividerThemeData(color: separator, thickness: 0.5, space: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(88, hitTarget),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusControl)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentTxt,
          minimumSize: const Size(44, hitTarget),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accentTxt,
          minimumSize: const Size(44, hitTarget),
          side: BorderSide(color: inputBorder),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusControl)),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(hitTarget, hitTarget),
          foregroundColor: accentTxt,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF),
        labelStyle: TextStyle(color: dim, fontSize: 15),
        hintStyle: TextStyle(color: dim.withValues(alpha: 0.85), fontSize: 15),
        prefixIconColor: dim,
        suffixIconColor: dim,
        // 输入框描边要看得见：深色用 22% 白，浅色用 14% 黑
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: BorderSide(color: inputBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: BorderSide(color: inputBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: BorderSide(color: accent, width: 1.6),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor:
            dark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EE),
        height: 64,
        elevation: 0,
        labelTextStyle: WidgetStateProperty.all(
          TextStyle(color: dim, fontSize: 11, fontWeight: FontWeight.w500),
        ),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? accentTxt : dim,
            size: 24)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
          selectedBackgroundColor: accent,
          foregroundColor: dim,
          selectedForegroundColor: Colors.white,
          minimumSize: const Size(64, 36),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor:
            dark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EE),
        selectedColor: accent.withValues(alpha: 0.18),
        labelStyle: TextStyle(color: fg, fontSize: 14),
        side: BorderSide(color: separator.withValues(alpha: 0.5)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusControl)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? Colors.white : dim),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? accent : separator),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor:
            dark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
