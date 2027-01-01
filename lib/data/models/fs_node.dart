import '../../core/utils/formatters.dart';
import 'tag_item.dart';

class BackingMessage {
  const BackingMessage({
    required this.nodeId,
    required this.chatId,
    required this.messageId,
    this.telegramFileId,
    this.telegramUniqueId,
  });

  final String nodeId;
  final int chatId;
  final int messageId;
  final String? telegramFileId;
  final String? telegramUniqueId;
}

class FsNode {
  const FsNode({
    required this.id,
    this.parentId,
    this.sourceChatId,
    required this.name,
    required this.isFolder,
    this.mimeType,
    this.sizeBytes = 0,
    this.sha256,
    this.isStarred = false,
    this.isOfflinePinned = false,
    this.isTrashed = false,
    this.trashedAt,
    this.note,
    required this.createdAt,
    required this.updatedAt,
    this.isMissingOnTelegram = false,
    this.sourceTitle,
    this.backingMessage,
    this.tags = const [],
    this.childCount = 0,
    this.localCachedPath,
    this.virtualPath,
  });

  final String id;
  final String? parentId;
  final int? sourceChatId;
  final String name;
  final bool isFolder;
  final String? mimeType;
  final int sizeBytes;
  final String? sha256;
  final bool isStarred;
  final bool isOfflinePinned;
  final bool isTrashed;
  final int? trashedAt;
  final String? note;
  final int createdAt;
  final int updatedAt;

  // Hydrated / join metadata
  final bool isMissingOnTelegram;
  final String? sourceTitle;
  final BackingMessage? backingMessage;
  final List<TagItem> tags;
  final int childCount;
  final String? localCachedPath;
  final String? virtualPath;

  FileCategory get category =>
      Formatters.categorize(name, mimeType, isFolder: isFolder);

  /// Effective display timestamp: actual Telegram upload time (`createdAt`)
  /// for files, or last modified time (`updatedAt`) for virtual folders.
  int get displayTimestampMs =>
      isFolder ? updatedAt : (createdAt > 0 ? createdAt : updatedAt);

  bool get isCachedLocally => localCachedPath != null;

  FsNode copyWith({
    String? parentId,
    bool clearParent = false,
    int? sourceChatId,
    String? name,
    String? mimeType,
    int? sizeBytes,
    String? sha256,
    bool? isStarred,
    bool? isOfflinePinned,
    bool? isTrashed,
    int? trashedAt,
    String? note,
    int? updatedAt,
    bool? isMissingOnTelegram,
    String? sourceTitle,
    BackingMessage? backingMessage,
    List<TagItem>? tags,
    int? childCount,
    String? localCachedPath,
    String? virtualPath,
  }) {
    return FsNode(
      id: id,
      parentId: clearParent ? null : (parentId ?? this.parentId),
      sourceChatId: sourceChatId ?? this.sourceChatId,
      name: name ?? this.name,
      isFolder: isFolder,
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      sha256: sha256 ?? this.sha256,
      isStarred: isStarred ?? this.isStarred,
      isOfflinePinned: isOfflinePinned ?? this.isOfflinePinned,
      isTrashed: isTrashed ?? this.isTrashed,
      trashedAt: trashedAt ?? this.trashedAt,
      note: note ?? this.note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isMissingOnTelegram: isMissingOnTelegram ?? this.isMissingOnTelegram,
      sourceTitle: sourceTitle ?? this.sourceTitle,
      backingMessage: backingMessage ?? this.backingMessage,
      tags: tags ?? this.tags,
      childCount: childCount ?? this.childCount,
      localCachedPath: localCachedPath ?? this.localCachedPath,
      virtualPath: virtualPath ?? this.virtualPath,
    );
  }
}

enum VirtualNavSection {
  media,
  allFiles,
  myFolders,
  search,
  sources,
  starred,
  recent,
  offline,
  trash,
  channels,
  settings,
}

enum FileSortField {
  name,
  updated,
  size,
}

enum SizeRangeFilter {
  any,
  under10Mb,
  mb10To100,
  mb100To1Gb,
  over1Gb,
}

class SearchFilterQuery {
  const SearchFilterQuery({
    this.text = '',
    this.sourceChatIds = const {},
    this.categories = const {},
    this.sizeRange = SizeRangeFilter.any,
    this.tagId,
    this.onlyOffline = false,
    this.onlyStarred = false,
    this.afterEpochMs,
    this.beforeEpochMs,
  });

  final String text;
  final Set<int> sourceChatIds;
  final Set<FileCategory> categories;
  final SizeRangeFilter sizeRange;
  final String? tagId;
  final bool onlyOffline;
  final bool onlyStarred;
  final int? afterEpochMs;
  final int? beforeEpochMs;

  bool get hasAnyFilter =>
      text.trim().isNotEmpty ||
      sourceChatIds.isNotEmpty ||
      categories.isNotEmpty ||
      sizeRange != SizeRangeFilter.any ||
      tagId != null ||
      onlyOffline ||
      onlyStarred ||
      afterEpochMs != null ||
      beforeEpochMs != null;

  SearchFilterQuery copyWith({
    String? text,
    Set<int>? sourceChatIds,
    Set<FileCategory>? categories,
    SizeRangeFilter? sizeRange,
    String? tagId,
    bool clearTag = false,
    bool? onlyOffline,
    bool? onlyStarred,
    int? afterEpochMs,
    int? beforeEpochMs,
    bool clearDateRange = false,
  }) {
    return SearchFilterQuery(
      text: text ?? this.text,
      sourceChatIds: sourceChatIds ?? this.sourceChatIds,
      categories: categories ?? this.categories,
      sizeRange: sizeRange ?? this.sizeRange,
      tagId: clearTag ? null : (tagId ?? this.tagId),
      onlyOffline: onlyOffline ?? this.onlyOffline,
      onlyStarred: onlyStarred ?? this.onlyStarred,
      afterEpochMs: clearDateRange ? null : (afterEpochMs ?? this.afterEpochMs),
      beforeEpochMs: clearDateRange ? null : (beforeEpochMs ?? this.beforeEpochMs),
    );
  }
}
