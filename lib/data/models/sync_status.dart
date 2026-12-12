enum SyncMode {
  notConfigured,
  localOnly,
  cloudSynced,
  syncing,
  missingRemoteIndex,
  floodWait,
  error,
}

class SyncStatus {
  const SyncStatus({
    this.mode = SyncMode.notConfigured,
    this.revision = 0,
    this.lastSyncedAt,
    this.savedMessageIndexId,
    this.dirty = false,
    this.bannerDismissed = false,
    this.floodWaitSeconds,
    this.statusMessage,
  });

  final SyncMode mode;
  final int revision;
  final int? lastSyncedAt;
  final int? savedMessageIndexId;
  final bool dirty;
  final bool bannerDismissed;
  final int? floodWaitSeconds;
  final String? statusMessage;

  bool get isCloudSyncEnabled =>
      mode == SyncMode.cloudSynced ||
      mode == SyncMode.syncing ||
      mode == SyncMode.missingRemoteIndex;

  SyncStatus copyWith({
    SyncMode? mode,
    int? revision,
    int? lastSyncedAt,
    int? savedMessageIndexId,
    bool clearSavedMsgId = false,
    bool? dirty,
    bool? bannerDismissed,
    int? floodWaitSeconds,
    bool clearFloodWait = false,
    String? statusMessage,
  }) {
    return SyncStatus(
      mode: mode ?? this.mode,
      revision: revision ?? this.revision,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      savedMessageIndexId: clearSavedMsgId
          ? null
          : (savedMessageIndexId ?? this.savedMessageIndexId),
      dirty: dirty ?? this.dirty,
      bannerDismissed: bannerDismissed ?? this.bannerDismissed,
      floodWaitSeconds:
          clearFloodWait ? null : (floodWaitSeconds ?? this.floodWaitSeconds),
      statusMessage: statusMessage ?? this.statusMessage,
    );
  }
}
