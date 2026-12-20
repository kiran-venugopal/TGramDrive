import 'dart:js_interop';
import 'dart:typed_data';

import '../../data/tdlib/tdweb_telegram_gateway.dart';
import '../../data/tdlib/telegram_gateway.dart';
import '../security/secure_store.dart';

@JS('TGramWebBridge')
external _WebDownloadBridge get _bridge;

@JS()
extension type _WebDownloadBridge._(JSObject _) implements JSObject {
  external void triggerBrowserDownload(
    String fileName,
    JSUint8Array uint8Bytes,
    String mimeType,
  );
}

TelegramGateway? createPlatformTelegramGateway() => TdwebTelegramGateway();

String? getPlatformTdlibLoadError() => null;

Future<String?> getPlatformTdlibDir() async => null;

String getPlatformOsLabel() => 'Web';

Future<bool> savePlatformBytes({
  required String fileName,
  required Uint8List bytes,
  String? mimeType,
}) async {
  _bridge.triggerBrowserDownload(
    fileName,
    bytes.toJS,
    mimeType ?? 'application/octet-stream',
  );
  return true;
}

Future<Uint8List?> readPlatformFilePath(String path) async => null;

Future<int?> getPlatformFileSize(String path) async => null;

KeyValueSecretStore createPlatformFallbackSecretStore() => MemorySecretStore();
