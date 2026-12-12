import 'dart:js_interop';
import '../../core/utils/formatters.dart';
import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';
import 'stream_server.dart';

String _effectiveMediaMime(FsNode node) {
  final m = node.mimeType?.trim();
  if (m != null && m.isNotEmpty && m != 'application/octet-stream') {
    return m;
  }
  switch (Formatters.extensionOf(node.name)) {
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'webm':
      return 'video/webm';
    case 'mov':
      return 'video/quicktime';
    case 'mkv':
      return 'video/x-matroska';
    case 'avi':
      return 'video/x-msvideo';
    case 'mp3':
      return 'audio/mpeg';
    case 'm4a':
    case 'aac':
      return 'audio/mp4';
    case 'ogg':
      return 'audio/ogg';
    case 'wav':
      return 'audio/wav';
    case 'flac':
      return 'audio/flac';
    default:
      return m ?? 'application/octet-stream';
  }
}

@JS('TGramWebBridge')
external _WebStreamBridge get _bridge;

@JS()
extension type _WebStreamBridge._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> registerStream(
    String nodeId,
    int chatId,
    int messageId,
    String telegramFileId,
    int sizeBytes,
    String mimeType,
  );
  external String createBlobUrl(JSUint8Array uint8Bytes, String mimeType);
}

class WebStreamServerAdapter implements StreamServerAdapter {
  WebStreamServerAdapter(this._gateway);

  final TelegramGateway _gateway;

  @override
  Future<void> start() async {}

  @override
  Future<Uri> registerAndGetStreamUri(FsNode node) async {
    final bm = node.backingMessage;
    if (bm == null) {
      throw StateError('No backing Telegram message for ${node.name}.');
    }
    final mimeType = _effectiveMediaMime(node);
    final ok = await _bridge
        .registerStream(
          node.id,
          bm.chatId,
          bm.messageId,
          bm.telegramFileId ?? '',
          node.sizeBytes,
          mimeType,
        )
        .toDart;
    if (ok.toDart) {
      return Uri.base.resolve('tgram_stream/${Uri.encodeComponent(node.id)}');
    }
    // Fallback if Service Worker is still activating on first load
    final bytes = await _gateway.downloadBytes(
      chatId: bm.chatId,
      messageId: bm.messageId,
      telegramFileId: bm.telegramFileId,
    );
    final url = _bridge.createBlobUrl(bytes.toJS, mimeType);
    return Uri.parse(url);
  }

  @override
  Future<void> stop() async {}
}

StreamServerAdapter createStreamServer(
  TelegramGateway gateway, {
  void Function(String nodeId)? onMissingMessage,
}) =>
    WebStreamServerAdapter(gateway);
