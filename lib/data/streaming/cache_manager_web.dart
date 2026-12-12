import 'dart:js_interop';
import 'dart:typed_data';

import '../db/local_database.dart';
import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';
import 'cache_manager_api.dart';

@JS('TGramWebBridge')
external _WebCacheBridge get _bridge;

@JS()
extension type _WebCacheBridge._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> putCacheBlob(String key, JSUint8Array uint8Bytes);
  external JSPromise<JSUint8Array?> getCacheBlob(String key);
  external JSPromise<JSBoolean> deleteCacheBlob(String key);
}

class WebAppCacheManager implements AppCacheManager {
  WebAppCacheManager({
    required this.db,
    required this.gateway,
    required this.userId,
    required this.maxCacheBytes,
  });

  final LocalDatabase db;
  final TelegramGateway gateway;
  final int userId;

  @override
  int maxCacheBytes;

  String _blobKey(String nodeId) => 'u${userId}_$nodeId';

  @override
  Future<Uint8List?> getCachedBytesIfPresent(FsNode node) async {
    final existing = await _bridge.getCacheBlob(_blobKey(node.id)).toDart;
    if (existing == null) return null;
    db.touchCacheEntry(node.id);
    return existing.toDart;
  }

  @override
  Future<Uint8List> ensureCachedBytes(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) async {
    final existing = await _bridge.getCacheBlob(_blobKey(node.id)).toDart;
    if (existing != null) {
      db.touchCacheEntry(node.id);
      if (pinOffline && !node.isOfflinePinned) {
        db.setOfflinePinned(node.id, true);
      }
      return existing.toDart;
    }

    final bm = node.backingMessage;
    if (bm == null) {
      throw StateError('No backing Telegram message for ${node.name}.');
    }

    try {
      final bytes = await gateway.downloadBytes(
        chatId: bm.chatId,
        messageId: bm.messageId,
        telegramFileId: bm.telegramFileId,
        onProgress: onProgress,
      );
      await _bridge.putCacheBlob(_blobKey(node.id), bytes.toJS).toDart;
      db.recordCacheEntry(
        nodeId: node.id,
        localPath: 'idb://${_blobKey(node.id)}',
        sizeBytes: bytes.length,
        isPinned: pinOffline || node.isOfflinePinned,
      );
      if (pinOffline) {
        db.setOfflinePinned(node.id, true);
      }
      await evictIfNeeded();
      return bytes;
    } on MissingTelegramMessageException {
      db.markMissingOnTelegram(node.id, true);
      rethrow;
    }
  }

  @override
  Future<String?> ensureCachedPath(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) async {
    await ensureCachedBytes(
      node,
      pinOffline: pinOffline,
      onProgress: onProgress,
    );
    return null;
  }

  @override
  Future<void> evictIfNeeded() async {
    final entries = db.getCacheEntries();
    final unpinned = entries.where((e) => !e.isPinned).toList();
    var totalUnpinned = unpinned.fold<int>(0, (sum, e) => sum + e.sizeBytes);
    for (final entry in unpinned) {
      if (totalUnpinned <= maxCacheBytes) break;
      await _bridge.deleteCacheBlob(_blobKey(entry.nodeId)).toDart;
      db.removeCacheEntry(entry.nodeId);
      totalUnpinned -= entry.sizeBytes;
    }
  }

  @override
  Future<int> clearUnpinnedCache() async {
    final entries = db.getCacheEntries();
    var freed = 0;
    for (final entry in entries) {
      if (entry.isPinned) continue;
      await _bridge.deleteCacheBlob(_blobKey(entry.nodeId)).toDart;
      freed += entry.sizeBytes;
      db.removeCacheEntry(entry.nodeId);
    }
    return freed;
  }

  @override
  Future<({int unpinnedBytes, int pinnedBytes})> getCacheUsage() async {
    final entries = db.getCacheEntries();
    var unpinned = 0;
    var pinned = 0;
    for (final entry in entries) {
      if (entry.isPinned) {
        pinned += entry.sizeBytes;
      } else {
        unpinned += entry.sizeBytes;
      }
    }
    return (unpinnedBytes: unpinned, pinnedBytes: pinned);
  }
}

Future<AppCacheManager> createPlatformCacheManager({
  required LocalDatabase db,
  required TelegramGateway gateway,
  required int userId,
  required int maxCacheBytes,
}) async {
  return WebAppCacheManager(
    db: db,
    gateway: gateway,
    userId: userId,
    maxCacheBytes: maxCacheBytes,
  );
}
