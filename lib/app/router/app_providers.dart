import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/config/telegram_config.dart';
import '../../core/platform/platform_bridge.dart';
import '../../core/security/biometric_service.dart';
import '../../core/security/secure_store.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/flood_wait.dart';
import '../../core/utils/formatters.dart';
import '../../data/db/local_database.dart';
import '../../data/models/auth_state.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/source_channel.dart';
import '../../data/models/sync_status.dart';
import '../../data/models/tag_item.dart';
import '../../data/models/transfer_task.dart';
import '../../data/sharing/app_link_handler.dart';
import '../../data/sharing/share_handler.dart';
import '../../data/streaming/cache_manager_api.dart';
import '../../data/streaming/stream_server.dart';
import '../../data/sync/channel_indexer.dart';
import '../../data/sync/saved_messages_sync.dart';
import '../../data/tdlib/telegram_gateway.dart';
import '../theme/tgram_colors.dart';

class UploadSourceItem {
  const UploadSourceItem({
    required this.fileName,
    required this.sizeBytes,
    this.localPath,
    this.bytes,
  });

  final String fileName;
  final int sizeBytes;
  final String? localPath;
  final Uint8List? bytes;
}

class AppSettingsState {
  const AppSettingsState({
    this.themePreset = TGramThemePreset.darkSlate,
    this.biometricLockEnabled = false,
    this.isLocked = false,
    this.cacheLimitMb = 2048,
    this.wifiOnlyUploads = true,
    this.parallelWorkers = true,
    this.telegramConfig = TelegramConfig.defaults,
  });

  final TGramThemePreset themePreset;
  final bool biometricLockEnabled;
  final bool isLocked;
  final int cacheLimitMb;
  final bool wifiOnlyUploads;
  final bool parallelWorkers;
  final TelegramConfig telegramConfig;

  AppSettingsState copyWith({
    TGramThemePreset? themePreset,
    bool? biometricLockEnabled,
    bool? isLocked,
    int? cacheLimitMb,
    bool? wifiOnlyUploads,
    bool? parallelWorkers,
    TelegramConfig? telegramConfig,
  }) {
    return AppSettingsState(
      themePreset: themePreset ?? this.themePreset,
      biometricLockEnabled: biometricLockEnabled ?? this.biometricLockEnabled,
      isLocked: isLocked ?? this.isLocked,
      cacheLimitMb: cacheLimitMb ?? this.cacheLimitMb,
      wifiOnlyUploads: wifiOnlyUploads ?? this.wifiOnlyUploads,
      parallelWorkers: parallelWorkers ?? this.parallelWorkers,
      telegramConfig: telegramConfig ?? this.telegramConfig,
    );
  }
}

class WorkspaceState {
  const WorkspaceState({
    this.initialized = false,
    this.onboardingCompleted = false,
    this.section = VirtualNavSection.myFolders,
    this.currentFolderId,
    this.sourceChatIdFilter,
    this.sortBy = FileSortField.updated,
    this.ascending = false,
    this.isGridView = false,
    this.filter = const SearchFilterQuery(),
    this.nodes = const [],
    this.breadcrumbs = const [],
    this.mountedSources = const [],
    this.tags = const [],
    this.selectedIds = const {},
    this.isSelectionMode = false,
    this.inspectedNodeId,
    this.syncStatus = const SyncStatus(),
    this.indexerProgress = const IndexerProgress(),
    this.transfers = const [],
    this.totalFiles = 0,
    this.totalFolders = 0,
    this.totalBytes = 0,
    this.recentSearches = const [],
    this.pendingNameConflicts = const [],
    this.errorToast,
  });

  final bool initialized;
  final bool onboardingCompleted;
  final VirtualNavSection section;
  final String? currentFolderId;
  final int? sourceChatIdFilter;
  final FileSortField sortBy;
  final bool ascending;
  final bool isGridView;
  final SearchFilterQuery filter;
  final List<FsNode> nodes;
  final List<FsNode> breadcrumbs;
  final List<SourceChannel> mountedSources;
  final List<TagItem> tags;
  final Set<String> selectedIds;
  final bool isSelectionMode;
  final String? inspectedNodeId;
  final SyncStatus syncStatus;
  final IndexerProgress indexerProgress;
  final List<TransferTask> transfers;
  final int totalFiles;
  final int totalFolders;
  final int totalBytes;
  final List<String> recentSearches;
  final List<SyncNameConflict> pendingNameConflicts;
  final String? errorToast;

  FsNode? get inspectedNode {
    if (inspectedNodeId == null) return null;
    for (final n in nodes) {
      if (n.id == inspectedNodeId) return n;
    }
    return null;
  }

  WorkspaceState copyWith({
    bool? initialized,
    bool? onboardingCompleted,
    VirtualNavSection? section,
    String? currentFolderId,
    bool clearCurrentFolder = false,
    int? sourceChatIdFilter,
    bool clearSourceFilter = false,
    FileSortField? sortBy,
    bool? ascending,
    bool? isGridView,
    SearchFilterQuery? filter,
    List<FsNode>? nodes,
    List<FsNode>? breadcrumbs,
    List<SourceChannel>? mountedSources,
    List<TagItem>? tags,
    Set<String>? selectedIds,
    bool? isSelectionMode,
    String? inspectedNodeId,
    bool clearInspected = false,
    SyncStatus? syncStatus,
    IndexerProgress? indexerProgress,
    List<TransferTask>? transfers,
    int? totalFiles,
    int? totalFolders,
    int? totalBytes,
    List<String>? recentSearches,
    List<SyncNameConflict>? pendingNameConflicts,
    String? errorToast,
    bool clearToast = false,
  }) {
    return WorkspaceState(
      initialized: initialized ?? this.initialized,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      section: section ?? this.section,
      currentFolderId:
          clearCurrentFolder ? null : (currentFolderId ?? this.currentFolderId),
      sourceChatIdFilter: clearSourceFilter
          ? null
          : (sourceChatIdFilter ?? this.sourceChatIdFilter),
      sortBy: sortBy ?? this.sortBy,
      ascending: ascending ?? this.ascending,
      isGridView: isGridView ?? this.isGridView,
      filter: filter ?? this.filter,
      nodes: nodes ?? this.nodes,
      breadcrumbs: breadcrumbs ?? this.breadcrumbs,
      mountedSources: mountedSources ?? this.mountedSources,
      tags: tags ?? this.tags,
      selectedIds: selectedIds ?? this.selectedIds,
      isSelectionMode: isSelectionMode ?? this.isSelectionMode,
      inspectedNodeId:
          clearInspected ? null : (inspectedNodeId ?? this.inspectedNodeId),
      syncStatus: syncStatus ?? this.syncStatus,
      indexerProgress: indexerProgress ?? this.indexerProgress,
      transfers: transfers ?? this.transfers,
      totalFiles: totalFiles ?? this.totalFiles,
      totalFolders: totalFolders ?? this.totalFolders,
      totalBytes: totalBytes ?? this.totalBytes,
      recentSearches: recentSearches ?? this.recentSearches,
      pendingNameConflicts: pendingNameConflicts ?? this.pendingNameConflicts,
      errorToast: clearToast ? null : (errorToast ?? this.errorToast),
    );
  }
}

