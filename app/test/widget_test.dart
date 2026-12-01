// 基本冒烟测试：验证应用能正常启动
import 'package:flutter_test/flutter_test.dart';

import 'package:family_finance_app/main.dart';

void main() {
  testWidgets('App boots', (WidgetTester tester) async {
    await tester.pumpWidget(const AppRoot());
    await tester.pump();
    // 开屏改为「登录态就绪即跳」：内部用 60ms 轮询等待（最长 5s）+ 最短 700ms，
    // 测试结束前必须把这些计时器走完，否则 flutter_test 会以
    // 「A Timer is still pending」判失败。推到 6s 足以覆盖最长等待。
    // 沙漏的 repeat 动画由帧驱动，用 pump 定点推进即可，不用 pumpAndSettle。
    await tester.pump(const Duration(milliseconds: 6000));
    // 不验证具体 UI，只验证不抛异常
  });
}
