import 'dart:async';
import 'dart:typed_data';
import '../../core/config/telegram_config.dart';
import '../models/auth_state.dart';
import '../models/source_channel.dart';

class MissingTelegramMessageException implements Exception {
  const MissingTelegramMessageException(this.chatId, this.messageId);

  final int chatId;
  final int messageId;

  @override
  String toString() =>
      'Message $messageId in chat $chatId is missing on Telegram (MESSAGE_ID_INVALID).';
}

class TelegramDiscoveredFile {
  const TelegramDiscoveredFile({
    required this.chatId,
    required this.messageId,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.createdAtMs,
    this.telegramFileId,
    this.telegramUniqueId,
    this.caption,
  });

  final int chatId;
  final int messageId;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final int createdAtMs;
  final String? telegramFileId;
  final String? telegramUniqueId;
  final String? caption;
}

class ChannelHistoryPage {
  const ChannelHistoryPage({
    required this.files,
    required this.rawCount,
    this.oldestRawMessageId,
  });

  final List<TelegramDiscoveredFile> files;
  final int rawCount;
  final int? oldestRawMessageId;
}

class SavedIndexRemoteFile {
  const SavedIndexRemoteFile({
    required this.chatId,
    required this.messageId,
    required this.bytes,
  });

  final int chatId;
  final int messageId;
  final List<int> bytes;
}

class TelegramSenderInfo {
  const TelegramSenderInfo({
    required this.displayName,
    this.username,
    this.chatTitle,
  });

  final String displayName;
  final String? username;
  final String? chatTitle;

  String get initials {
    final parts = displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      final runes = parts.first.runes.take(2).toList();
      return String.fromCharCodes(runes).toUpperCase();
    }
    final first = String.fromCharCode(parts.first.runes.first);
    final last = String.fromCharCode(parts.last.runes.first);
    return '$first$last'.toUpperCase();
  }
}