final secureStoreProvider = Provider<SecureStore>((ref) {
  return SecureStore(FlutterKeyValueSecretStore());
});

final biometricServiceProvider = Provider<BiometricService>((ref) {
  return BiometricService();
});

final shareHandlerProvider = Provider<ShareHandler>((ref) {
  final handler = ShareHandler();
  handler.initialize();
  ref.onDispose(handler.dispose);
  return handler;
});

final appLinkHandlerProvider = Provider<AppLinkHandler>((ref) {
  final handler = AppLinkHandler();
  handler.initialize();
  ref.onDispose(handler.dispose);
  return handler;
});

final settingsProvider =
    NotifierProvider<SettingsController, AppSettingsState>(
  SettingsController.new,
);

class SettingsController extends Notifier<AppSettingsState> {
  @override
  AppSettingsState build() {
    _load();
    return const AppSettingsState();
  }

  Future<void> _load() async {
    try {
      final store = ref.read(secureStoreProvider);
      final presetRaw = await store.readThemePreset();
      final preset = TGramThemePreset.values.firstWhere(
        (e) => e.name == presetRaw,
        orElse: () => TGramThemePreset.darkSlate,
      );
      final bio = kIsWeb ? false : await store.readBiometricLock();
      final cacheMb = await store.readCacheLimitMb();
      final wifiOnly = await store.readWifiOnlyUploads();
      final parallel = await store.readParallelWorkers();
      final cfg = await store.loadTelegramConfig();

      state = AppSettingsState(
        themePreset: preset,
        biometricLockEnabled: bio,
        isLocked: bio,
        cacheLimitMb: cacheMb,
        wifiOnlyUploads: wifiOnly,
        parallelWorkers: parallel,
        telegramConfig: cfg,
      );
    } catch (e, st) {
      AppLogger.instance.error('Settings', e, st);
    }
  }

  Future<void> setThemePreset(TGramThemePreset preset) async {
    state = state.copyWith(themePreset: preset);
    await ref.read(secureStoreProvider).writeThemePreset(preset.name);
  }

  Future<void> setBiometricLock(bool enabled) async {
    if (kIsWeb) return;
    if (enabled) {
      final supported = await ref.read(biometricServiceProvider).isSupported();
      if (!supported && !kDebugMode) return;
    }
    state = state.copyWith(biometricLockEnabled: enabled, isLocked: false);
    await ref.read(secureStoreProvider).writeBiometricLock(enabled);
  }

  Future<bool> unlockWithBiometrics() async {
    final ok = await ref.read(biometricServiceProvider).authenticate();
    if (ok) {
      state = state.copyWith(isLocked: false);
    }
    return ok;
  }

  Future<void> setCacheLimitMb(int mb) async {
    state = state.copyWith(cacheLimitMb: mb);
    await ref.read(secureStoreProvider).writeCacheLimitMb(mb);
    ref.read(workspaceProvider.notifier).updateCacheLimitMb(mb);
  }

  Future<void> setWifiOnlyUploads(bool val) async {
    state = state.copyWith(wifiOnlyUploads: val);
    await ref.read(secureStoreProvider).writeWifiOnlyUploads(val);
  }

  Future<void> setParallelWorkers(bool val) async {
    state = state.copyWith(parallelWorkers: val);
    await ref.read(secureStoreProvider).writeParallelWorkers(val);
  }

  Future<void> saveTelegramConfig(TelegramConfig cfg) async {
    state = state.copyWith(telegramConfig: cfg);
    await ref.read(secureStoreProvider).saveTelegramConfig(cfg);
  }
}

final authProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  TelegramGateway? _gateway;
  StreamSubscription<AuthState>? _sub;

  TelegramGateway get gateway => _gateway!;

  @override
  AuthState build() {
    ref.onDispose(() {
      _sub?.cancel();
      _gateway?.dispose();
    });
    Future.microtask(_boot);
    return const AuthState(step: AuthStep.initializing);
  }

  Future<void> _boot() async {
    final gw = createPlatformTelegramGateway();
    debugPrint('AuthController._boot gateway=${gw?.runtimeType}');
    if (gw == null) {
      final loadError = getPlatformTdlibLoadError();
      final detail = loadError != null ? '\n$loadError' : '';
      final message =
          'Native TDLib library (libtdjson) could not be loaded on this device.$detail';
      AppLogger.instance.error('Auth', message);
      state = AuthState(
        step: AuthStep.error,
        errorMessage: message,
      );
      return;
    }

    const cfg = TelegramConfig.defaults;
    if (!cfg.isValid) {
      state = const AuthState(
        step: AuthStep.error,
        errorMessage:
            'Telegram API credentials are not configured in this build. Pass --dart-define-from-file=.env or --dart-define=TELEGRAM_API_ID=... and TELEGRAM_API_HASH=... when building.',
      );
      return;
    }

    _gateway = gw;
    _sub = _gateway!.authStream.listen((next) async {
      if (next.errorMessage != null && next.errorMessage!.isNotEmpty) {
        AppLogger.instance.error('Auth', next.errorMessage!);
      }
      final preservedPhoto = (next.step == AuthStep.ready &&
              next.user != null &&
              state.user?.id == next.user!.id)
          ? state.profilePhotoBytes
          : null;
      state = next.copyWith(
        profilePhotoBytes: preservedPhoto,
        clearProfilePhoto: preservedPhoto == null,
      );
      if (next.step == AuthStep.ready && next.user != null) {
        if (preservedPhoto == null) {
          unawaited(_loadProfilePhoto(next.user!.id));
        }
        try {
          await ref.read(secureStoreProvider).upsertAccount(
                SecureAccountRecord(
                  userId: next.user!.id,
                  displayName: next.user!.fullName,
                  phoneNumber: next.user!.phoneNumber,
                  isPremium: next.user!.isPremium,
                  dcId: next.user!.dcId,
                  isDemo: false,
                ),
              );
        } catch (e, st) {
          AppLogger.instance.error('SecureStore', e, st);
        }
        try {
          await ref
              .read(workspaceProvider.notifier)
              .attachSession(user: next.user!, gateway: _gateway!);
        } catch (e, st) {
          AppLogger.instance.error('Workspace', e, st);
          state = state.copyWith(
            step: AuthStep.error,
            errorMessage: 'Failed to open local workspace: $e',
            isBusy: false,
          );
        }
      }
    });

    try {
      final tdDir = await getPlatformTdlibDir();
      await _gateway!.initialize(cfg, tdlibDir: tdDir);
    } catch (e, st) {
      AppLogger.instance.error('Auth', e, st);
      state = AuthState(
        step: AuthStep.error,
        errorMessage: 'Failed to initialize Telegram client: $e',
      );
    }
  }

  Future<void> _loadProfilePhoto(int expectedUserId) async {
    final gw = _gateway;
    if (gw == null) return;
    try {
      final bytes = await gw.downloadMyProfilePhoto();
      if (bytes != null &&
          bytes.isNotEmpty &&
          state.step == AuthStep.ready &&
          state.user?.id == expectedUserId) {
        state = state.copyWith(profilePhotoBytes: bytes);
      }
    } catch (_) {}
  }

  Future<void> submitPhone(String phone) => _gateway!.submitPhoneNumber(phone);
  Future<void> requestQr() => _gateway!.requestQrCodeLogin();
  Future<void> submitCode(String code) => _gateway!.submitVerificationCode(code);
  Future<void> submitPassword(String pwd) =>
      _gateway!.submitTwoFactorPassword(pwd);

  Future<void> retryConnection() async {
    await _sub?.cancel();
    _sub = null;
    final gw = _gateway;
    _gateway = null;
    if (gw != null) {
      await gw.resetLocalSession();
      await gw.dispose();
    }
    state = const AuthState(step: AuthStep.initializing);
    await _boot();
  }

  Future<void> logOut() async {
    final uid = state.user?.id;
    await ref.read(workspaceProvider.notifier).detachSession();
    await _gateway?.logOut();
    if (uid != null) {
      try {
        await ref.read(secureStoreProvider).removeAccount(uid);
      } catch (e) {
        debugPrint('Non-fatal account removal error: $e');
      }
    }
  }
}

final workspaceProvider =
    NotifierProvider<WorkspaceController, WorkspaceState>(
  WorkspaceController.new,
);

class WorkspaceController extends Notifier<WorkspaceState> {
  LocalDatabase? _db;
  TelegramGateway? _gateway;
  SavedMessagesSync? _sync;
  ChannelIndexer? _indexer;
  StreamServerAdapter? _streamServer;
  AppCacheManager? _cacheManager;
  TelegramUser? _user;

  StreamSubscription<SyncStatus>? _syncSub;
  StreamSubscription<IndexerProgress>? _indexerSub;
  final Map<String, Uint8List?> _thumbCache = {};
  final Map<String, Future<Uint8List?>> _thumbInFlight = {};
  final Map<String, Uint8List?> _previewCache = {};
  final Map<String, Future<Uint8List?>> _previewInFlight = {};
  final Map<String, TelegramSenderInfo> _senderInfoCache = {};
  final Map<String, Future<TelegramSenderInfo?>> _senderInfoInFlight = {};

  @override
  WorkspaceState build() {
    ref.onDispose(() {
      _syncSub?.cancel();
      _indexerSub?.cancel();
      _sync?.dispose();
      _indexer?.dispose();
      _streamServer?.stop();
      _db?.close();
    });
    return const WorkspaceState();
  }

  LocalDatabase? get db => _db;
  AppCacheManager? get cacheManager => _cacheManager;
  StreamServerAdapter? get streamServer => _streamServer;
  TelegramGateway? get gateway => _gateway;

  Future<void> attachSession({
    required TelegramUser user,
    required TelegramGateway gateway,
  }) async {
    if (_user?.id == user.id && _db != null) return;
    await detachSession();

    _user = user;
    _gateway = gateway;
    _db = await LocalDatabase.openForUser(userId: user.id);

    final limitMb = ref.read(settingsProvider).cacheLimitMb;
    _cacheManager = await createAppCacheManager(
      db: _db!,
      gateway: gateway,
      userId: user.id,
      maxCacheBytes: limitMb * 1024 * 1024,
    );

    _streamServer = createPlatformStreamServer(
      gateway,
      onMissingMessage: (nodeId) {
        _db?.markMissingOnTelegram(nodeId, true);
        refreshView();
      },
    );
    await _streamServer!.start();

    _sync = SavedMessagesSync(
      db: _db!,
      gateway: gateway,
      onRemoteMerged: refreshView,
      onNameConflicts: _enqueueNameConflicts,
    );
    _syncSub = _sync!.statusStream.listen((s) {
      state = state.copyWith(syncStatus: s);
    });

    _indexer = ChannelIndexer(
      db: _db!,
      gateway: gateway,
      onIndexedBatch: refreshView,
      onRelinked: () => _sync?.schedulePush(),
    );
    _indexerSub = _indexer!.progressStream.listen((p) {
      state = state.copyWith(indexerProgress: p);
    });

    await _sync!.initializeAndVerify(savedMessagesChatId: user.id);

    state = state.copyWith(
      initialized: true,
      onboardingCompleted: _db!.hasCompletedOnboarding,
      syncStatus: _sync!.currentStatus,
    );
    refreshView();

    if (_db!.hasCompletedOnboarding) {
      final sources = _db!.getMountedSources();
      if (sources.isNotEmpty) {
        unawaited(_indexer!.indexSources(sources));
      }
    }
  }

