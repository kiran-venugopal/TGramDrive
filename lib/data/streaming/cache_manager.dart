import 'dart:io';
import 'package:path/path.dart' as p;

import '../db/local_database.dart';
import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';
import '../../core/utils/formatters.dart';

/// Manages bounded LRU preview cache (`500 MB – 50 GB`, default `2 GB`) and
/// protected offline-pinned files (FR-6.3).
class CacheManager {
  CacheManager({
    required this.db,
    required this.gateway,
    required this.cacheDir,
    this.maxCacheBytes = 2048 * 1024 * 1024,
  });

  final LocalDatabase db;
  final TelegramGateway gateway;
  final Directory cacheDir;
  int maxCacheBytes;

  Future<Directory> _ensureDirs({required bool pinned}) async {
    final sub = Directory(
      p.join(cacheDir.path, pinned ? 'offline_pinned' : 'lru_preview'),
    );
    if (!await sub.exists()) {
      await sub.create(recursive: true);
    }
    return sub;
  }

  Future<String?> getExistingLocalFile(FsNode node) async {
    if (node.localCachedPath != null) {
      final f = File(node.localCachedPath!);
      if (await f.exists()) {
        db.touchCacheEntry(node.id);
        return f.path;
      }
    }
    return null;
  }

  Future<String> ensureCached(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) async {
    final existing = await getExistingLocalFile(node);
    if (existing != null) {
      if (pinOffline && !node.isOfflinePinned) {
        db.setOfflinePinned(node.id, true);
      }
      return existing;
    }

    final bm = node.backingMessage;
    if (bm == null) {
      throw StateError('No backing Telegram message for ${node.name}.');
    }

    final dir = await _ensureDirs(pinned: pinOffline || node.isOfflinePinned);
    final safeId = Formatters.sanitizeFileName(node.id, fallback: 'node');
    final safeName = Formatters.sanitizeFileName(node.name, fallback: 'file');
    final destPath = p.normalize(p.join(dir.path, '${safeId}_$safeName'));
    if (!p.isWithin(p.normalize(dir.path), destPath)) {
      throw ArgumentError('Invalid cache destination path for node ${node.id}.');
    }

    try {
      await gateway.downloadToPath(
        chatId: bm.chatId,
        messageId: bm.messageId,
        destinationPath: destPath,
        telegramFileId: bm.telegramFileId,
        onProgress: onProgress,
      );
    } on MissingTelegramMessageException {
      db.markMissingOnTelegram(node.id, true);
      rethrow;
    }

    final actualSize = await File(destPath).length();
    db.recordCacheEntry(
      nodeId: node.id,
      localPath: destPath,
      sizeBytes: actualSize,
      isPinned: pinOffline || node.isOfflinePinned,
    );
    if (pinOffline) {
      db.setOfflinePinned(node.id, true);
    }

    await evictIfNeeded();
    return destPath;
  }

  /// Evicts oldest unpinned preview files when unpinned cache exceeds `maxCacheBytes`.
  Future<void> evictIfNeeded() async {
    final entries = db.getCacheEntries();
    final unpinned = entries.where((e) => !e.isPinned).toList();
    var totalUnpinned = unpinned.fold<int>(0, (sum, e) => sum + e.sizeBytes);

    for (final entry in unpinned) {
      if (totalUnpinned <= maxCacheBytes) break;
      final f = File(entry.localPath);
      if (await f.exists()) {
        await f.delete();
      }
      db.removeCacheEntry(entry.nodeId);
      totalUnpinned -= entry.sizeBytes;
    }
  }

  /// One-click "Clear Cache" preserving all offline-pinned files (FR-6.3).
  Future<int> clearUnpinnedCache() async {
    final entries = db.getCacheEntries();
    var freed = 0;
    for (final entry in entries) {
      if (entry.isPinned) continue;
      final f = File(entry.localPath);
      if (await f.exists()) {
        freed += await f.length();
        await f.delete();
      }
      db.removeCacheEntry(entry.nodeId);
    }
    return freed;
  }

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
