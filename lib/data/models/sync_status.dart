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
    this.enabled = false,
    this.revision = 0,
    this.pendingChanges = 0,
    this.lastSyncedAt,
    this.savedMessageIndexId,
    this.dirty = false,
    this.bannerDismissed = false,
    this.floodWaitSeconds,
    this.statusMessage,
  });

  final SyncMode mode;
  final bool enabled;
  final int revision;
  final int pendingChanges;
  final int? lastSyncedAt;
  final int? savedMessageIndexId;
  final bool dirty;
  final bool bannerDismissed;
  final int? floodWaitSeconds;
  final String? statusMessage;

  bool get isCloudSyncEnabled =>
      enabled ||
      mode == SyncMode.cloudSynced ||
      mode == SyncMode.syncing ||
      mode == SyncMode.missingRemoteIndex;

  SyncStatus copyWith({
    SyncMode? mode,
    bool? enabled,
    int? revision,
    int? pendingChanges,
    int? lastSyncedAt,
    int? savedMessageIndexId,
    bool clearSavedMsgId = false,
    bool? dirty,
    bool? bannerDismissed,
    int? floodWaitSeconds,
    bool clearFloodWait = false,
    String? statusMessage,
    bool clearStatusMessage = false,
  }) {
    return SyncStatus(
      mode: mode ?? this.mode,
      enabled: enabled ?? this.enabled,
      revision: revision ?? this.revision,
      pendingChanges: pendingChanges ?? this.pendingChanges,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      savedMessageIndexId: clearSavedMsgId
          ? null
          : (savedMessageIndexId ?? this.savedMessageIndexId),
      dirty: dirty ?? this.dirty,
      bannerDismissed: bannerDismissed ?? this.bannerDismissed,
      floodWaitSeconds:
          clearFloodWait ? null : (floodWaitSeconds ?? this.floodWaitSeconds),
      statusMessage:
          clearStatusMessage ? null : (statusMessage ?? this.statusMessage),
    );
  }
}
