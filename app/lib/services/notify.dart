import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';
import '../models.dart';
import 'api.dart';
import 'data_bus.dart';
import 'ws_channel.dart';

/// 通知服务（WebSocket + 本地通知）
class NotifyService extends ChangeNotifier {
  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  bool _connected = false;
  int _failCount = 0;
  int _unreadCount = 0;
  final List<NotificationItem> _recentNotifications = [];

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool get connected => _connected;
  int get unreadCount => _unreadCount;
  List<NotificationItem> get recentNotifications =>
      List.unmodifiable(_recentNotifications);

  /// 初始化本地通知 + 申请系统通知权限（Android 13+ / iOS）
  ///
  /// 系统通知是"锦上添花"：拿不到权限就只保留 App 内通知，不崩不挡启动。
  Future<void> initLocalNotifications() async {
    // 必须用单色剪影图标：彩色 launcher 图在部分机型上会让通知显示空白/不弹
    const androidSettings = AndroidInitializationSettings('ic_stat_notify');
    // iOS/macOS：初始化即请求 UNUserNotificationCenter 授权（弹系统通知栏）
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    );
    try {
      await _localNotifications.initialize(initSettings);
    } catch (e) {
      // 图标资源异常（如 release 被资源精简器删掉）不能连累整个通知通道：
      // 退回到 launcher 图标再初始化一次，保证通知仍能发出去。
      debugPrint('[notify] initialize 失败($e)，退回 launcher 图标重试');
      try {
        await _localNotifications.initialize(const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: darwinSettings,
          macOS: darwinSettings,
        ));
      } catch (e2) {
        debugPrint('[notify] 再次初始化仍失败: $e2');
      }
    }
    await _createChannel();
    // 权限弹窗必须等首帧之后：initState 阶段 Activity 还没准备好，
    // requestNotificationsPermission() 会静默失败，导致系统通知一直处于关闭状态
    // （用户反馈「App 内有通知、手机通知栏没有」的根因）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestSystemNotificationPermission();
    });
  }

  /// 主动申请系统通知权限（设置页「去开启」按钮调用），返回是否已允许
  Future<bool> requestSystemNotificationPermission() async {
    await _requestSystemNotificationPermission();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return await systemNotificationsEnabled() ?? false;
  }

  /// 显式创建通知渠道。
  ///
  /// Android 8.0+ 通知必须归属一个 channel，没有渠道时通知会被系统**直接丢弃**
  /// （用户看到的「该应用未发布任何通知」就是这个状态）。这里在启动时就把渠道建好，
  /// importance 用 max 保证有声音 + 悬浮横幅；渠道一旦创建，importance 不可再改，
  /// 所以调整通知等级需要换新的 channelId。
  Future<void> _createChannel() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final android = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(const AndroidNotificationChannel(
        'family_finance_v2',
        '家庭财务',
        description: '记账、超支提醒、家庭成员记账等通知',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      ));
    } catch (e) {
      debugPrint('[notify] 建渠道失败: $e');
    }
  }

  /// 申请手机系统通知权限：
  /// Android 13+ 需要 POST_NOTIFICATIONS 运行时授权（Manifest 已声明），
  /// iOS 走 UNUserNotificationCenter 授权。任一平台失败只降级记日志。
  Future<void> _requestSystemNotificationPermission() async {
    if (kIsWeb) return;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _localNotifications
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        // Android 13 以下直接返回 true；13+ 弹运行时权限框
        await android?.requestNotificationsPermission();
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = _localNotifications
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>();
        await ios?.requestPermissions(
            alert: true, badge: true, sound: true);
      }
    } catch (e) {
      debugPrint('[notify] 系统通知权限申请失败（降级为仅 App 内通知）: $e');
    }
  }

  /// 显示本地通知（系统通知栏）；无权限/平台不支持时静默降级
  Future<void> _showLocalNotification(String title, String body) async {
    const androidDetails = AndroidNotificationDetails(
      'family_finance_v2', // 新通道 id：旧通道一旦创建，importance 不可改，换 id 才能生效
      '家庭财务',
      channelDescription: '家庭财务管理系统通知',
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      icon: 'ic_stat_notify',
      category: AndroidNotificationCategory.message,
      visibility: NotificationVisibility.public,
      showWhen: true,
    );
    const details = NotificationDetails(android: androidDetails);
    try {
      await _localNotifications.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title,
        body,
        details,
      );
    } catch (e) {
      // 图标无效时改用系统默认小图标重试一次
      debugPrint('[notify] 系统通知展示失败($e)，换默认图标重试');
      try {
        await _localNotifications.show(
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
          title,
          body,
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'family_finance_v2',
              '家庭财务',
              importance: Importance.max,
              priority: Priority.high,
              playSound: true,
              enableVibration: true,
            ),
          ),
        );
      } catch (e2) {
        debugPrint('[notify] 重试仍失败: $e2');
      }
    }
  }

  /// 系统通知权限当前是否允许（Android 13+ / iOS）。拿不到状态时返回 null。
  Future<bool?> systemNotificationsEnabled() async {
    if (kIsWeb) return null;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _localNotifications
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        return await android?.areNotificationsEnabled();
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = _localNotifications
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>();
        final opts = await ios?.checkPermissions();
        return opts?.isEnabled;
      }
    } catch (_) {}
    return null;
  }

  /// 发一条测试通知（设置页「测试系统通知」按钮用），返回是否成功提交
  Future<bool> showTestNotification() async {
    if (kIsWeb) return false;
    try {
      await _showLocalNotification('永远富裕 · 测试通知', '如果你在通知栏看到这条，说明系统通知正常。');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 连接 WebSocket（?token= 携带 access token 鉴权，浏览器 WS 无法带 Authorization 头）
  void connect() {
    if (_connected || !ApiClient.instance.hasIdentity) return;
    try {
      // uid 身份建连（token 机制已撤销，WS 同样只认 uid）
      final uid = ApiClient.instance.uid;
      if (uid == null) return;
      final wsUrl = Uri.parse(AppConfig.wsUrl);
      _channel = openAuthedWs(wsUrl, uid: uid);
      // 连接建立失败走 ready Future：不 catch 会变成未捕获异步异常（浏览器 pageerror）
      unawaited(_channel!.ready.then((_) {}, onError: (Object e) {
        debugPrint('[notify] ws ready failed: $e');
      }));

      _sub = _channel!.stream.listen(
        _onMessage,
        onDone: _onDisconnected,
        onError: _onError,
      );

      _connected = true;
      _failCount = 0;
      _startHeartbeat();
      notifyListeners();
    } catch (e) {
      debugPrint('[notify] connect error: $e');
      _scheduleReconnect();
    }
  }

  /// 断开连接
  void disconnect() {
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
    _connected = false;
    _failCount = 0;
    notifyListeners();
  }

  /// 加载未读数量
  Future<void> loadUnreadCount() async {
    try {
      final r = await ApiClient.instance.listNotifications(page: 1, size: 1);
      if (r.ok && r.data != null) {
        _unreadCount = (r.data!['unreadCount'] as num? ?? 0).toInt();
        notifyListeners();
      }
    } catch (_) {}
  }

  /// 标记单条已读
  Future<void> markRead(int id) async {
    await ApiClient.instance.markNotificationRead(id);
    _recentNotifications.removeWhere((n) => n.id == id);
    if (_unreadCount > 0) _unreadCount--;
    notifyListeners();
  }

  /// 全部已读
  Future<void> markAllRead() async {
    await ApiClient.instance.markAllNotificationsRead();
    _unreadCount = 0;
    _recentNotifications.clear();
    notifyListeners();
  }

  void _onMessage(dynamic data) {
    try {
      if (data is! String || data == 'pong') return;
      final json = jsonDecode(data) as Map<String, dynamic>;
      // 服务端广播：有设备写入成功 → 本机立刻刷新数据（跨设备同步不再等重进/重开）
      if (json['type'] == 'data_changed') {
        markDataChanged();
        return;
      }
      final notification = NotificationItem.fromJson(json);
      _recentNotifications.insert(0, notification);
      if (_recentNotifications.length > 20) {
        _recentNotifications.removeLast();
      }
      _unreadCount++;
      notifyListeners();

      // 显示本地通知
      final title = notification.title.isNotEmpty
          ? notification.title
          : NotifyType.labelOf(notification.type);
      _showLocalNotification(title, notification.content);
    } catch (e) {
      debugPrint('[notify] parse error: $e');
    }
  }

  void _onDisconnected() {
    _connected = false;
    notifyListeners();
    _scheduleReconnect();
  }

  void _onError(dynamic error) {
    debugPrint('[notify] ws error: $error');
    _connected = false;
    notifyListeners();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    // 指数退避：5s → 10s → 20s → 40s → 上限 60s；连续失败 5 次后放弃——
    // 部分托管网关不支持 WebSocket 升级，无限重连只会反复报错，通知改为
    // 轮询 /api/notifications 兜底（loadUnreadCount 在各页面已有调用）。
    _failCount = (_failCount + 1).clamp(0, 5);
    if (_failCount >= 5) {
      debugPrint('[notify] give up reconnect after $_failCount failures');
      return;
    }
    final delay = Duration(seconds: (5 * (1 << (_failCount - 1))).clamp(5, 60));
    _reconnectTimer = Timer(delay, () {
      if (!_connected && ApiClient.instance.hasIdentity) {
        connect();
      }
    });
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_connected) {
        try {
          _channel?.sink.add('ping');
        } catch (_) {}
      }
    });
  }
}
