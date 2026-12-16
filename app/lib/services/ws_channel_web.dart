import 'package:web_socket_channel/web_socket_channel.dart';

/// Web：浏览器不允许给 WebSocket 握手加自定义头，身份只能放 URL 查询参数。
WebSocketChannel openAuthedWs(Uri uri, {String? token, int? uid}) =>
    WebSocketChannel.connect(
      uri.replace(queryParameters: {
        ...uri.queryParameters,
        if (uid != null) 'uid': '$uid',
        if (token != null && token.isNotEmpty) 'token': token,
      }),
    );