/// Resolves human-readable sender metadata (name, optional @username, and
/// source chat title) from a live TDLib `message` via JSON queries.
Future<TelegramSenderInfo?> resolveTelegramSenderInfoFromTdlib({
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) send,
  required int chatId,
  required int messageId,
  int? myUserId,
}) async {
  final msg = await send({
    '@type': 'getMessage',
    'chat_id': chatId,
    'message_id': messageId,
  });

  String? chatTitle;
  if (myUserId != null && chatId == myUserId) {
    chatTitle = 'Saved Messages';
  } else {
    try {
      final chat = await send({'@type': 'getChat', 'chat_id': chatId});
      final t = (chat['title'] as String? ?? '').trim();
      if (t.isNotEmpty) chatTitle = t;
    } catch (_) {}
  }

  String? extractUsername(Map<String, dynamic> obj) {
    final usernamesObj = obj['usernames'] as Map<String, dynamic>?;
    final activeUsernames = usernamesObj?['active_usernames'] as List<dynamic>?;
    final raw = (obj['username'] as String?) ??
        (activeUsernames != null && activeUsernames.isNotEmpty
            ? activeUsernames.first.toString()
            : null);
    if (raw == null || raw.trim().isEmpty) return null;
    return raw.trim();
  }

  Future<TelegramSenderInfo?> resolveUser(int userId) async {
    try {
      final user = await send({'@type': 'getUser', 'user_id': userId});
      final first = (user['first_name'] as String? ?? '').trim();
      final last = (user['last_name'] as String? ?? '').trim();
      final fullName = [first, last].where((s) => s.isNotEmpty).join(' ');
      final username = extractUsername(user);
      final display = fullName.isNotEmpty
          ? fullName
          : (username != null ? '@$username' : 'Telegram User');
      return TelegramSenderInfo(
        displayName: display,
        username: username,
        chatTitle: chatTitle,
      );
    } catch (_) {
      return null;
    }
  }

  Future<TelegramSenderInfo?> resolveChatSender(
    int senderChatId, {
    String? authorSignature,
  }) async {
    try {
      final chat = await send({'@type': 'getChat', 'chat_id': senderChatId});
      final title = (chat['title'] as String? ?? '').trim();
      String? username;
      final typeObj = chat['type'] as Map<String, dynamic>?;
      if (typeObj?['@type'] == 'chatTypeSupergroup') {
        final sgId = (typeObj?['supergroup_id'] as num?)?.toInt();
        if (sgId != null) {
          try {
            final sg = await send({
              '@type': 'getSupergroup',
              'supergroup_id': sgId,
            });
            username = extractUsername(sg);
          } catch (_) {}
        }
      }
      final sig = (authorSignature ?? '').trim();
      final display = sig.isNotEmpty
          ? sig
          : (title.isNotEmpty ? title : 'Channel $senderChatId');
      return TelegramSenderInfo(
        displayName: display,
        username: username,
        chatTitle: chatTitle ?? (title.isNotEmpty ? title : null),
      );
    } catch (_) {
      return null;
    }
  }

  // Prefer original forward origin inside Saved Messages so forwarded files
  // display who originally sent them instead of always showing "You".
  final forwardInfo = msg['forward_info'] as Map<String, dynamic>?;
  final origin = forwardInfo?['origin'] as Map<String, dynamic>?;
  if (origin != null && myUserId != null && chatId == myUserId) {
    final originType = origin['@type'] as String?;
    if (originType == 'messageOriginUser') {
      final uid = (origin['sender_user_id'] as num?)?.toInt();
      if (uid != null) {
        final info = await resolveUser(uid);
        if (info != null) return info;
      }
    } else if (originType == 'messageOriginHiddenUser') {
      final name = (origin['sender_name'] as String? ?? '').trim();
      if (name.isNotEmpty) {
        return TelegramSenderInfo(
          displayName: name,
          chatTitle: chatTitle,
        );
      }
    } else if (originType == 'messageOriginChat') {
      final cid = (origin['sender_chat_id'] as num?)?.toInt();
      if (cid != null) {
        final info = await resolveChatSender(
          cid,
          authorSignature: origin['author_signature'] as String?,
        );
        if (info != null) return info;
      }
    } else if (originType == 'messageOriginChannel') {
      final cid = (origin['chat_id'] as num?)?.toInt();
      if (cid != null) {
        final info = await resolveChatSender(
          cid,
          authorSignature: origin['author_signature'] as String?,
        );
        if (info != null) return info;
      }
    }
  }

  final sender = msg['sender_id'] as Map<String, dynamic>?;
  final senderType = sender?['@type'] as String?;
  if (senderType == 'messageSenderUser') {
    final uid = (sender?['user_id'] as num?)?.toInt();
    if (uid != null) {
      final info = await resolveUser(uid);
      if (info != null) return info;
    }
  } else if (senderType == 'messageSenderChat') {
    final cid = (sender?['chat_id'] as num?)?.toInt();
    if (cid != null) {
      final info = await resolveChatSender(
        cid,
        authorSignature: msg['author_signature'] as String?,
      );
      if (info != null) return info;
    }
  }

  final authorSig = (msg['author_signature'] as String? ?? '').trim();
  if (authorSig.isNotEmpty || chatTitle != null) {
    return TelegramSenderInfo(
      displayName: authorSig.isNotEmpty ? authorSig : chatTitle!,
      chatTitle: chatTitle,
    );
  }
  return null;
}

