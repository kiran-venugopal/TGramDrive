import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/local_database.dart';
import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';
import 'cache_manager.dart';
import 'cache_manager_api.dart';

class NativeAppCacheManager implements AppCacheManager {
  NativeAppCacheManager(this._inner);

  final CacheManager _inner;

  @override
  int get maxCacheBytes => _inner.maxCacheBytes;

  @override
  set maxCacheBytes(int value) => _inner.maxCacheBytes = value;

  @override
  Future<Uint8List?> getCachedBytesIfPresent(FsNode node) async {
    final path = await _inner.getExistingLocalFile(node);
    if (path == null) return null;
    return File(path).readAsBytes();
  }

  @override
  Future<Uint8List> ensureCachedBytes(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) async {
    final path = await _inner.ensureCached(
      node,
      pinOffline: pinOffline,
      onProgress: onProgress,
    );
    return File(path).readAsBytes();
  }

  @override
  Future<String?> ensureCachedPath(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) =>
      _inner.ensureCached(
        node,
        pinOffline: pinOffline,
        onProgress: onProgress,
      );

  @override
  Future<void> evictIfNeeded() => _inner.evictIfNeeded();

  @override
  Future<int> clearUnpinnedCache() => _inner.clearUnpinnedCache();

  @override
  Future<({int unpinnedBytes, int pinnedBytes})> getCacheUsage() =>
      _inner.getCacheUsage();
}

Future<AppCacheManager> createPlatformCacheManager({
  required LocalDatabase db,
  required TelegramGateway gateway,
  required int userId,
  required int maxCacheBytes,
}) async {
  Directory base;
  try {
    base = await getApplicationSupportDirectory();
  } catch (_) {
    base = Directory.systemTemp;
  }
  final cacheDir = Directory(p.join(base.path, 'cache', '$userId'));
  return NativeAppCacheManager(
    CacheManager(
      db: db,
      gateway: gateway,
      cacheDir: cacheDir,
      maxCacheBytes: maxCacheBytes,
    ),
  );
}
