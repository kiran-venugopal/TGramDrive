import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/tdlib/tdlib_ffi.dart';
import '../../data/tdlib/tdlib_telegram_gateway.dart';
import '../../data/tdlib/telegram_gateway.dart';

TelegramGateway? createPlatformTelegramGateway() {
  final ffi = TdlibFfi.tryLoad();
  if (ffi == null) return null;
  return TdlibTelegramGateway(ffi);
}

Future<String?> getPlatformTdlibDir() async {
  try {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, 'tdlib');
  } catch (_) {
    return p.join(Directory.systemTemp.path, 'tdlib');
  }
}

String getPlatformOsLabel() => Platform.operatingSystem;

Future<bool> savePlatformBytes({
  required String fileName,
  required Uint8List bytes,
  String? mimeType,
}) async {
  final uri = await FilePicker.saveFile(
    dialogTitle: 'Save $fileName',
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType ?? 'application/octet-stream',
  );
  return uri != null;
}

Future<Uint8List?> readPlatformFilePath(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  return file.readAsBytes();
}

Future<int?> getPlatformFileSize(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  return file.length();
}
