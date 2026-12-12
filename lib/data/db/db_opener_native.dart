import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

Future<({CommonDatabase db, bool enableWal})> openPlatformDatabaseForUser(
  int userId, {
  String? overrideBaseDir,
}) async {
  final base = overrideBaseDir ??
      (await _safeSupportDir()).path;
  final accountDir = Directory(p.join(base, 'accounts', '$userId'));
  if (!await accountDir.exists()) {
    await accountDir.create(recursive: true);
  }
  final filePath = p.join(accountDir.path, 'tgramdrive_local.db');
  return (db: sqlite3.open(filePath), enableWal: true);
}

CommonDatabase openPlatformInMemoryDatabase() => sqlite3.openInMemory();

Future<Directory> _safeSupportDir() async {
  try {
    return await getApplicationSupportDirectory();
  } catch (_) {
    return Directory.systemTemp;
  }
}
