import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../core/config/telegram_config.dart';
import '../models/auth_state.dart';
import '../models/source_channel.dart';
import 'telegram_gateway.dart';

/// Fallback local/offline MTProto simulation gateway used when `libtdjson` is
/// not yet bundled for the target OS (e.g., Android emulator without `.so` or
/// headless widget tests). Preserves full end-to-end flows cleanly.
class DemoTelegramGateway implements TelegramGateway {
  final _authController = StreamController<AuthState>.broadcast();
  AuthState _auth = const AuthState(
    step: AuthStep.waitPhoneNumber,
    usingDemoGateway: true,
  );

  SavedIndexRemoteFile? _remoteSavedIndex;
  final Map<String, Uint8List> _virtualBlobs = {};
  int _nextMsgId = 9000;

  static const _demoUser = TelegramUser(
    id: 777001,
    firstName: 'Alex',
    lastName: 'Rivera',
    username: 'alex_rivera',
    phoneNumber: '+15552348910',
    isPremium: true,
    dcId: 2,
  );

  @override
  Stream<AuthState> get authStream => _authController.stream;

  @override
  AuthState get currentAuth => _auth;

  @override
  bool get isNativeTdlibLoaded => false;

  void _emit(AuthState next) {
    _auth = next;
    if (!_authController.isClosed) _authController.add(next);
  }

  @override
  Future<void> initialize(TelegramConfig config, {String? tdlibDir}) async {
    _emit(const AuthState(
      step: AuthStep.waitPhoneNumber,
      usingDemoGateway: true,
    ));
  }

  @override
  Future<void> submitPhoneNumber(String phoneNumber) async {
    _emit(_auth.copyWith(isBusy: true, clearError: true));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _emit(_auth.copyWith(
      step: AuthStep.waitCode,
      codeHint: 'Demo OTP: enter any 5 digits (e.g. 12345)',
      isBusy: false,
    ));
  }

  @override
  Future<void> requestQrCodeLogin() async {
    _emit(_auth.copyWith(
      step: AuthStep.waitQrConfirmation,
      qrLink: 'tg://login?token=tgramdrive_demo_qr_${DateTime.now().millisecondsSinceEpoch}',
      isBusy: false,
      clearError: true,
    ));
  }

  @override
  Future<void> submitVerificationCode(String code) async {
    _emit(_auth.copyWith(isBusy: true, clearError: true));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (code.trim() == '22222') {
      _emit(_auth.copyWith(
        step: AuthStep.waitPassword,
        passwordHint: 'Demo 2FA: enter any password',
        isBusy: false,
      ));
      return;
    }
    _emit(const AuthState(
      step: AuthStep.ready,
      user: _demoUser,
      usingDemoGateway: true,
    ));
  }

  @override
  Future<void> submitTwoFactorPassword(String password) async {
    _emit(_auth.copyWith(isBusy: true, clearError: true));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _emit(const AuthState(
      step: AuthStep.ready,
      user: _demoUser,
      usingDemoGateway: true,
    ));
  }

  @override
  Future<void> logOut() async {
    _emit(const AuthState(
      step: AuthStep.waitPhoneNumber,
      usingDemoGateway: true,
    ));
  }

  @override
  Future<void> resetLocalSession() async {
    await logOut();
  }

  @override
  Future<void> dispose() async {
    await _authController.close();
  }

  @override
  Future<List<SourceChannel>> fetchAvailableChannels() async {
    return const [
      SourceChannel(
        chatId: 777001,
        accessHash: 0,
        title: 'Saved Messages',
        sourceType: SourceType.savedMessages,
        canPost: true,
        canDelete: true,
        fileCountHint: 4,
      ),
      SourceChannel(
        chatId: -1001829301,
        accessHash: 1829301,
        title: 'Design Assets Vault',
        sourceType: SourceType.channel,
        canPost: true,
        canDelete: true,
        memberCount: 3,
        fileCountHint: 3,
      ),
      SourceChannel(
        chatId: -1002948102,
        accessHash: 2948102,
        title: 'Linux ISO Mirrors',
        sourceType: SourceType.channel,
        canPost: false,
        canDelete: false,
        memberCount: 84200,
        fileCountHint: 2,
      ),
      SourceChannel(
        chatId: -1003940123,
        accessHash: 3940123,
        title: 'Weekend Cycling Club',
        sourceType: SourceType.supergroup,
        canPost: false,
        canDelete: false,
        memberCount: 42,
        fileCountHint: 0,
      ),
      SourceChannel(
        chatId: 881002,
        accessHash: 881002,
        title: 'Jordan Lee',
        sourceType: SourceType.privateChat,
        canPost: true,
        canDelete: true,
        fileCountHint: 1,
      ),
      SourceChannel(
        chatId: 991003,
        accessHash: 991003,
        title: 'FileConverterBot',
        sourceType: SourceType.bot,
        canPost: true,
        canDelete: true,
        fileCountHint: 2,
      ),
    ];
  }

