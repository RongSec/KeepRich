import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 原生平台：握手时用 header 传身份。
/// uid 身份优先（X-Finance-UID）；老路径兼容 token（X-Finance-Token）。
WebSocketChannel openAuthedWs(Uri uri, {String? token, int? uid}) =>
    IOWebSocketChannel.connect(uri, headers: {
      if (uid != null) 'X-Finance-UID': '$uid',
      if (token != null && token.isNotEmpty) 'X-Finance-Token': token,
    });