  Future<void> detachSession() async {
    await _syncSub?.cancel();
    await _indexerSub?.cancel();
    _sync?.dispose();
    _indexer?.dispose();
    await _streamServer?.stop();
    _db?.close();
    _sync = null;
    _indexer = null;
    _streamServer = null;
    _cacheManager = null;
    _db = null;
    _user = null;
    _thumbCache.clear();
    _thumbInFlight.clear();
    _previewCache.clear();
    _previewInFlight.clear();
    _senderInfoCache.clear();
    _senderInfoInFlight.clear();
    state = const WorkspaceState();
  }

  void updateCacheLimitMb(int mb) {
    _cacheManager?.maxCacheBytes = mb * 1024 * 1024;
    _cacheManager?.evictIfNeeded();
  }

  void refreshView() {
    final db = _db;
    if (db == null) return;
    final nodes = db.listNodes(
      section: state.section,
      currentFolderId: state.currentFolderId,
      sourceChatIdFilter: state.sourceChatIdFilter,
      sortBy: state.sortBy,
      ascending: state.ascending,
      filter: state.filter,
    );
    final breadcrumbs = state.section == VirtualNavSection.myFolders
        ? db.getBreadcrumbs(state.currentFolderId)
        : const <FsNode>[];
    final sources = db.getMountedSources();
    final tags = db.getAllTags();
    final stats = db.getLibraryStats();

    final visibleIds = nodes.map((n) => n.id).toSet();
    final reconciledSelected =
        state.selectedIds.where(visibleIds.contains).toSet();
    final keepSelectionMode = state.isSelectionMode &&
        nodes.isNotEmpty &&
        (state.selectedIds.isEmpty || reconciledSelected.isNotEmpty);
    final clearInspected = state.inspectedNodeId != null &&
        !visibleIds.contains(state.inspectedNodeId);

    state = state.copyWith(
      onboardingCompleted: db.hasCompletedOnboarding,
      nodes: nodes,
      breadcrumbs: breadcrumbs,
      mountedSources: sources,
      tags: tags,
      selectedIds: reconciledSelected,
      isSelectionMode: keepSelectionMode,
      clearInspected: clearInspected,
      totalFiles: stats.totalFiles,
      totalFolders: stats.totalFolders,
      totalBytes: stats.totalBytes,
    );
  }

  Future<List<SourceChannel>> fetchAvailableChannels() async {
    return _gateway?.fetchAvailableChannels() ?? const [];
  }

  Future<void> completeChannelOnboarding({
    required List<SourceChannel> selectedChannels,
    required bool enableCloudSync,
  }) async {
    final db = _db;
    if (db == null) return;
    db.setMountedSources(selectedChannels);
    if (enableCloudSync) {
      await _sync?.allowAndEnableCloudSync();
    } else {
      _sync?.useLocalCacheOnly();
    }
    state = state.copyWith(onboardingCompleted: true);
    refreshView();
    unawaited(_indexer?.indexSources(db.getMountedSources()));
  }

  Future<void> updateMountedChannels(List<SourceChannel> selectedChannels) async {
    final db = _db;
    if (db == null) return;
    _indexer?.cancel();
    db.setMountedSources(selectedChannels);
    _sync?.schedulePush();
    refreshView();
    final active = db.getMountedSources();
    if (active.isNotEmpty) {
      unawaited(_indexer?.indexSources(active));
    } else {
      unawaited(_indexer?.indexSources(const []));
    }
  }

  Future<void> pullLatestRemoteIndexOnResume() async {
    if (_db == null || _sync == null) return;
    await _sync!.pullLatestIfEnabled();
    refreshView();
  }

  void _enqueueNameConflicts(List<SyncNameConflict> conflicts) {
    if (conflicts.isEmpty) return;
    final existingIds =
        state.pendingNameConflicts.map((c) => c.nodeId).toSet();
    final merged = [
      ...state.pendingNameConflicts,
      for (final c in conflicts)
        if (!existingIds.contains(c.nodeId)) c,
    ];
    state = state.copyWith(pendingNameConflicts: merged);
  }

  Future<void> resolveNameConflicts(Map<String, String> resolutions) async {
    final db = _db;
    if (db == null) {
      state = state.copyWith(pendingNameConflicts: const []);
      return;
    }
    var changed = false;
    try {
      for (final conflict in state.pendingNameConflicts) {
        final chosen = resolutions[conflict.nodeId]?.trim();
        if (chosen != null &&
            chosen.isNotEmpty &&
            chosen != conflict.resolvedName) {
          db.renameNode(conflict.nodeId, chosen);
          changed = true;
        }
      }
      state = state.copyWith(pendingNameConflicts: const []);
      if (changed) {
        _sync?.schedulePush();
        refreshView();
      }
    } catch (e) {
      state = state.copyWith(errorToast: e.toString());
    }
  }

  void dismissNameConflicts() {
    state = state.copyWith(pendingNameConflicts: const []);
  }

  List<String> getSiblingNames(
    String? parentId, {
    Set<String> excludeNodeIds = const {},
  }) {
    return _db?.getSiblingNames(
          parentId: parentId,
          excludeNodeIds: excludeNodeIds,
        ) ??
        const [];
  }

  String suggestNonConflictingName({
    required String? parentId,
    required String desiredName,
    required bool isFolder,
    Set<String> extraTakenLowerNames = const {},
    Set<String> excludeNodeIds = const {},
    bool numbered = true,
  }) {
    final db = _db;
    if (db == null) return desiredName;
    return db.suggestNonConflictingName(
      parentId: parentId,
      desiredName: desiredName,
      isFolder: isFolder,
      extraTakenLowerNames: extraTakenLowerNames,
      excludeNodeIds: excludeNodeIds,
      numbered: numbered,
    );
  }

  Future<void> enableOrDisableCloudSync(bool enable) async {
    if (enable) {
      await _sync?.allowAndEnableCloudSync();
    } else {
      _sync?.useLocalCacheOnly();
    }
  }

