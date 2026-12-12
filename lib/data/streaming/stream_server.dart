import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';

import 'stream_server_native.dart'
    if (dart.library.js_interop) 'stream_server_web.dart' as impl;

abstract class StreamServerAdapter {
  Future<void> start();
  Future<Uri> registerAndGetStreamUri(FsNode node);
  Future<void> stop();
}

StreamServerAdapter createPlatformStreamServer(
  TelegramGateway gateway, {
  void Function(String nodeId)? onMissingMessage,
}) =>
    impl.createStreamServer(gateway, onMissingMessage: onMissingMessage);
