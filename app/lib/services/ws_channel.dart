import 'package:web_socket_channel/web_socket_channel.dart';

import 'ws_channel_io.dart' if (dart.library.html) 'ws_channel_web.dart' as impl;

/// 建立带鉴权的 WebSocket 连接。
/// 本地优先身份：优先用 uid（原生走 header，Web 走 query）；老路径仍兼容 token。
WebSocketChannel openAuthedWs(Uri uri, {String? token, int? uid}) =>
    impl.openAuthedWs(uri, token: token, uid: uid);