  Future<void> restoreSavedMessagesIndex() async {
    await _sync?.restoreToSavedMessages();
  }

  Future<void> syncNow() async {
    await _sync?.pushNow(createIfMissing: true);
  }

  void dismissSyncBanner() {
    _sync?.dismissBanner();
  }

  void selectSection(VirtualNavSection section, {int? sourceChatId}) {
    state = state.copyWith(
      section: section,
      clearCurrentFolder: true,
      sourceChatIdFilter: sourceChatId,
      clearSourceFilter: sourceChatId == null,
      selectedIds: const {},
      isSelectionMode: false,
      clearInspected: true,
    );
    refreshView();
  }

  void openFolder(String? folderId) {
    state = state.copyWith(
      section: VirtualNavSection.myFolders,
      currentFolderId: folderId,
      clearCurrentFolder: folderId == null,
      filter: state.filter.copyWith(text: ''),
      selectedIds: const {},
      isSelectionMode: false,
      clearInspected: true,
    );
    refreshView();
  }

  void navigateUp() {
    if (state.breadcrumbs.isEmpty) return;
    if (state.breadcrumbs.length == 1) {
      openFolder(null);
    } else {
      openFolder(state.breadcrumbs[state.breadcrumbs.length - 2].id);
    }
  }

  void toggleViewMode(bool grid) {
    state = state.copyWith(isGridView: grid);
  }

  void setSort(FileSortField sortBy, {bool? ascending}) {
    final nextAsc = ascending ??
        (state.sortBy == sortBy ? !state.ascending : sortBy == FileSortField.name);
    state = state.copyWith(sortBy: sortBy, ascending: nextAsc);
    refreshView();
  }

  void updateFilter(SearchFilterQuery nextFilter) {
    state = state.copyWith(filter: nextFilter);
    refreshView();
  }

  void clearFilters() {
    state = state.copyWith(filter: const SearchFilterQuery());
    refreshView();
  }

  void addRecentSearch(String term) {
    final trimmed = term.trim();
    if (trimmed.isEmpty) return;
    final next = [
      trimmed,
      ...state.recentSearches
          .where((t) => t.toLowerCase() != trimmed.toLowerCase()),
    ].take(8).toList();
    state = state.copyWith(recentSearches: next);
  }

  void clearRecentSearches() {
    state = state.copyWith(recentSearches: const []);
  }

  void toggleSelection(String nodeId, {bool multi = false}) {
    final effectiveMulti = multi || state.isSelectionMode;
    final next = Set<String>.from(state.selectedIds);
    if (!effectiveMulti) {
      next
        ..clear()
        ..add(nodeId);
      state = state.copyWith(
        selectedIds: next,
        isSelectionMode: false,
        inspectedNodeId: nodeId,
      );
      return;
    }

    if (next.contains(nodeId)) {
      next.remove(nodeId);
    } else {
      next.add(nodeId);
    }

    if (next.isEmpty) {
      state = state.copyWith(
        selectedIds: const {},
        isSelectionMode: false,
        clearInspected: true,
      );
    } else {
      state = state.copyWith(
        selectedIds: next,
        isSelectionMode: true,
        inspectedNodeId: next.contains(nodeId) ? nodeId : next.last,
      );
    }
  }

  void enterSelectionMode([String? initialNodeId]) {
    final next = Set<String>.from(state.selectedIds);
    if (initialNodeId != null) {
      next.add(initialNodeId);
    }
    state = state.copyWith(
      selectedIds: next,
      isSelectionMode: true,
      inspectedNodeId: initialNodeId ?? state.inspectedNodeId,
    );
  }

  void selectRangeTo(String nodeId) {
    final visible = state.nodes;
    final targetIdx = visible.indexWhere((n) => n.id == nodeId);
    if (targetIdx < 0) return;

    final anchorId = state.inspectedNodeId ??
        (state.selectedIds.isNotEmpty ? state.selectedIds.last : nodeId);
    var anchorIdx = visible.indexWhere((n) => n.id == anchorId);
    if (anchorIdx < 0) anchorIdx = targetIdx;

    final start = anchorIdx < targetIdx ? anchorIdx : targetIdx;
    final end = anchorIdx < targetIdx ? targetIdx : anchorIdx;
    final next = Set<String>.from(state.selectedIds);
    for (var i = start; i <= end; i++) {
      next.add(visible[i].id);
    }
    state = state.copyWith(
      selectedIds: next,
      isSelectionMode: next.isNotEmpty,
      inspectedNodeId: nodeId,
    );
  }

  void selectAllVisible() {
    final allIds = state.nodes.map((n) => n.id).toSet();
    state = state.copyWith(
      selectedIds: allIds,
      isSelectionMode: allIds.isNotEmpty,
      inspectedNodeId: allIds.isNotEmpty ? state.nodes.first.id : null,
      clearInspected: allIds.isEmpty,
    );
  }

  void clearSelection() {
    state = state.copyWith(
      selectedIds: const {},
      isSelectionMode: false,
      clearInspected: true,
    );
  }

  FsNode? createFolder(
    String name, {
    String? parentId,
    bool useCurrentFolderIfNull = true,
  }) {
    final db = _db;
    if (db == null) return null;
    try {
      final effectiveParentId = parentId ??
          (useCurrentFolderIfNull &&
                  state.section == VirtualNavSection.myFolders
              ? state.currentFolderId
              : null);
      final created = db.createFolder(
        parentId: effectiveParentId,
        name: name,
      );
      _sync?.schedulePush();
      refreshView();
      return created;
    } catch (e) {
      state = state.copyWith(errorToast: e.toString());
      return null;
    }
  }

  Future<void> renameNode(
    FsNode node,
    String newName, {
    bool updateTelegramCaption = false,
  }) async {
    final db = _db;
    if (db == null) return;
    try {
      db.renameNode(node.id, newName);
      if (updateTelegramCaption &&
          !node.isFolder &&
          node.backingMessage != null) {
        final src = db.getSource(node.backingMessage!.chatId);
        if (src?.canPost == true) {
          await _gateway?.editMessageCaption(
            chatId: node.backingMessage!.chatId,
            messageId: node.backingMessage!.messageId,
            caption: newName,
          );
        }
      }
      _sync?.schedulePush();
      refreshView();
    } catch (e) {
      state = state.copyWith(errorToast: e.toString());
    }
  }