/// Fetches all mountable Telegram chats (Saved Messages, channels, supergroups,
/// basic groups, private user chats, and bots) from TDLib.
Future<List<SourceChannel>> fetchAvailableSourcesFromTdlib({
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) send,
  int? myUserId,
}) async {
  Future<List<int>> collectListChats(Map<String, dynamic> chatList) async {
    for (var page = 0; page < 5; page++) {
      try {
        await send({
          '@type': 'loadChats',
          'chat_list': chatList,
          'limit': 100,
        });
      } catch (_) {
        // loadChats throws 404 when all chats in this list have been loaded
        break;
      }
    }
    try {
      final res = await send({
        '@type': 'getChats',
        'chat_list': chatList,
        'limit': 500,
      });
      return (res['chat_ids'] as List<dynamic>? ?? const [])
          .map((e) => (e as num).toInt())
          .toList();
    } catch (_) {
      return const [];
    }
  }

  final seenIds = <int>{};
  final chatIds = <int>[];
  for (final listType in ['chatListMain', 'chatListArchive']) {
    final ids = await collectListChats({'@type': listType});
    for (final id in ids) {
      if (seenIds.add(id)) {
        chatIds.add(id);
      }
    }
  }

  final sources = <SourceChannel>[];
  for (final chatId in chatIds) {
    Map<String, dynamic> chat;
    try {
      chat = await send({'@type': 'getChat', 'chat_id': chatId});
    } catch (_) {
      continue;
    }

    final typeObj = chat['type'] as Map<String, dynamic>? ?? const {};
    final chatType = typeObj['@type'] as String?;

    if (myUserId != null && chatId == myUserId) {
      sources.add(SourceChannel(
        chatId: chatId,
        accessHash: 0,
        title: 'Saved Messages',
        sourceType: SourceType.savedMessages,
        canPost: true,
        canDelete: true,
      ));
      continue;
    }

    if (chatType == 'chatTypeSupergroup') {
      final sgId = (typeObj['supergroup_id'] as num?)?.toInt();
      if (sgId == null) continue;
      final isChannel = (typeObj['is_channel'] as bool?) ?? false;
      final sg = await send({'@type': 'getSupergroup', 'supergroup_id': sgId})
          .catchError((_) => <String, dynamic>{});
      final status = sg['status'] as Map<String, dynamic>? ?? const {};
      final statusType = status['@type'] as String?;
      final isCreator = statusType == 'chatMemberStatusCreator';
      final isAdmin = statusType == 'chatMemberStatusAdministrator';
      final perms = chat['permissions'] as Map<String, dynamic>? ?? const {};
      final canSendDocs = (perms['can_send_documents'] as bool?) ??
          (perms['can_send_messages'] as bool?) ??
          false;
      final canPost = isChannel
          ? (isCreator ||
              (isAdmin && (status['can_post_messages'] as bool? ?? false)))
          : (isCreator || isAdmin || canSendDocs);
      final canDelete = isCreator ||
          (isAdmin && (status['can_delete_messages'] as bool? ?? false));

      sources.add(SourceChannel(
        chatId: chatId,
        accessHash: sgId,
        title: chat['title'] as String? ?? 'Channel $chatId',
        sourceType: isChannel ? SourceType.channel : SourceType.supergroup,
        canPost: canPost,
        canDelete: canDelete,
        memberCount: (sg['member_count'] as num?)?.toInt() ?? 0,
      ));
    } else if (chatType == 'chatTypeBasicGroup') {
      final bgId = (typeObj['basic_group_id'] as num?)?.toInt() ?? 0;
      final bg = bgId > 0
          ? await send({'@type': 'getBasicGroup', 'basic_group_id': bgId})
              .catchError((_) => <String, dynamic>{})
          : const <String, dynamic>{};
      final perms = chat['permissions'] as Map<String, dynamic>? ?? const {};
      final canPost = (perms['can_send_documents'] as bool?) ??
          (perms['can_send_messages'] as bool?) ??
          true;
      sources.add(SourceChannel(
        chatId: chatId,
        accessHash: bgId,
        title: chat['title'] as String? ?? 'Group $chatId',
        sourceType: SourceType.group,
        canPost: canPost,
        canDelete: true,
        memberCount: (bg['member_count'] as num?)?.toInt() ?? 0,
      ));
    } else if (chatType == 'chatTypePrivate' || chatType == 'chatTypeSecret') {
      final userId = (typeObj['user_id'] as num?)?.toInt() ?? chatId;
      Map<String, dynamic> user = const {};
      try {
        user = await send({'@type': 'getUser', 'user_id': userId});
      } catch (_) {}
      final userType =
          (user['type'] as Map<String, dynamic>?)?['@type'] as String?;
      final isBot = userType == 'userTypeBot';
      final isDeleted = userType == 'userTypeDeleted';
      final rawTitle = (chat['title'] as String? ?? '').trim();
      final first = (user['first_name'] as String? ?? '').trim();
      final last = (user['last_name'] as String? ?? '').trim();
      final userFull = [first, last].where((s) => s.isNotEmpty).join(' ');
      final title = rawTitle.isNotEmpty
          ? rawTitle
          : (userFull.isNotEmpty ? userFull : 'Chat $chatId');

      final perms = chat['permissions'] as Map<String, dynamic>? ?? const {};
      final canPost = !isDeleted &&
          ((perms['can_send_documents'] as bool?) ??
              (perms['can_send_messages'] as bool?) ??
              true);

      sources.add(SourceChannel(
        chatId: chatId,
        accessHash: userId,
        title: title,
        sourceType: isBot ? SourceType.bot : SourceType.privateChat,
        canPost: canPost,
        canDelete: true,
      ));
    }
  }

  // Ensure Saved Messages is always offered even if not yet in recent chats
  if (myUserId != null && !sources.any((s) => s.chatId == myUserId)) {
    try {
      final savedChat = await send({
        '@type': 'createPrivateChat',
        'user_id': myUserId,
        'force': false,
      });
      sources.insert(
        0,
        SourceChannel(
          chatId: (savedChat['id'] as num).toInt(),
          accessHash: 0,
          title: 'Saved Messages',
          sourceType: SourceType.savedMessages,
          canPost: true,
          canDelete: true,
        ),
      );
    } catch (_) {}
  }

  return sources;
}

