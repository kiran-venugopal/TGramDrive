import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';
import 'range_stream_server.dart';
import 'stream_server.dart';

class NativeStreamServerAdapter implements StreamServerAdapter {
  NativeStreamServerAdapter(this._inner);

  final RangeStreamServer _inner;

  @override
  Future<void> start() => _inner.start();

  @override
  Future<Uri> registerAndGetStreamUri(FsNode node) async =>
      _inner.registerAndGetStreamUri(node);

  @override
  Future<void> stop() => _inner.stop();
}

StreamServerAdapter createStreamServer(
  TelegramGateway gateway, {
  void Function(String nodeId)? onMissingMessage,
}) =>
    NativeStreamServerAdapter(
      RangeStreamServer(gateway, onMissingMessage: onMissingMessage),
    );
