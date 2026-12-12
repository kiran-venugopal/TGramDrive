import 'dart:async';
import '../../core/utils/flood_wait.dart';
import '../db/local_database.dart';
import '../models/sync_status.dart';
import '../tdlib/telegram_gateway.dart';

/// Coordinates local-first SQLite mutations and permission-gated
/// Saved Messages cloud sync (`tgramdrive_index.v1.db.gz`).
class SavedMessagesSync {
  SavedMessagesSync({
    required this.db,
    required this.gateway,
    this.debounceDuration = const Duration(seconds: 3),
    this.maxWaitDuration = const Duration(seconds: 15),
  });

  final LocalDatabase db;
  final TelegramGateway gateway;
  final Duration debounceDuration;
  final Duration maxWaitDuration;

  final _statusController = StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();

  Timer? _debounceTimer;
  Timer? _maxWaitTimer;
  bool _pushing = false;

  Stream<SyncStatus> get statusStream => _statusController.stream;
  SyncStatus get currentStatus => _status;

  void _emit(SyncStatus next) {
    _status = next;
    if (!_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  /// Checks startup sync state:
  /// - If cloud sync is enabled, checks whether `saved_msg_index_id` still exists.
  /// - If fresh device (revision == 0), checks Saved Messages for an existing index.
  Future<void> initializeAndVerify({int? savedMessagesChatId}) async {
    final enabled = db.isCloudSyncEnabled;
    final msgId = db.savedMsgIndexId;
    final rev = db.revision;

    if (!enabled) {
      // Fresh device check: if onboarding hasn't completed, probe Saved Messages once
      if (!db.hasCompletedOnboarding) {
        try {
          final remote = await gateway.findSavedMessagesIndex();
          if (remote != null) {
            db.mergeCompressedSnapshot(remote.bytes);
            db.setMeta('cloud_sync_enabled', 'true');
            db.setMeta('saved_msg_index_id', remote.messageId.toString());
            db.setMeta('onboarding_completed', 'true');
            _emit(SyncStatus(
              mode: SyncMode.cloudSynced,
              revision: db.revision,
              lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
              savedMessageIndexId: remote.messageId,
            ));
            return;
          }
        } catch (_) {}
      }

      _emit(SyncStatus(
        mode: db.hasCompletedOnboarding
            ? SyncMode.localOnly
            : SyncMode.notConfigured,
        revision: rev,
      ));
      return;
    }

    // Cloud sync is enabled: search Saved Messages by knownMessageId OR history/search
    // so stale local temp IDs or replacements from other devices still resolve cleanly.
    try {
      final remote = await gateway.findSavedMessagesIndex(knownMessageId: msgId);
      if (remote == null && msgId != null) {
        _emit(SyncStatus(
          mode: SyncMode.missingRemoteIndex,
          revision: rev,
          savedMessageIndexId: msgId,
          statusMessage:
              'Working from local cache — index file not found in Saved Messages.',
        ));
        return;
      }
      if (remote != null) {
        db.mergeCompressedSnapshot(remote.bytes);
        db.setMeta('saved_msg_index_id', remote.messageId.toString());
        _emit(SyncStatus(
          mode: SyncMode.cloudSynced,
          revision: db.revision,
          lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
          savedMessageIndexId: remote.messageId,
        ));
      } else {
        _emit(SyncStatus(
          mode: SyncMode.cloudSynced,
          revision: db.revision,
          savedMessageIndexId: msgId,
        ));
      }
    } on FloodWaitException catch (fw) {
      _emit(_status.copyWith(
        mode: SyncMode.floodWait,
        floodWaitSeconds: fw.seconds,
        statusMessage: 'Telegram rate limit: retrying sync in ${fw.seconds}s.',
      ));
    } catch (e) {
      _emit(_status.copyWith(
        mode: SyncMode.error,
        statusMessage: 'Sync check paused: $e',
      ));
    }
  }

  /// Explicit permission grant ("Allow & Enable Cloud Sync", FR-2.2).
  Future<void> allowAndEnableCloudSync() async {
    db.setMeta('cloud_sync_enabled', 'true');
    db.setMeta('onboarding_completed', 'true');
    // If an index file already exists in Saved Messages (from another device or session),
    // merge it first and edit that message instead of creating a duplicate.
    try {
      final remote = await gateway.findSavedMessagesIndex(
        knownMessageId: db.savedMsgIndexId,
      );
      if (remote != null) {
        db.mergeCompressedSnapshot(remote.bytes);
        db.setMeta('saved_msg_index_id', remote.messageId.toString());
      }
    } catch (_) {}
    await pushNow(createIfMissing: true);
  }

  /// Explicit local-only choice ("Use Local Cache Only", FR-2.2).
  void useLocalCacheOnly() {
    _cancelTimers();
    db.setMeta('cloud_sync_enabled', 'false');
    db.setMeta('onboarding_completed', 'true');
    _emit(SyncStatus(
      mode: SyncMode.localOnly,
      revision: db.revision,
      dirty: false,
    ));
  }

  /// Restores the missing Saved Messages index file without losing any local data (FR-3.4).
  Future<void> restoreToSavedMessages() async {
    db.setMeta('cloud_sync_enabled', 'true');
    db.deleteMeta('saved_msg_index_id');
    _emit(_status.copyWith(bannerDismissed: false));
    await pushNow(createIfMissing: true);
  }

  void dismissBanner() {
    _emit(_status.copyWith(bannerDismissed: true));
  }

  /// Marks index dirty and schedules a 3s debounced push (15s max wait).
  void schedulePush() {
    if (!db.isCloudSyncEnabled) {
      _emit(_status.copyWith(
        mode: SyncMode.localOnly,
        revision: db.revision,
      ));
      return;
    }
    _emit(_status.copyWith(dirty: true, revision: db.revision));

    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () => pushNow());

    _maxWaitTimer ??= Timer(maxWaitDuration, () {
      _debounceTimer?.cancel();
      pushNow();
    });
  }

  Future<void> pushNow({bool createIfMissing = false}) async {
    _cancelTimers();
    if (!db.isCloudSyncEnabled || _pushing) return;
    _pushing = true;
    _emit(_status.copyWith(mode: SyncMode.syncing, clearFloodWait: true));

    try {
      final knownMsgId = db.savedMsgIndexId;
      int? effectiveMsgId = knownMsgId;
      if (knownMsgId != null && !createIfMissing) {
        final remote = await gateway.findSavedMessagesIndex(
          knownMessageId: knownMsgId,
        );
        if (remote == null) {
          // Index file was removed from Saved Messages -> Graceful Local Fallback!
          _emit(SyncStatus(
            mode: SyncMode.missingRemoteIndex,
            revision: db.revision,
            savedMessageIndexId: knownMsgId,
            dirty: true,
            statusMessage:
                'Working from local cache — index file not found in Saved Messages.',
          ));
          return;
        }
        effectiveMsgId = remote.messageId;
      }

      final gzipBytes = db.exportCompressedSnapshot();
      final newMsgId = await gateway.upsertSavedMessagesIndex(
        gzipBytes: gzipBytes,
        existingMessageId: createIfMissing ? knownMsgId : effectiveMsgId,
      );
      db.setMeta('saved_msg_index_id', newMsgId.toString());
      db.setMeta('base_revision', db.revision.toString());

      _emit(SyncStatus(
        mode: SyncMode.cloudSynced,
        revision: db.revision,
        lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
        savedMessageIndexId: newMsgId,
        dirty: false,
      ));
    } on FloodWaitException catch (fw) {
      _emit(_status.copyWith(
        mode: SyncMode.floodWait,
        floodWaitSeconds: fw.seconds,
        dirty: true,
        statusMessage: 'Rate limited by Telegram. Pausing ${fw.seconds}s.',
      ));
      Future<void>.delayed(fw.backoffDuration, () {
        if (db.isCloudSyncEnabled) pushNow();
      });
    } catch (e) {
      _emit(_status.copyWith(
        mode: SyncMode.error,
        dirty: true,
        statusMessage: 'Sync failed (local data safe): $e',
      ));
    } finally {
      _pushing = false;
    }
  }

  void _cancelTimers() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
  }

  void dispose() {
    _cancelTimers();
    _statusController.close();
  }
}