  @override
  Future<List<TelegramDiscoveredFile>> fetchChannelHistory({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
  }) async {
    if (fromMessageId != 0) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    if (chatId == 777001) {
      return [
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 101,
          name: 'Q4_Tax_Summary.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 18400000,
          createdAtMs: now - 3600000,
          telegramFileId: 'demo_101',
        ),
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 102,
          name: 'Server_Logs_Dec04.json',
          mimeType: 'application/json',
          sizeBytes: 8600,
          createdAtMs: now - 7200000,
          telegramFileId: 'demo_102',
        ),
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 103,
          name: 'Architecture_Notes.md',
          mimeType: 'text/markdown',
          sizeBytes: 4200,
          createdAtMs: now - 86400000,
          telegramFileId: 'demo_103',
        ),
      ];
    }
    if (chatId == -1001829301) {
      return [
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 201,
          name: 'Keynote_Demo_4K.mov',
          mimeType: 'video/quicktime',
          sizeBytes: 1860000000,
          createdAtMs: now - 1800000,
          telegramFileId: 'demo_201',
        ),
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 202,
          name: 'Alpine_BlueHour_4K.png',
          mimeType: 'image/png',
          sizeBytes: 14600000,
          createdAtMs: now - 172800000,
          telegramFileId: 'demo_202',
        ),
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 203,
          name: 'Podcast_Master_Ep19.flac',
          mimeType: 'audio/flac',
          sizeBytes: 118000000,
          createdAtMs: now - 259200000,
          telegramFileId: 'demo_203',
        ),
      ];
    }
    if (chatId == -1002948102) {
      return [
        TelegramDiscoveredFile(
          chatId: chatId,
          messageId: 301,
          name: 'Ubuntu_24.04_LTS.iso',
          mimeType: 'application/x-iso9660-image',
          sizeBytes: 4720000000,
          createdAtMs: now - 604800000,
          telegramFileId: 'demo_301',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<ChannelHistoryPage> fetchChannelHistoryPage({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
    String? searchFilterType,
  }) async {
    if (searchFilterType != null || fromMessageId != 0) {
      return const ChannelHistoryPage(files: [], rawCount: 0);
    }
    final files = await fetchChannelHistory(
      chatId: chatId,
      fromMessageId: fromMessageId,
      limit: limit,
    );
    return ChannelHistoryPage(
      files: files,
      rawCount: files.length,
      oldestRawMessageId: files.isEmpty ? null : files.last.messageId,
    );
  }

  @override
  Future<SavedIndexRemoteFile?> findSavedMessagesIndex({
    int? knownMessageId,
  }) async {
    return _remoteSavedIndex;
  }

  @override
  Future<int> upsertSavedMessagesIndex({
    required List<int> gzipBytes,
    int? existingMessageId,
  }) async {
    final msgId = existingMessageId ?? ++_nextMsgId;
    _remoteSavedIndex = SavedIndexRemoteFile(
      chatId: 777001,
      messageId: msgId,
      bytes: List<int>.from(gzipBytes),
    );
    return msgId;
  }

  @override
  Future<bool> checkMessageExists({
    required int chatId,
    required int messageId,
  }) async {
    if (chatId == 777001 && _remoteSavedIndex != null) {
      return _remoteSavedIndex!.messageId == messageId;
    }
    return true;
  }

  @override
  Future<TelegramDiscoveredFile> uploadDocument({
    required int chatId,
    required String localPath,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final bytes = await File(localPath).readAsBytes();
    final total = bytes.length;
    for (var sent = 0; sent < total; sent += max(1, total ~/ 4)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      onProgress?.call(min(sent, total), total);
    }
    onProgress?.call(total, total);
    final msgId = ++_nextMsgId;
    _virtualBlobs['$chatId:$msgId'] = bytes;
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: fileName,
      mimeType: 'application/octet-stream',
      sizeBytes: total,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      telegramFileId: 'demo_$msgId',
      caption: caption,
    );
  }

  @override
  Future<TelegramDiscoveredFile> uploadBytes({
    required int chatId,
    required Uint8List bytes,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    onProgress?.call(bytes.length, bytes.length);
    final msgId = ++_nextMsgId;
    _virtualBlobs['$chatId:$msgId'] = bytes;
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: msgId,
      name: fileName,
      mimeType: 'application/octet-stream',
      sizeBytes: bytes.length,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      telegramFileId: 'demo_$msgId',
      caption: caption,
    );
  }

  Uint8List _sampleBytesFor(int chatId, int messageId) {
    final stored = _virtualBlobs['$chatId:$messageId'];
    if (stored != null) return stored;
    if (messageId == 102) {
      return Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert({
        'service': 'tgramdrive-node',
        'timestamp': DateTime.now().toIso8601String(),
        'status': 'healthy',
        'dc': 2,
        'indexed_files': 1420,
      })));
    }
    if (messageId == 103) {
      return Uint8List.fromList(utf8.encode(
        '# TGramDrive Architecture\n\n'
        '- Zero custom backend servers\n'
        '- Direct MTProto via TDLib FFI\n'
        '- Local-first SQLite WAL + FTS5\n'
        '- Permission-gated Saved Messages sync (`tgramdrive_index.v1.db.gz`)\n',
      ));
    }
    return Uint8List.fromList(utf8.encode(
      'TGramDrive local preview placeholder for message $messageId in chat $chatId.',
    ));
  }

  @override
  Future<String> downloadToPath({
    required int chatId,
    required int messageId,
    required String destinationPath,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) async {
    final bytes = _sampleBytesFor(chatId, messageId);
    final dest = File(destinationPath);
    await dest.parent.create(recursive: true);
    await dest.writeAsBytes(bytes, flush: true);
    onProgress?.call(bytes.length, bytes.length);
    return dest.path;
  }

  @override
  Future<Uint8List> downloadBytes({
    required int chatId,
    required int messageId,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) async {
    final bytes = _sampleBytesFor(chatId, messageId);
    onProgress?.call(bytes.length, bytes.length);
    return bytes;
  }

  @override
  Future<Uint8List?> downloadThumbnailBytes({
    required int chatId,
    required int messageId,
  }) async =>
      null;

  @override
  Future<Uint8List?> downloadPreviewBytes({
    required int chatId,
    required int messageId,
  }) async =>
      null;

  @override
  Future<List<int>> readFileChunk({
    required int chatId,
    required int messageId,
    required int offset,
    required int count,
    String? telegramFileId,
  }) async {
    final bytes = _sampleBytesFor(chatId, messageId);
    if (offset >= bytes.length) return const [];
    final end = min(bytes.length, offset + count);
    return bytes.sublist(offset, end);
  }

  @override
  Future<void> editMessageCaption({
    required int chatId,
    required int messageId,
    required String caption,
  }) async {}

  @override
  Future<void> deleteMessages({
    required int chatId,
    required List<int> messageIds,
  }) async {
    for (final mid in messageIds) {
      _virtualBlobs.remove('$chatId:$mid');
    }
  }

  @override
  Future<TelegramSenderInfo?> getMessageSenderInfo({
    required int chatId,
    required int messageId,
  }) async {
    final fullName = '${_demoUser.firstName} ${_demoUser.lastName}'.trim();
    return TelegramSenderInfo(
      displayName: fullName,
      username: _demoUser.username,
      chatTitle: chatId == _demoUser.id ? 'Saved Messages' : 'Demo Channel',
    );
  }

  @override
  Future<Uint8List?> downloadMyProfilePhoto() async => null;
}
