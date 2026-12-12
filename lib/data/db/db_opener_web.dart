import 'package:sqlite3/wasm.dart';

WasmSqlite3? _cachedSqlite;
final Map<int, IndexedDbFileSystem> _mountedFs = {};

Future<({CommonDatabase db, bool enableWal})> openPlatformDatabaseForUser(
  int userId, {
  String? overrideBaseDir,
}) async {
  _cachedSqlite ??= await WasmSqlite3.loadFromUrl(Uri.parse('sqlite3.wasm'));
  final sqlite = _cachedSqlite!;

  final vfsName = 'tgramdrive_idb_$userId';
  if (!_mountedFs.containsKey(userId)) {
    final fs = await IndexedDbFileSystem.open(
      dbName: 'tgramdrive_db_$userId',
      vfsName: vfsName,
    );
    sqlite.registerVirtualFileSystem(fs, makeDefault: false);
    _mountedFs[userId] = fs;
  }
  final db = sqlite.open('/tgramdrive_local.db', vfs: vfsName);
  return (db: db, enableWal: false);
}

CommonDatabase openPlatformInMemoryDatabase() {
  if (_cachedSqlite == null) {
    throw StateError('WasmSqlite3 must be loaded before opening in-memory DB on web.');
  }
  return _cachedSqlite!.openInMemory();
}