abstract class TelegramGateway {
  Stream<AuthState> get authStream;
  AuthState get currentAuth;
  bool get isNativeTdlibLoaded;

  Future<void> initialize(TelegramConfig config, {String? tdlibDir});
  Future<void> submitPhoneNumber(String phoneNumber);
  Future<void> requestQrCodeLogin();
  Future<void> submitVerificationCode(String code);
  Future<void> submitTwoFactorPassword(String password);
  Future<void> logOut();
  Future<void> resetLocalSession();
  Future<void> dispose();

  /// Fetches Channels, Supergroups, and Saved Messages for selection (FR-2.1).
  Future<List<SourceChannel>> fetchAvailableChannels();

  /// Fetches a page of media/document messages from a channel (FR-3.2).
  Future<List<TelegramDiscoveredFile>> fetchChannelHistory({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
  });

  /// Fetches a page of channel history or filtered media with raw TDLib cursor metadata.
  Future<ChannelHistoryPage> fetchChannelHistoryPage({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
    String? searchFilterType,
  });

  /// Finds `tgramdrive_index.v1.db.gz` in Saved Messages (FR-3.4).
  Future<SavedIndexRemoteFile?> findSavedMessagesIndex({int? knownMessageId});

  /// Uploads or edits `tgramdrive_index.v1.db.gz` in Saved Messages in-place (FR-3.3).
  Future<int> upsertSavedMessagesIndex({
    required List<int> gzipBytes,
    int? existingMessageId,
  });

  /// Verifies whether `messageId` still exists in Saved Messages.
  Future<bool> checkMessageExists({required int chatId, required int messageId});

  /// Uploads a single file as an uncompressed Document (FR-4.6).
  Future<TelegramDiscoveredFile> uploadDocument({
    required int chatId,
    required String localPath,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  });

  /// Uploads raw bytes (used on Web where `File` paths do not exist).
  Future<TelegramDiscoveredFile> uploadBytes({
    required int chatId,
    required Uint8List bytes,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  });

  /// Downloads an entire file to a local path (native).
  Future<String> downloadToPath({
    required int chatId,
    required int messageId,
    required String destinationPath,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  });

  /// Downloads an entire file into memory (Web & small previews).
  Future<Uint8List> downloadBytes({
    required int chatId,
    required int messageId,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  });

  /// Downloads a small JPEG/PNG/WebP thumbnail or minithumbnail if available.
  Future<Uint8List?> downloadThumbnailBytes({
    required int chatId,
    required int messageId,
  });

  /// Downloads a medium-clarity preview image variant (e.g. 800-1280px photo
  /// size or server thumbnail >= 240px, never tiny minithumbnails).
  Future<Uint8List?> downloadPreviewBytes({
    required int chatId,
    required int messageId,
  });