  void moveNodes(
    List<String> nodeIds,
    String? destinationFolderId, {
    Map<String, String>? renamedNames,
  }) {
    final db = _db;
    if (db == null) return;
    try {
      db.moveNodes(
        nodeIds,
        destinationFolderId,
        renamedNames: renamedNames,
      );
      _sync?.schedulePush();
      state = state.copyWith(selectedIds: const {}, isSelectionMode: false);
      refreshView();
    } catch (e) {
      state = state.copyWith(errorToast: e.toString());
    }
  }

  void copyReference(String nodeId, String? destinationFolderId) {
    final db = _db;
    if (db == null) return;
    try {
      db.copyReference(nodeId, destinationFolderId);
      _sync?.schedulePush();
      refreshView();
    } catch (e) {
      state = state.copyWith(errorToast: e.toString());
    }
  }

  void toggleStarred(FsNode node) {
    _db?.setStarred(node.id, !node.isStarred);
    _sync?.schedulePush();
    refreshView();
  }

  Future<void> toggleOfflinePin(FsNode node) async {
    final db = _db;
    if (db == null) return;
    if (node.isOfflinePinned) {
      db.setOfflinePinned(node.id, false);
      _sync?.schedulePush();
      refreshView();
      return;
    }
    if (node.isFolder) {
      db.setOfflinePinned(node.id, true);
      _sync?.schedulePush();
      refreshView();
      return;
    }
    try {
      await _cacheManager?.ensureCachedBytes(node, pinOffline: true);
      _sync?.schedulePush();
      refreshView();
    } catch (e) {
      state = state.copyWith(errorToast: 'Offline pin failed: $e');
    }
  }

  void updateNodeNote(String nodeId, String? note) {
    _db?.updateNote(nodeId, note);
    _sync?.schedulePush();
    refreshView();
  }

  void trashNodes(List<String> nodeIds) {
    _db?.trashNodes(nodeIds);
    _sync?.schedulePush();
    state = state.copyWith(
      selectedIds: const {},
      isSelectionMode: false,
      clearInspected: true,
    );
    refreshView();
  }

  void restoreNodes(List<String> nodeIds) {
    _db?.restoreNodes(nodeIds);
    _sync?.schedulePush();
    state = state.copyWith(selectedIds: const {}, isSelectionMode: false);
    refreshView();
  }

  Future<void> emptyTrash({required bool deleteFromTelegram}) async {
    final db = _db;
    if (db == null) return;
    final trashed = db.listNodes(section: VirtualNavSection.trash);
    if (deleteFromTelegram) {
      final byChat = <int, List<int>>{};
      for (final n in trashed) {
        final bm = n.backingMessage;
        if (!n.isFolder && bm != null) {
          final src = db.getSource(bm.chatId);
          if (src?.canDelete == true) {
            byChat.putIfAbsent(bm.chatId, () => []).add(bm.messageId);
          }
        }
      }
      for (final entry in byChat.entries) {
        try {
          await _gateway?.deleteMessages(
            chatId: entry.key,
            messageIds: entry.value,
          );
        } catch (_) {}
      }
    }
    db.emptyTrash();
    _sync?.schedulePush();
    refreshView();
  }

  Future<void> deleteForever(
    List<String> nodeIds, {
    bool deleteFromTelegram = false,
  }) async {
    final db = _db;
    if (db == null) return;
    if (deleteFromTelegram) {
      for (final id in nodeIds) {
        final node = db.getNodeById(id);
        final bm = node?.backingMessage;
        if (node != null && !node.isFolder && bm != null) {
          final src = db.getSource(bm.chatId);
          if (src?.canDelete == true) {
            await _gateway
                ?.deleteMessages(chatId: bm.chatId, messageIds: [bm.messageId])
                .catchError((_) {});
          }
        }
      }
    }
    db.deleteForever(nodeIds);
    _sync?.schedulePush();
    state = state.copyWith(
      selectedIds: const {},
      isSelectionMode: false,
      clearInspected: true,
    );
    refreshView();
  }

  TagItem? createTag(String name, String colorHex) {
    try {
      final tag = _db?.createTag(name, colorHex);
      _sync?.schedulePush();
      refreshView();
      return tag;
    } catch (e) {
      state = state.copyWith(errorToast: e.toString());
      return null;
    }
  }

  void toggleNodeTag(String nodeId, String tagId, bool attach) {
    _db?.toggleNodeTag(nodeId, tagId, attach);
    _sync?.schedulePush();
    refreshView();
  }

  void deleteTag(String tagId) {
    _db?.deleteTag(tagId);
    _sync?.schedulePush();
    refreshView();
  }

  Future<void> uploadPickedFiles({
    required List<PlatformFile> pickedFiles,
    required int targetChatId,
    String? targetFolderId,
    bool useCurrentFolderIfNull = false,
  }) async {
    final items = <UploadSourceItem>[];
    for (final pf in pickedFiles) {
      if (kIsWeb || pf.path == null) {
        final bytes = await pf.readAsBytes();
        final syncLen = pf.lengthSync() ?? 0;
        items.add(UploadSourceItem(
          fileName: pf.name,
          sizeBytes: bytes.isNotEmpty ? bytes.length : syncLen,
          bytes: bytes,
        ));
      } else {
        var len = pf.lengthSync() ?? 0;
        if (len <= 0) len = (await pf.length()) ?? 0;
        if (len <= 0) len = (await getPlatformFileSize(pf.path!)) ?? 0;
        items.add(UploadSourceItem(
          fileName: pf.name,
          sizeBytes: len,
          localPath: pf.path,
        ));
      }
    }
    await uploadItems(
      items: items,
      targetChatId: targetChatId,
      targetFolderId: targetFolderId,
      useCurrentFolderIfNull: useCurrentFolderIfNull,
    );
  }

