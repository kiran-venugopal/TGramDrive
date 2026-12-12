import 'dart:typed_data';
import '../db/local_database.dart';
import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';

import 'cache_manager_native.dart'
    if (dart.library.js_interop) 'cache_manager_web.dart' as impl;

abstract class AppCacheManager {
  int get maxCacheBytes;
  set maxCacheBytes(int value);

  /// Returns locally cached bytes if already stored on disk/IndexedDB, else `null`.
  Future<Uint8List?> getCachedBytesIfPresent(FsNode node);

  Future<Uint8List> ensureCachedBytes(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  });

  Future<String?> ensureCachedPath(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  });

  Future<void> evictIfNeeded();
  Future<int> clearUnpinnedCache();
  Future<({int unpinnedBytes, int pinnedBytes})> getCacheUsage();
}

Future<AppCacheManager> createAppCacheManager({
  required LocalDatabase db,
  required TelegramGateway gateway,
  required int userId,
  required int maxCacheBytes,
}) =>
    impl.createPlatformCacheManager(
      db: db,
      gateway: gateway,
      userId: userId,
      maxCacheBytes: maxCacheBytes,
    );