  /// Reads a byte range [offset, offset + count) for loopback HTTP streaming (FR-6.2).
  Future<List<int>> readFileChunk({
    required int chatId,
    required int messageId,
    required int offset,
    required int count,
    String? telegramFileId,
  });

  /// Updates message caption (optional on file rename in writable channels).
  Future<void> editMessageCaption({
    required int chatId,
    required int messageId,
    required String caption,
  });

  /// Deletes backing messages from Telegram when emptying Trash (FR-4.5).
  Future<void> deleteMessages({
    required int chatId,
    required List<int> messageIds,
  });

  /// Fetches live Telegram sender metadata (name, optional @username, and source chat title).
  Future<TelegramSenderInfo?> getMessageSenderInfo({
    required int chatId,
    required int messageId,
  });

  /// Downloads the logged-in Telegram user's small profile photo (or minithumbnail fallback).
  Future<Uint8List?> downloadMyProfilePhoto();
}

int tdlibFileSizeOf(Map<String, dynamic> file) {
  final size = (file['size'] as num?)?.toInt() ?? 0;
  if (size > 0) return size;
  return (file['expected_size'] as num?)?.toInt() ?? 0;
}

String? _tdlibRemoteUniqueId(Map<String, dynamic> file) {
  final remote = file['remote'] as Map<String, dynamic>?;
  final uid = remote?['unique_id'] as String?;
  if (uid == null || uid.trim().isEmpty) return null;
  return uid.trim();
}

/// Extracts a [TelegramDiscoveredFile] from a TDLib `message` map.
///
/// Skips uncommitted/failed outgoing messages (`sending_state != null`) and
/// TGramDrive's own `tgramdrive_index.v1.db.gz` sync snapshots so neither is
/// indexed into `fs_nodes`.
TelegramDiscoveredFile? extractFileFromTdlibMessage(
  int chatId,
  Map<String, dynamic> msg,
) {
  if (msg['sending_state'] != null) return null;
  final msgId = (msg['id'] as num?)?.toInt();
  if (msgId == null) return null;
  final dateSec = (msg['date'] as num?)?.toInt() ?? 0;
  final content = msg['content'] as Map<String, dynamic>? ?? const {};
  final cType = content['@type'] as String?;
  final caption = (content['caption']?['text'] as String?) ?? '';

  if (cType == 'messageDocument') {
    final doc = content['document'] as Map<String, dynamic>;
    final fileName = doc['file_name'] as String? ?? 'document_$msgId';
    if (fileName == 'tgramdrive_index.v1.db.gz') return null;
    final file = doc['document'] as Map<String, dynamic>;
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: fileName,
      mimeType: doc['mime_type'] as String? ?? 'application/octet-stream',
      sizeBytes: tdlibFileSizeOf(file),
      createdAtMs: dateSec * 1000,
      telegramFileId: '${file['id']}',
      telegramUniqueId: _tdlibRemoteUniqueId(file),
      caption: caption,
    );
  }

  if (cType == 'messageVideo') {
    final video = content['video'] as Map<String, dynamic>;
    final file = video['video'] as Map<String, dynamic>;
    final fileName = (video['file_name'] as String?)?.isNotEmpty == true
        ? video['file_name'] as String
        : 'video_$msgId.mp4';
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: fileName,
      mimeType: video['mime_type'] as String? ?? 'video/mp4',
      sizeBytes: tdlibFileSizeOf(file),
      createdAtMs: dateSec * 1000,
      telegramFileId: '${file['id']}',
      telegramUniqueId: _tdlibRemoteUniqueId(file),
      caption: caption,
    );
  }

  if (cType == 'messageAnimation') {
    final anim = content['animation'] as Map<String, dynamic>;
    final file = anim['animation'] as Map<String, dynamic>;
    final fileName = (anim['file_name'] as String?)?.isNotEmpty == true
        ? anim['file_name'] as String
        : 'animation_$msgId.mp4';
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: fileName,
      mimeType: anim['mime_type'] as String? ?? 'video/mp4',
      sizeBytes: tdlibFileSizeOf(file),
      createdAtMs: dateSec * 1000,
      telegramFileId: '${file['id']}',
      telegramUniqueId: _tdlibRemoteUniqueId(file),
      caption: caption,
    );
  }

  if (cType == 'messageAudio') {
    final audio = content['audio'] as Map<String, dynamic>;
    final file = audio['audio'] as Map<String, dynamic>;
    final fileName = (audio['file_name'] as String?)?.isNotEmpty == true
        ? audio['file_name'] as String
        : 'audio_$msgId.mp3';
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: fileName,
      mimeType: audio['mime_type'] as String? ?? 'audio/mpeg',
      sizeBytes: tdlibFileSizeOf(file),
      createdAtMs: dateSec * 1000,
      telegramFileId: '${file['id']}',
      telegramUniqueId: _tdlibRemoteUniqueId(file),
      caption: caption,
    );
  }

  if (cType == 'messagePhoto') {
    final photo = content['photo'] as Map<String, dynamic>;
    final sizes = (photo['sizes'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    if (sizes.isEmpty) return null;
    var largest = sizes.last;
    var maxPixels = 0;
    for (final s in sizes) {
      final pixels = ((s['width'] as num?)?.toInt() ?? 0) *
          ((s['height'] as num?)?.toInt() ?? 0);
      if (pixels >= maxPixels) {
        maxPixels = pixels;
        largest = s;
      }
    }
    final file = largest['photo'] as Map<String, dynamic>;
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: 'photo_$msgId.jpg',
      mimeType: 'image/jpeg',
      sizeBytes: tdlibFileSizeOf(file),
      createdAtMs: dateSec * 1000,
      telegramFileId: '${file['id']}',
      telegramUniqueId: _tdlibRemoteUniqueId(file),
      caption: caption,
    );
  }

  return null;
}

