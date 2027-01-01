import 'dart:async';
import '../../core/utils/app_logger.dart';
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
    this.onRemoteMerged,
    this.onNameConflicts,
  });

  final LocalDatabase db;
  final TelegramGateway gateway;
  final Duration debounceDuration;
  final Duration maxWaitDuration;
  final void Function()? onRemoteMerged;
  final void Function(List<SyncNameConflict> conflicts)? onNameConflicts;

  final _statusController = StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();

  Timer? _debounceTimer;
  Timer? _maxWaitTimer;
  bool _pushing = false;
  bool _pendingPushAfterCurrent = false;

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
    AppLogger.instance.info(
      'Sync',
      'Startup sync check (enabled=$enabled, rev=$rev, pending=${db.pendingRevisionCount}, knownMsgId=$msgId, onboarded=${db.hasCompletedOnboarding})',
    );

    if (!enabled) {
      // Fresh device check: if onboarding hasn't completed, probe Saved Messages once
      if (!db.hasCompletedOnboarding) {
        try {
          final remote = await gateway.findSavedMessagesIndex();
          if (remote != null) {
            final conflicts = db.mergeCompressedSnapshot(remote.bytes);
            db.setMeta('cloud_sync_enabled', 'true');
            db.setMeta('saved_msg_index_id', remote.messageId.toString());
            db.setMeta('onboarding_completed', 'true');
            final pending = db.pendingRevisionCount;
            AppLogger.instance.info(
              'Sync',
              'Fresh device probe merged remote index (msgId=${remote.messageId}, ${remote.bytes.length} bytes, rev=${db.revision}, pending=$pending)',
            );
            onRemoteMerged?.call();
            if (conflicts.isNotEmpty) {
              onNameConflicts?.call(conflicts);
            }
            _emit(SyncStatus(
              mode: SyncMode.cloudSynced,
              enabled: true,
              revision: db.revision,
              pendingChanges: pending,
              dirty: pending > 0,
              lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
              savedMessageIndexId: remote.messageId,
            ));
            if (pending > 0) {
              schedulePush();
            }
            return;
          }
          AppLogger.instance.info(
            'Sync',
            'Fresh device probe: no remote index found in Saved Messages',
          );
        } catch (e, st) {
          AppLogger.instance.warn('Sync', 'Fresh device probe skipped: $e');
          AppLogger.instance.error('Sync', e, st);
        }
      }

      _emit(SyncStatus(
        mode: db.hasCompletedOnboarding
            ? SyncMode.localOnly
            : SyncMode.notConfigured,
        enabled: false,
        revision: rev,
        pendingChanges: 0,
      ));
      return;
    }

    // Cloud sync is enabled: search Saved Messages by knownMessageId OR history/search
    // so stale local temp IDs or replacements from other devices still resolve cleanly.
    try {
      final remote = await gateway.findSavedMessagesIndex(knownMessageId: msgId);
      if (remote == null && msgId != null) {
        final pending = db.pendingRevisionCount;
        AppLogger.instance.warn(
          'Sync',
          'Startup sync missing remote index (knownMsgId=$msgId, rev=$rev, pending=$pending)',
        );
        _emit(SyncStatus(
          mode: SyncMode.missingRemoteIndex,
          enabled: true,
          revision: rev,
          pendingChanges: pending,
          dirty: pending > 0,
          savedMessageIndexId: msgId,
          statusMessage:
              'Working from local cache — index file not found in Saved Messages.',
        ));
        return;
      }
      if (remote != null) {
        final conflicts = db.mergeCompressedSnapshot(remote.bytes);
        db.setMeta('saved_msg_index_id', remote.messageId.toString());
        final pending = db.pendingRevisionCount;
        AppLogger.instance.info(
          'Sync',
          'Startup sync merged remote index (msgId=${remote.messageId}, ${remote.bytes.length} bytes, rev=${db.revision}, pending=$pending)',
        );
        onRemoteMerged?.call();
        if (conflicts.isNotEmpty) {
          onNameConflicts?.call(conflicts);
        }
        _emit(SyncStatus(
          mode: SyncMode.cloudSynced,
          enabled: true,
          revision: db.revision,
          pendingChanges: pending,
          dirty: pending > 0,
          lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
          savedMessageIndexId: remote.messageId,
        ));
        if (pending > 0) {
          schedulePush();
        }
      } else {
        final pending = db.pendingRevisionCount;
        AppLogger.instance.info(
          'Sync',
          'Startup sync ready (no remote index yet, rev=${db.revision}, pending=$pending)',
        );
        _emit(SyncStatus(
          mode: SyncMode.cloudSynced,
          enabled: true,
          revision: db.revision,
          pendingChanges: pending,
          dirty: pending > 0,
          savedMessageIndexId: msgId,
        ));
      }
    } on FloodWaitException catch (fw) {
      AppLogger.instance.warn(
        'Sync',
        'Startup sync rate-limited (${fw.seconds}s)',
      );
      _emit(_status.copyWith(
        mode: SyncMode.floodWait,
        enabled: true,
        pendingChanges: db.pendingRevisionCount,
        floodWaitSeconds: fw.seconds,
        statusMessage: 'Telegram rate limit: retrying sync in ${fw.seconds}s.',
      ));
    } catch (e, st) {
      AppLogger.instance.error('Sync', e, st);
      _emit(_status.copyWith(
        mode: SyncMode.error,
        enabled: true,
        pendingChanges: db.pendingRevisionCount,
        statusMessage: 'Sync check paused: $e',
      ));
    }
  }

  /// Pulls and merges the latest remote Saved Messages index when cloud sync
  /// is enabled (e.g. when the app is reopened or resumed from background).
  Future<void> pullLatestIfEnabled() async {
    if (!db.isCloudSyncEnabled || _pushing) return;
    await initializeAndVerify();
  }

  /// Explicit permission grant ("Allow & Enable Cloud Sync", FR-2.2).
  Future<void> allowAndEnableCloudSync() async {
    AppLogger.instance.info(
      'Sync',
      'Enabling cloud sync (rev=${db.revision}, pending=${db.pendingRevisionCount}, knownMsgId=${db.savedMsgIndexId})',
    );
    db.setMeta('cloud_sync_enabled', 'true');
    db.setMeta('onboarding_completed', 'true');
    // pushNow() pulls and merges any existing Saved Messages index first
    // and edits it in-place instead of creating a duplicate.
    await pushNow(createIfMissing: true);
  }

  /// Explicit local-only choice ("Use Local Cache Only", FR-2.2).
  void useLocalCacheOnly() {
    _cancelTimers();
    _pendingPushAfterCurrent = false;
    db.setMeta('cloud_sync_enabled', 'false');
    db.setMeta('onboarding_completed', 'true');
    AppLogger.instance.info('Sync', 'Switched to local-only mode (rev=${db.revision})');
    _emit(SyncStatus(
      mode: SyncMode.localOnly,
      enabled: false,
      revision: db.revision,
      pendingChanges: 0,
      dirty: false,
    ));
  }

  /// Restores the missing Saved Messages index file without losing any local data (FR-3.4).
  Future<void> restoreToSavedMessages() async {
    AppLogger.instance.info(
      'Sync',
      'Restoring index to Saved Messages (rev=${db.revision}, pending=${db.pendingRevisionCount})',
    );
    db.setMeta('cloud_sync_enabled', 'true');
    db.deleteMeta('saved_msg_index_id');
    _emit(_status.copyWith(
      enabled: true,
      pendingChanges: db.pendingRevisionCount,
      bannerDismissed: false,
      clearStatusMessage: true,
    ));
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
        enabled: false,
        revision: db.revision,
        pendingChanges: 0,
      ));
      return;
    }
    final pending = db.pendingRevisionCount;
    AppLogger.instance.info(
      'Sync',
      'Scheduled debounced sync push (rev=${db.revision}, pending=$pending)',
    );
    _emit(_status.copyWith(
      enabled: true,
      dirty: true,
      revision: db.revision,
      pendingChanges: pending,
    ));

    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () => pushNow());

    _maxWaitTimer ??= Timer(maxWaitDuration, () {
      _debounceTimer?.cancel();
      pushNow();
    });
  }

  Future<void> pushNow({bool createIfMissing = false}) async {
    _cancelTimers();
    if (!db.isCloudSyncEnabled) {
      AppLogger.instance.info('Sync', 'Skipped sync push: cloud sync disabled');
      return;
    }
    if (_pushing) {
      _pendingPushAfterCurrent = true;
      AppLogger.instance.info(
        'Sync',
        'Sync push already in progress; queued follow-up (rev=${db.revision}, pending=${db.pendingRevisionCount})',
      );
      return;
    }
    _pushing = true;
    _pendingPushAfterCurrent = false;
    AppLogger.instance.info(
      'Sync',
      'Starting sync push (rev=${db.revision}, pending=${db.pendingRevisionCount}, createIfMissing=$createIfMissing, knownMsgId=${db.savedMsgIndexId})',
    );
    _emit(_status.copyWith(
      mode: SyncMode.syncing,
      enabled: true,
      pendingChanges: db.pendingRevisionCount,
      clearFloodWait: true,
      clearStatusMessage: true,
    ));

    try {
      final knownMsgId = db.savedMsgIndexId;
      int? effectiveMsgId = knownMsgId;
      // Always check & merge the remote Saved Messages index before pushing so
      // edits/files from another device are never overwritten in-place.
      final remote = await gateway.findSavedMessagesIndex(
        knownMessageId: knownMsgId,
      );
      if (remote == null && knownMsgId != null && !createIfMissing) {
        // Index file was removed from Saved Messages -> Graceful Local Fallback!
        final pending = db.pendingRevisionCount;
        AppLogger.instance.warn(
          'Sync',
          'Push paused: index msgId=$knownMsgId missing from Saved Messages',
        );
        _emit(SyncStatus(
          mode: SyncMode.missingRemoteIndex,
          enabled: true,
          revision: db.revision,
          pendingChanges: pending,
          savedMessageIndexId: knownMsgId,
          dirty: true,
          statusMessage:
              'Working from local cache — index file not found in Saved Messages.',
        ));
        return;
      }

      if (remote != null) {
        effectiveMsgId = remote.messageId;
        final conflicts = db.mergeCompressedSnapshot(remote.bytes);
        db.setMeta('saved_msg_index_id', remote.messageId.toString());
        onRemoteMerged?.call();
        if (conflicts.isNotEmpty) {
          onNameConflicts?.call(conflicts);
        }
        if (db.pendingRevisionCount == 0) {
          AppLogger.instance.info(
            'Sync',
            'Already up to date after merging remote index (msgId=${remote.messageId}, rev=${db.revision})',
          );
          _emit(SyncStatus(
            mode: SyncMode.cloudSynced,
            enabled: true,
            revision: db.revision,
            pendingChanges: 0,
            lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
            savedMessageIndexId: remote.messageId,
            dirty: false,
          ));
          return;
        }
      } else {
        effectiveMsgId = null;
      }

      // Capture revision before exporting so concurrent edits during upload
      // remain marked pending until the follow-up push finishes.
      final pushedRevision = db.revision;
      final gzipBytes = db.exportCompressedSnapshot();
      final newMsgId = await gateway.upsertSavedMessagesIndex(
        gzipBytes: gzipBytes,
        existingMessageId: effectiveMsgId,
      );
      db.setMeta('saved_msg_index_id', newMsgId.toString());
      if (pushedRevision > db.baseRevision) {
        db.setMeta('base_revision', pushedRevision.toString());
      }
      final remainingPending = db.pendingRevisionCount;
      AppLogger.instance.info(
        'Sync',
        'Pushed tgramdrive_index.v1.db.gz rev $pushedRevision (msgId=$newMsgId, ${gzipBytes.length} bytes, remainingPending=$remainingPending)',
      );

      _emit(SyncStatus(
        mode: SyncMode.cloudSynced,
        enabled: true,
        revision: db.revision,
        pendingChanges: remainingPending,
        lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
        savedMessageIndexId: newMsgId,
        dirty: remainingPending > 0,
      ));
    } on FloodWaitException catch (fw, st) {
      AppLogger.instance.error('Sync', fw, st);
      _emit(_status.copyWith(
        mode: SyncMode.floodWait,
        enabled: true,
        pendingChanges: db.pendingRevisionCount,
        floodWaitSeconds: fw.seconds,
        dirty: true,
        statusMessage: 'Rate limited by Telegram. Pausing ${fw.seconds}s.',
      ));
      Future<void>.delayed(fw.backoffDuration, () {
        if (db.isCloudSyncEnabled) pushNow();
      });
    } catch (e, st) {
      AppLogger.instance.error('Sync', e, st);
      _emit(_status.copyWith(
        mode: SyncMode.error,
        enabled: true,
        pendingChanges: db.pendingRevisionCount,
        dirty: true,
        statusMessage: 'Sync failed (local data safe): $e',
      ));
    } finally {
      _pushing = false;
      if (_pendingPushAfterCurrent && db.isCloudSyncEnabled) {
        _pendingPushAfterCurrent = false;
        unawaited(pushNow(createIfMissing: createIfMissing));
      }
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
