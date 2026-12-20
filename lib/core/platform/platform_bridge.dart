import 'dart:typed_data';
import '../../data/tdlib/telegram_gateway.dart';
import '../security/secure_store.dart';

import 'platform_bridge_native.dart'
    if (dart.library.js_interop) 'platform_bridge_web.dart' as impl;

TelegramGateway? createPlatformTelegramGateway() =>
    impl.createPlatformTelegramGateway();

String? getPlatformTdlibLoadError() => impl.getPlatformTdlibLoadError();

Future<String?> getPlatformTdlibDir() => impl.getPlatformTdlibDir();

String getPlatformOsLabel() => impl.getPlatformOsLabel();

Future<bool> savePlatformBytes({
  required String fileName,
  required Uint8List bytes,
  String? mimeType,
}) =>
    impl.savePlatformBytes(fileName: fileName, bytes: bytes, mimeType: mimeType);

Future<Uint8List?> readPlatformFilePath(String path) =>
    impl.readPlatformFilePath(path);

Future<int?> getPlatformFileSize(String path) =>
    impl.getPlatformFileSize(path);

KeyValueSecretStore createPlatformFallbackSecretStore() =>
    impl.createPlatformFallbackSecretStore();