/// Tracks `updateMessageSendSucceeded` / `updateMessageSendFailed` updates so
/// outgoing uploads resolve to their server-assigned `message_id` instead of
/// falling back to a temporary local TDLib ID.
class TdlibSendCommitTracker {
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  final Map<int, Map<String, dynamic>> _earlyCommitted = {};
  final Map<int, String> _earlyFailed = {};

  void onSendSucceeded(
    int oldMessageId,
    Map<String, dynamic> committedMessage,
  ) {
    final completer = _pending.remove(oldMessageId);
    if (completer != null) {
      if (!completer.isCompleted) {
        completer.complete(committedMessage);
      }
    } else {
      _earlyCommitted[oldMessageId] = committedMessage;
    }
  }

  void onSendFailed(int oldMessageId, String errorMessage) {
    final completer = _pending.remove(oldMessageId);
    if (completer != null) {
      if (!completer.isCompleted) {
        completer.completeError(Exception(errorMessage));
      }
    } else {
      _earlyFailed[oldMessageId] = errorMessage;
    }
  }

  Future<Map<String, dynamic>> awaitCommitted(
    Map<String, dynamic> sent, {
    Duration timeout = const Duration(seconds: 60),
    bool requireCommitted = false,
  }) async {
    if (sent['sending_state'] == null) return sent;
    final tempId = (sent['id'] as num?)?.toInt();
    if (tempId == null) {
      if (requireCommitted) {
        throw StateError('Uploaded message is missing an ID while sending.');
      }
      return sent;
    }
    final earlyCommit = _earlyCommitted.remove(tempId);
    if (earlyCommit != null) return earlyCommit;
    final earlyErr = _earlyFailed.remove(tempId);
    if (earlyErr != null) throw Exception(earlyErr);
    final c = Completer<Map<String, dynamic>>();
    _pending[tempId] = c;
    return c.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(tempId);
        if (requireCommitted) {
          throw TimeoutException(
            'Timed out waiting for Telegram to commit uploaded message ($tempId).',
            timeout,
          );
        }
        return sent;
      },
    );
  }

  void clear() {
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('TDLib gateway disposed while sending.'));
      }
    }
    _pending.clear();
    _earlyCommitted.clear();
    _earlyFailed.clear();
  }
}
