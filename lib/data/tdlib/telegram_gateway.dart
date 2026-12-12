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
    this.caption,
  });

  final int chatId;
  final int messageId;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final int createdAtMs;
  final String? telegramFileId;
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
}
