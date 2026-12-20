import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/tdlib/tdlib_ffi.dart';
import '../../data/tdlib/tdlib_telegram_gateway.dart';
import '../../data/tdlib/telegram_gateway.dart';
import '../security/secure_store.dart';

TelegramGateway? createPlatformTelegramGateway() {
  final ffi = TdlibFfi.tryLoad();
  if (ffi == null) return null;
  return TdlibTelegramGateway(ffi);
}

String? getPlatformTdlibLoadError() => TdlibFfi.lastLoadError;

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

KeyValueSecretStore createPlatformFallbackSecretStore() =>
    _NativeFileSecretStore();

class _NativeFileSecretStore implements KeyValueSecretStore {
  Future<void> _serial = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _serial.then((_) => action(), onError: (_) => action());
    _serial = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<File> _storeFile() async {
    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return File(p.join(base.path, 'tgramdrive_keystore_fallback.json'));
  }

  Future<Map<String, String>> _readMap(File file) async {
    if (!await file.exists()) return <String, String>{};
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      return decoded.map(
        (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
      );
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> _writeMap(File file, Map<String, String> map) async {
    await file.writeAsString(jsonEncode(map), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', file.path]);
      } catch (_) {}
    }
  }

  @override
  Future<String?> read(String key) => _serialized(() async {
        final file = await _storeFile();
        final map = await _readMap(file);
        return map[key];
      });

  @override
  Future<void> write(String key, String value) => _serialized(() async {
        final file = await _storeFile();
        final map = await _readMap(file);
        map[key] = value;
        await _writeMap(file, map);
      });

  @override
  Future<void> delete(String key) => _serialized(() async {
        final file = await _storeFile();
        final map = await _readMap(file);
        if (map.remove(key) != null) {
          await _writeMap(file, map);
        }
      });
}