  Future<void> uploadFiles({
    required List<String> localPaths,
    required int targetChatId,
    String? targetFolderId,
    bool useCurrentFolderIfNull = false,
  }) async {
    final items = <UploadSourceItem>[];
    for (final path in localPaths) {
      final size = await getPlatformFileSize(path) ?? 0;
      items.add(UploadSourceItem(
        fileName: p.basename(path),
        sizeBytes: size,
        localPath: path,
      ));
    }
    await uploadItems(
      items: items,
      targetChatId: targetChatId,
      targetFolderId: targetFolderId,
      useCurrentFolderIfNull: useCurrentFolderIfNull,
    );
  }

  Future<void> uploadItems({
    required List<UploadSourceItem> items,
    required int targetChatId,
    String? targetFolderId,
    bool useCurrentFolderIfNull = false,
  }) async {
    final db = _db;
    final gateway = _gateway;
    if (db == null || gateway == null) return;
    final maxBytes = _user?.maxSingleFileBytes ?? (2000 * 1024 * 1024);
    final destinationFolderId = targetFolderId ??
        (useCurrentFolderIfNull && state.section == VirtualNavSection.myFolders
            ? state.currentFolderId
            : null);

    for (final item in items) {
      var size = item.sizeBytes;
      if (size <= 0 && item.bytes != null && item.bytes!.isNotEmpty) {
        size = item.bytes!.length;
      }
      if (size <= 0 && !kIsWeb && item.localPath != null) {
        size = (await getPlatformFileSize(item.localPath!)) ?? 0;
      }
      final name = item.fileName;

      if (size > maxBytes) {
        state = state.copyWith(
          errorToast:
              '$name exceeds your Telegram account single-file limit (${Formatters.formatBytes(maxBytes)}).',
        );
        continue;
      }

      final taskId = Formatters.newUuidV7();
      var task = TransferTask(
        id: taskId,
        fileName: name,
        direction: TransferDirection.upload,
        totalBytes: size,
        state: TransferState.running,
        targetChatId: targetChatId,
        targetFolderId: destinationFolderId,
        localPath: item.localPath,
      );
      _upsertTransfer(task);

      try {
        Uint8List? bytes = item.bytes;
        if (bytes == null && item.localPath != null && kIsWeb) {
          bytes = await readPlatformFilePath(item.localPath!);
        }
        if (size <= 0 && bytes != null && bytes.isNotEmpty) {
          size = bytes.length;
          task = task.copyWith(totalBytes: size);
          _upsertTransfer(task);
        }

        String? sha;
        TelegramDiscoveredFile uploaded;
        final started = DateTime.now();
        var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);

        void handleProgress(int sent, int total) {
          final now = DateTime.now();
          final effectiveTotal = total > 0 ? total : task.totalBytes;
          final isDone = effectiveTotal > 0 && sent >= effectiveTotal;
          if (!isDone && now.difference(lastUpdate).inMilliseconds < 100) {
            return;
          }
          lastUpdate = now;
          final secs = now.difference(started).inMilliseconds / 1000.0;
          task = task.copyWith(
            totalBytes: effectiveTotal,
            transferredBytes: sent,
            speedBytesPerSec: secs > 0 ? sent / secs : 0.0,
            state: TransferState.running,
          );
          _upsertTransfer(task);
        }

        if (!kIsWeb && item.localPath != null) {
          final fileBytes = await readPlatformFilePath(item.localPath!);
          if (fileBytes != null) {
            if (size <= 0 && fileBytes.isNotEmpty) {
              size = fileBytes.length;
              task = task.copyWith(totalBytes: size);
              _upsertTransfer(task);
            }
            sha = sha256.convert(fileBytes).toString();
          }
          uploaded = await gateway.uploadDocument(
            chatId: targetChatId,
            localPath: item.localPath!,
            fileName: name,
            onProgress: handleProgress,
          );
        } else if (bytes != null) {
          sha = sha256.convert(bytes).toString();
          uploaded = await gateway.uploadBytes(
            chatId: targetChatId,
            bytes: bytes,
            fileName: name,
            onProgress: handleProgress,
          );
        } else {
          throw StateError('No readable file data for $name');
        }

        final finalSize = uploaded.sizeBytes > 0
            ? uploaded.sizeBytes
            : (bytes != null && bytes.isNotEmpty ? bytes.length : size);

        db.upsertTelegramFile(
          parentId: destinationFolderId,
          sourceChatId: targetChatId,
          messageId: uploaded.messageId,
          telegramFileId: uploaded.telegramFileId,
          telegramUniqueId: uploaded.telegramUniqueId,
          name: name,
          mimeType: uploaded.mimeType,
          sizeBytes: finalSize,
          sha256: sha,
          createdAt: uploaded.createdAtMs,
          relinkUnmounted: destinationFolderId == null,
        );
        _sync?.schedulePush();
        _upsertTransfer(task.copyWith(
          totalBytes: finalSize,
          transferredBytes: finalSize,
          state: TransferState.completed,
        ));
        refreshView();
      } on FloodWaitException catch (fw) {
        _upsertTransfer(task.copyWith(
          state: TransferState.failed,
          errorMessage: 'Telegram rate limit: retry in ${fw.seconds}s',
        ));
      } catch (e) {
        _upsertTransfer(task.copyWith(
          state: TransferState.failed,
          errorMessage: e.toString(),
        ));
      }
    }
  }

  Future<Uint8List?> loadThumbnailBytes(FsNode node) => _loadCachedVariant(
        node: node,
        cache: _thumbCache,
        inFlight: _thumbInFlight,
        maxEntries: 250,
        loader: (gw, chatId, messageId) async {
          var bytes = await gw.downloadThumbnailBytes(
            chatId: chatId,
            messageId: messageId,
          );
          // Only inline-cache small document images <= 512 KB for grid/list tiles.
          if ((bytes == null || bytes.isEmpty) &&
              node.category == FileCategory.image &&
              node.sizeBytes > 0 &&
              node.sizeBytes <= 512 * 1024 &&
              _cacheManager != null) {
            try {
              bytes = await _cacheManager!.ensureCachedBytes(node);
            } catch (_) {}
          }
          return bytes;
        },
      );

  /// Loads a medium-clarity preview image variant (~800-1280px or server
  /// thumbnail) with in-memory LRU caching for fast sibling navigation.
  Future<Uint8List?> loadPreviewBytes(FsNode node) => _loadCachedVariant(
        node: node,
        cache: _previewCache,
        inFlight: _previewInFlight,
        maxEntries: 30,
        loader: (gw, chatId, messageId) => gw.downloadPreviewBytes(
          chatId: chatId,
          messageId: messageId,
        ),
      );

  Future<Uint8List?> _loadCachedVariant({
    required FsNode node,
    required Map<String, Uint8List?> cache,
    required Map<String, Future<Uint8List?>> inFlight,
    required int maxEntries,
    required Future<Uint8List?> Function(
      TelegramGateway gw,
      int chatId,
      int messageId,
    ) loader,
  }) {
    if (node.isFolder ||
        node.isMissingOnTelegram ||
        (node.category != FileCategory.image &&
            node.category != FileCategory.video)) {
      return Future.value(null);
    }
    if (cache.containsKey(node.id)) {
      return Future.value(cache[node.id]);
    }
    final existing = inFlight[node.id];
    if (existing != null) return existing;

    final bm = node.backingMessage;
    final gw = _gateway;
    if (bm == null || gw == null) return Future.value(null);

    final fut = () async {
      try {
        final bytes = await loader(gw, bm.chatId, bm.messageId);
        final resolved = (bytes != null && bytes.isNotEmpty) ? bytes : null;
        if (resolved != null) {
          if (cache.length >= maxEntries) {
            cache.remove(cache.keys.first);
          }
          cache[node.id] = resolved;
        }
        return resolved;
      } catch (_) {
        return null;
      } finally {
        inFlight.remove(node.id);
      }
    }();
    inFlight[node.id] = fut;
    return fut;
  }

  /// Resolves and caches Telegram sender metadata (name, @username, source chat)
  /// for preview display.
  Future<TelegramSenderInfo?> loadSenderInfo(FsNode node) {
    final bm = node.backingMessage;
    final gw = _gateway;
    if (bm == null || gw == null) return Future.value(null);

    final key = '${bm.chatId}:${bm.messageId}';
    final cached = _senderInfoCache[key];
    if (cached != null) return Future.value(cached);
    final existing = _senderInfoInFlight[key];
    if (existing != null) return existing;

    final fut = () async {
      try {
        final info = await gw.getMessageSenderInfo(
          chatId: bm.chatId,
          messageId: bm.messageId,
        );
        if (info != null) {
          if (_senderInfoCache.length >= 200) {
            _senderInfoCache.remove(_senderInfoCache.keys.first);
          }
          _senderInfoCache[key] = info;
        }
        return info;
      } catch (_) {
        return null;
      } finally {
        _senderInfoInFlight.remove(key);
      }
    }();
    _senderInfoInFlight[key] = fut;
    return fut;
  }

  Future<bool> saveNodeToDevice(FsNode node) async {
    final cm = _cacheManager;
    if (cm == null) return false;

    final taskId = 'dl_${node.id}_${DateTime.now().millisecondsSinceEpoch}';
    var task = TransferTask(
      id: taskId,
      fileName: node.name,
      direction: TransferDirection.download,
      totalBytes: node.sizeBytes,
      state: TransferState.running,
    );
    _upsertTransfer(task);

    final started = DateTime.now();
    var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);

    try {
      final bytes = await cm.ensureCachedBytes(
        node,
        onProgress: (downloaded, total) {
          final now = DateTime.now();
          final effectiveTotal = total > 0 ? total : task.totalBytes;
          final isDone = effectiveTotal > 0 && downloaded >= effectiveTotal;
          if (!isDone && now.difference(lastUpdate).inMilliseconds < 100) {
            return;
          }
          lastUpdate = now;
          final secs = now.difference(started).inMilliseconds / 1000.0;
          task = task.copyWith(
            totalBytes: effectiveTotal,
            transferredBytes: downloaded,
            speedBytesPerSec: secs > 0 ? downloaded / secs : 0.0,
            state: TransferState.running,
          );
          _upsertTransfer(task);
        },
      );

      final saved = await savePlatformBytes(
        fileName: node.name,
        bytes: bytes,
        mimeType: node.mimeType,
      );
      final finalSize = bytes.isNotEmpty ? bytes.length : task.totalBytes;
      _upsertTransfer(task.copyWith(
        totalBytes: finalSize,
        transferredBytes: finalSize,
        state: TransferState.completed,
      ));
      return saved;
    } on MissingTelegramMessageException catch (e) {
      _upsertTransfer(task.copyWith(
        state: TransferState.failed,
        errorMessage: e.toString(),
      ));
      _db?.markMissingOnTelegram(node.id, true);
      refreshView();
      return false;
    } catch (e) {
      _upsertTransfer(task.copyWith(
        state: TransferState.failed,
        errorMessage: e.toString(),
      ));
      rethrow;
    }
  }

  Future<int> clearLocalPreviewCache() async {
    final freed = await _cacheManager?.clearUnpinnedCache() ?? 0;
    refreshView();
    return freed;
  }

  void clearMissingOnTelegram(String nodeId) {
    _db?.markMissingOnTelegram(nodeId, false);
    refreshView();
  }

  void _upsertTransfer(TransferTask task) {
    final list = List<TransferTask>.from(state.transfers);
    final idx = list.indexWhere((t) => t.id == task.id);
    if (idx >= 0) {
      list[idx] = task;
    } else {
      list.insert(0, task);
    }
    state = state.copyWith(transfers: list);
  }

  void dismissToast() {
    state = state.copyWith(clearToast: true);
  }

  FsNode? getNodeById(String nodeId) => _db?.getNodeById(nodeId);

  List<FsNode> getAllFolders() {
    final db = _db;
    if (db == null) return const [];
    final rows = db.db.select(
      'SELECT * FROM fs_nodes WHERE is_folder = 1 AND is_trashed = 0 ORDER BY name COLLATE NOCASE',
    );
    return rows
        .map((r) => FsNode(
              id: r['id'] as String,
              parentId: r['parent_id'] as String?,
              name: r['name'] as String,
              isFolder: true,
              createdAt: r['created_at'] as int,
              updatedAt: r['updated_at'] as int,
            ))
        .toList();
  }
}
