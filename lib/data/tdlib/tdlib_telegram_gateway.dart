import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../core/config/telegram_config.dart';
import '../../core/utils/flood_wait.dart';
import '../models/auth_state.dart';
import '../models/source_channel.dart';
import 'tdlib_ffi.dart';
import 'tdlib_media_selector.dart';
import 'telegram_gateway.dart';

/// Production TDLib implementation over Dart FFI (`libtdjson`).
/// Runs `td_receive` in a dedicated background isolate so UI stays 60/120fps.
class TdlibTelegramGateway implements TelegramGateway {
  TdlibTelegramGateway(this._ffi);

  final TdlibFfi _ffi;

  final _authController = StreamController<AuthState>.broadcast();
  AuthState _authState = const AuthState(step: AuthStep.initializing);

  int? _clientId;
  Isolate? _receiveIsolate;
  ReceivePort? _receivePort;
  TelegramConfig? _config;
  String? _tdlibDir;
  String? _pendingPhoneNumber;

  int _extraCounter = 0;
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final Map<int, Completer<Map<String, dynamic>>> _pendingMessageSends = {};
  final Map<int, StreamController<Map<String, dynamic>>> _fileUpdateStreams = {};
  final Map<(int, int), int> _sessionFileIds = {};

  @override
  Stream<AuthState> get authStream => _authController.stream;

  @override
  AuthState get currentAuth => _authState;

  @override
  bool get isNativeTdlibLoaded => true;

  void _emitAuth(AuthState next) {
    _authState = next;
    if (!_authController.isClosed) {
      _authController.add(next);
    }
  }

  @override
  Future<void> initialize(TelegramConfig config, {String? tdlibDir}) async {
    _config = config;
    _tdlibDir = tdlibDir;
    if (_clientId != null) return;

    // Quiet TDLib internal stdout logging
    _ffi.execute(jsonEncode({
      '@type': 'setLogVerbosityLevel',
      'new_verbosity_level': 1,
    }));

    _clientId = _ffi.createClientId();
    _receivePort = ReceivePort();
    _receivePort!.listen(_handleIncomingRaw);

    _receiveIsolate = await Isolate.spawn(
      _tdlibReceiveLoop,
      _receivePort!.sendPort,
      debugName: 'tdlib_receive_loop',
    );

    // Trigger initial authorizationStateWaitTdlibParameters update
    await _send({'@type': 'getAuthorizationState'}).catchError((_) => <String, dynamic>{});
  }

  static void _tdlibReceiveLoop(SendPort mainPort) {
    final ffi = TdlibFfi.tryLoad();
    if (ffi == null) return;
    while (true) {
      final raw = ffi.receive(0.5);
      if (raw != null && raw.isNotEmpty) {
        mainPort.send(raw);
      }
    }
  }

  void _handleIncomingRaw(dynamic raw) {
    if (raw is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final extra = msg['@extra'] as String?;
    if (extra != null && _pending.containsKey(extra)) {
      final completer = _pending.remove(extra)!;
      if (msg['@type'] == 'error') {
        final code = (msg['code'] as num?)?.toInt() ?? 500;
        final text = msg['message'] as String? ?? 'TDLib error ($code)';
        final floodSecs = FloodWaitException.parseSeconds(text);
        if (floodSecs != null) {
          completer.completeError(FloodWaitException(floodSecs, text));
        } else {
          completer.completeError(Exception(text));
        }
      } else {
        completer.complete(msg);
      }
    }

    final type = msg['@type'] as String?;
    if (type == 'updateAuthorizationState') {
      _handleAuthorizationUpdate(
        msg['authorization_state'] as Map<String, dynamic>? ?? const {},
      );
    } else if (type == 'updateFile') {
      final file = msg['file'] as Map<String, dynamic>?;
      final fileId = (file?['id'] as num?)?.toInt();
      if (fileId != null && _fileUpdateStreams.containsKey(fileId)) {
        _fileUpdateStreams[fileId]!.add(file!);
      }
    } else if (type == 'updateMessageSendSucceeded') {
      final oldId = (msg['old_message_id'] as num?)?.toInt();
      final committed = msg['message'] as Map<String, dynamic>?;
      if (oldId != null &&
          committed != null &&
          _pendingMessageSends.containsKey(oldId)) {
        _pendingMessageSends.remove(oldId)!.complete(committed);
      }
    } else if (type == 'updateMessageSendFailed') {
      final oldId = (msg['old_message_id'] as num?)?.toInt();
      if (oldId != null && _pendingMessageSends.containsKey(oldId)) {
        final errText = msg['error_message'] as String? ?? 'Send failed';
        _pendingMessageSends.remove(oldId)!.completeError(Exception(errText));
      }
    }
  }

  Future<Map<String, dynamic>> _awaitCommittedMessage(
    Map<String, dynamic> sent,
  ) async {
    if (sent['sending_state'] == null) return sent;
    final tempId = (sent['id'] as num?)?.toInt();
    if (tempId == null) return sent;
    final c = Completer<Map<String, dynamic>>();
    _pendingMessageSends[tempId] = c;
    return c.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        _pendingMessageSends.remove(tempId);
        return sent;
      },
    );
  }

  Future<void> _handleAuthorizationUpdate(Map<String, dynamic> state) async {
    final stateType = state['@type'] as String?;
    switch (stateType) {
      case 'authorizationStateWaitTdlibParameters':
        final cfg = _config ?? TelegramConfig.defaults;
        final base = _tdlibDir ?? Directory.systemTemp.path;
        final dbDir = p.join(base, 'tdlib_db');
        final filesDir = p.join(base, 'tdlib_files');
        final flatParams = <String, dynamic>{
          '@type': 'setTdlibParameters',
          'use_test_dc': false,
          'database_directory': dbDir,
          'files_directory': filesDir,
          'database_encryption_key': '',
          'use_file_database': true,
          'use_chat_info_database': true,
          'use_message_database': true,
          'use_secret_chats': false,
          'api_id': cfg.apiId,
          'api_hash': cfg.apiHash,
          'system_language_code': 'en',
          'device_model': Platform.operatingSystem,
          'system_version': Platform.operatingSystemVersion,
          'application_version': '2.1.0',
        };
        try {
          await _send(flatParams);
        } catch (e) {
          // Support TDLib 1.8.0 (e.g., Homebrew macOS) which wraps parameters.
          // Do not treat "Unexpected setTdlibParameters" as a nested fallback.
          final msg = e.toString();
          if (!msg.contains('Unexpected setTdlibParameters')) {
            final needsNested = msg.contains('tdlibParameters') ||
                msg.contains('Field parameters') ||
                (msg.contains('parameters') && msg.contains('required'));
            if (needsNested) {
              await _send({
                '@type': 'setTdlibParameters',
                'parameters': {
                  '@type': 'tdlibParameters',
                  'use_test_dc': false,
                  'database_directory': dbDir,
                  'files_directory': filesDir,
                  'use_file_database': true,
                  'use_chat_info_database': true,
                  'use_message_database': true,
                  'use_secret_chats': false,
                  'api_id': cfg.apiId,
                  'api_hash': cfg.apiHash,
                  'system_language_code': 'en',
                  'device_model': Platform.operatingSystem,
                  'system_version': Platform.operatingSystemVersion,
                  'application_version': '2.1.0',
                  'enable_storage_optimizer': true,
                  'ignore_file_names': false,
                },
              });
            } else {
              _emitAuth(_authState.copyWith(
                step: AuthStep.error,
                errorMessage: e.toString(),
                isBusy: false,
              ));
            }
          }
        }
      case 'authorizationStateWaitEncryptionKey':
        await _send({
          '@type': 'checkDatabaseEncryptionKey',
          'encryption_key': '',
        });
      case 'authorizationStateWaitPhoneNumber':
        _emitAuth(_authState.copyWith(
          step: AuthStep.waitPhoneNumber,
          isBusy: false,
          clearError: true,
        ));
        final pending = _pendingPhoneNumber;
        if (pending != null && pending.isNotEmpty) {
          _pendingPhoneNumber = null;
          await submitPhoneNumber(pending);
        }
      case 'authorizationStateWaitCode':
        final codeInfo = state['code_info'] as Map<String, dynamic>?;
        final typeInfo = codeInfo?['type'] as Map<String, dynamic>?;
        _emitAuth(_authState.copyWith(
          step: AuthStep.waitCode,
          codeHint: typeInfo?['@type'] as String?,
          isBusy: false,
          clearError: true,
        ));
      case 'authorizationStateWaitOtherDeviceConfirmation':
        _emitAuth(_authState.copyWith(
          step: AuthStep.waitQrConfirmation,
          qrLink: state['link'] as String?,
          isBusy: false,
          clearError: true,
        ));
      case 'authorizationStateWaitPassword':
        _emitAuth(_authState.copyWith(
          step: AuthStep.waitPassword,
          passwordHint: state['password_hint'] as String?,
          isBusy: false,
          clearError: true,
        ));
      case 'authorizationStateReady':
        final me = await _send({'@type': 'getMe'});
        final usernamesObj = me['usernames'] as Map<String, dynamic>?;
        final activeUsernames =
            usernamesObj?['active_usernames'] as List<dynamic>?;
        final username = me['username'] as String? ??
            (activeUsernames != null && activeUsernames.isNotEmpty
                ? activeUsernames.first as String?
                : null);
        final user = TelegramUser(
          id: (me['id'] as num).toInt(),
          firstName: me['first_name'] as String? ?? 'Telegram',
          lastName: me['last_name'] as String? ?? '',
          username: username,
          phoneNumber: me['phone_number'] as String? ?? '',
          isPremium: me['is_premium'] as bool? ?? false,
          dcId: 2,
        );
        _emitAuth(AuthState(
          step: AuthStep.ready,
          user: user,
          isBusy: false,
        ));
      case 'authorizationStateClosed':
        _pending.clear();
        _sessionFileIds.clear();
        _clientId = _ffi.createClientId();
        _emitAuth(const AuthState(step: AuthStep.initializing));
        unawaited(
          _send({'@type': 'getAuthorizationState'})
              .catchError((_) => <String, dynamic>{}),
        );
    }
  }

  Future<Map<String, dynamic>> _send(
    Map<String, dynamic> request, {
    Duration timeout = const Duration(seconds: 30),
  }) {
    final cid = _clientId;
    if (cid == null) {
      return Future.error(StateError('TDLib client is not initialized.'));
    }
    final extra = 'req_${++_extraCounter}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[extra] = completer;
    request['@extra'] = extra;
    _ffi.send(cid, jsonEncode(request));
    return completer.future.timeout(timeout, onTimeout: () {
      _pending.remove(extra);
      throw TimeoutException('TDLib request ${request['@type']} timed out.');
    });
  }

  @override
  Future<void> submitPhoneNumber(String phoneNumber) async {
    final trimmed = phoneNumber.trim();
    if (_authState.step == AuthStep.waitQrConfirmation) {
      _pendingPhoneNumber = trimmed;
      _emitAuth(_authState.copyWith(isBusy: true, clearError: true));
      await _send({'@type': 'logOut'}).catchError((_) => <String, dynamic>{});
      return;
    }
    _emitAuth(_authState.copyWith(isBusy: true, clearError: true));
    try {
      await _send({
        '@type': 'setAuthenticationPhoneNumber',
        'phone_number': trimmed,
        'settings': {
          '@type': 'phoneNumberAuthenticationSettings',
          'allow_flash_call': false,
          'allow_missed_call': false,
          'is_current_phone_number': false,
          'allow_sms_retriever_api': false,
        },
      });
    } catch (e) {
      _emitAuth(_authState.copyWith(isBusy: false, errorMessage: e.toString()));
    }
  }

  @override
  Future<void> requestQrCodeLogin() async {
    _emitAuth(_authState.copyWith(isBusy: true, clearError: true));
    try {
      await _send({
        '@type': 'requestQrCodeAuthentication',
        'other_user_ids': <int>[],
      });
    } catch (e) {
      _emitAuth(_authState.copyWith(isBusy: false, errorMessage: e.toString()));
    }
  }

  @override
  Future<void> submitVerificationCode(String code) async {
    _emitAuth(_authState.copyWith(isBusy: true, clearError: true));
    try {
      await _send({
        '@type': 'checkAuthenticationCode',
        'code': code.trim(),
      });
    } catch (e) {
      _emitAuth(_authState.copyWith(isBusy: false, errorMessage: e.toString()));
    }
  }

  @override
  Future<void> submitTwoFactorPassword(String password) async {
    _emitAuth(_authState.copyWith(isBusy: true, clearError: true));
    try {
      await _send({
        '@type': 'checkAuthenticationPassword',
        'password': password,
      });
    } catch (e) {
      _emitAuth(_authState.copyWith(isBusy: false, errorMessage: e.toString()));
    }
  }

  @override
  Future<void> logOut() async {
    _sessionFileIds.clear();
    await _send({'@type': 'logOut'}).catchError((_) => <String, dynamic>{});
  }

  @override
  Future<void> resetLocalSession() async {
    _sessionFileIds.clear();
  }

  @override
  Future<void> dispose() async {
    _sessionFileIds.clear();
    if (_clientId != null) {
      await _send({'@type': 'close'}).catchError((_) => <String, dynamic>{});
    }
    _receiveIsolate?.kill(priority: Isolate.immediate);
    _receivePort?.close();
    await _authController.close();
  }

  @override
  Future<List<SourceChannel>> fetchAvailableChannels() async {
    final myId = _authState.user?.id;
    try {
      await _send({'@type': 'loadChats', 'limit': 100});
    } catch (_) {
      // loadChats throws 404 when all chats are already loaded
    }
    final chatsRes = await _send({
      '@type': 'getChats',
      'limit': 200,
    });
    final chatIds = (chatsRes['chat_ids'] as List<dynamic>? ?? const [])
        .map((e) => (e as num).toInt())
        .toList();

    final sources = <SourceChannel>[];
    for (final chatId in chatIds) {
      final chat = await _send({'@type': 'getChat', 'chat_id': chatId});
      final typeObj = chat['type'] as Map<String, dynamic>? ?? const {};
      final chatType = typeObj['@type'] as String?;

      if (chatId == myId) {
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
        final sgId = (typeObj['supergroup_id'] as num).toInt();
        final isChannel = (typeObj['is_channel'] as bool?) ?? false;
        final sg = await _send({
          '@type': 'getSupergroup',
          'supergroup_id': sgId,
        });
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
        final perms = chat['permissions'] as Map<String, dynamic>? ?? const {};
        final canPost = (perms['can_send_documents'] as bool?) ??
            (perms['can_send_messages'] as bool?) ??
            true;
        sources.add(SourceChannel(
          chatId: chatId,
          accessHash: 0,
          title: chat['title'] as String? ?? 'Group $chatId',
          sourceType: SourceType.supergroup,
          canPost: canPost,
          canDelete: true,
        ));
      }
    }

    // Ensure Saved Messages is always offered even if not yet in recent chats
    if (myId != null && !sources.any((s) => s.chatId == myId)) {
      final savedChat = await _send({
        '@type': 'createPrivateChat',
        'user_id': myId,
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
    }

    return sources;
  }

  @override
  Future<List<TelegramDiscoveredFile>> fetchChannelHistory({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
  }) async {
    final page = await fetchChannelHistoryPage(
      chatId: chatId,
      fromMessageId: fromMessageId,
      limit: limit,
    );
    return page.files;
  }

  @override
  Future<ChannelHistoryPage> fetchChannelHistoryPage({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
    String? searchFilterType,
  }) async {
    final res = searchFilterType == null
        ? await _send({
            '@type': 'getChatHistory',
            'chat_id': chatId,
            'from_message_id': fromMessageId,
            'offset': 0,
            'limit': limit,
            'only_local': false,
          })
        : await _send({
            '@type': 'searchChatMessages',
            'chat_id': chatId,
            'query': '',
            'from_message_id': fromMessageId,
            'offset': 0,
            'limit': limit,
            'filter': {'@type': searchFilterType},
          });

    final messages = (res['messages'] as List<dynamic>? ?? const []);
    final out = <TelegramDiscoveredFile>[];
    int? oldestId;
    for (final raw in messages) {
      final m = raw as Map<String, dynamic>;
      final mid = (m['id'] as num?)?.toInt();
      if (mid != null && (oldestId == null || mid < oldestId)) {
        oldestId = mid;
      }
      final parsed = _extractFileFromMessage(chatId, m);
      if (parsed != null) {
        final sessionId = int.tryParse(parsed.telegramFileId ?? '');
        if (sessionId != null && sessionId > 0) {
          _sessionFileIds[(chatId, parsed.messageId)] = sessionId;
        }
        out.add(parsed);
      }
    }
    return ChannelHistoryPage(
      files: out,
      rawCount: messages.length,
      oldestRawMessageId: oldestId,
    );
  }

  TelegramDiscoveredFile? _extractFileFromMessage(
    int chatId,
    Map<String, dynamic> msg,
  ) {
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
        sizeBytes: (file['size'] as num?)?.toInt() ?? 0,
        createdAtMs: dateSec * 1000,
        telegramFileId: '${file['id']}',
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
        sizeBytes: (file['size'] as num?)?.toInt() ?? 0,
        createdAtMs: dateSec * 1000,
        telegramFileId: '${file['id']}',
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
        sizeBytes: (file['size'] as num?)?.toInt() ?? 0,
        createdAtMs: dateSec * 1000,
        telegramFileId: '${file['id']}',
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
        sizeBytes: (file['size'] as num?)?.toInt() ?? 0,
        createdAtMs: dateSec * 1000,
        telegramFileId: '${file['id']}',
        caption: caption,
      );
    }

    if (cType == 'messagePhoto') {
      final photo = content['photo'] as Map<String, dynamic>;
      final sizes = (photo['sizes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (sizes.isEmpty) return null;
      Map<String, dynamic> largest = sizes.last;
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
        sizeBytes: (file['size'] as num?)?.toInt() ?? 0,
        createdAtMs: dateSec * 1000,
        telegramFileId: '${file['id']}',
        caption: caption,
      );
    }

    return null;
  }

  Future<int> _savedMessagesChatId() async {
    final uid = _authState.user?.id;
    if (uid == null) throw StateError('Not signed in.');
    final chat = await _send({
      '@type': 'createPrivateChat',
      'user_id': uid,
      'force': false,
    });
    return (chat['id'] as num).toInt();
  }

  bool _isSavedIndexDoc(Map<String, dynamic>? msg) {
    if (msg == null || msg['@type'] == 'error') return false;
    final content = msg['content'] as Map<String, dynamic>?;
    return content?['@type'] == 'messageDocument' &&
        content?['document']?['file_name'] == 'tgramdrive_index.v1.db.gz';
  }

  @override
  Future<SavedIndexRemoteFile?> findSavedMessagesIndex({
    int? knownMessageId,
  }) async {
    final chatId = await _savedMessagesChatId();
    Map<String, dynamic>? targetMsg;

    if (knownMessageId != null) {
      try {
        final msg = await _send({
          '@type': 'getMessage',
          'chat_id': chatId,
          'message_id': knownMessageId,
        });
        if (_isSavedIndexDoc(msg)) targetMsg = msg;
      } catch (_) {
        targetMsg = null;
      }
    }

    if (targetMsg == null) {
      try {
        final history = await _send({
          '@type': 'getChatHistory',
          'chat_id': chatId,
          'from_message_id': 0,
          'offset': 0,
          'limit': 50,
          'only_local': false,
        });
        for (final raw in (history['messages'] as List<dynamic>? ?? const [])) {
          final m = raw as Map<String, dynamic>;
          if (_isSavedIndexDoc(m)) {
            targetMsg = m;
            break;
          }
        }
      } catch (_) {}
    }

    if (targetMsg == null) {
      for (final q in const ['tgramdrive_index', '']) {
        try {
          final search = await _send({
            '@type': 'searchChatMessages',
            'chat_id': chatId,
            'query': q,
            'from_message_id': 0,
            'offset': 0,
            'limit': 30,
            'filter': {'@type': 'searchMessagesFilterDocument'},
          });
          for (final raw in (search['messages'] as List<dynamic>? ?? const [])) {
            final m = raw as Map<String, dynamic>;
            if (_isSavedIndexDoc(m)) {
              targetMsg = m;
              break;
            }
          }
          if (targetMsg != null) break;
        } catch (_) {}
      }
    }

    if (targetMsg == null) return null;
    final fileId =
        (targetMsg['content']?['document']?['document']?['id'] as num?)
            ?.toInt();
    if (fileId == null) return null;

    final fileObj = await _send({
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': 32,
      'offset': 0,
      'limit': 0,
      'synchronous': true,
    });
    final localPath = fileObj['local']?['path'] as String?;
    if (localPath == null || localPath.isEmpty) return null;
    final bytes = await File(localPath).readAsBytes();
    return SavedIndexRemoteFile(
      chatId: chatId,
      messageId: (targetMsg['id'] as num).toInt(),
      bytes: bytes,
    );
  }

  @override
  Future<int> upsertSavedMessagesIndex({
    required List<int> gzipBytes,
    int? existingMessageId,
  }) async {
    final chatId = await _savedMessagesChatId();
    final tempFile = File(p.join(
      _tdlibDir ?? Directory.systemTemp.path,
      'tgramdrive_index.v1.db.gz',
    ));
    await tempFile.writeAsBytes(gzipBytes, flush: true);

    final content = {
      '@type': 'inputMessageDocument',
      'document': {
        '@type': 'inputFileLocal',
        'path': tempFile.path,
      },
      'disable_content_type_detection': true,
      'caption': {
        '@type': 'formattedText',
        'text': '#tgramdrive_index v1 (do not delete to keep cross-device folder sync)',
      },
    };

    if (existingMessageId != null) {
      try {
        final edited = await _send({
          '@type': 'editMessageMedia',
          'chat_id': chatId,
          'message_id': existingMessageId,
          'input_message_content': content,
        });
        final committed = await _awaitCommittedMessage(edited);
        return (committed['id'] as num).toInt();
      } catch (_) {
        // Fall through to sending a fresh index message if old one was deleted
      }
    }

    final sent = await _send({
      '@type': 'sendMessage',
      'chat_id': chatId,
      'options': {
        '@type': 'messageSendOptions',
        'disable_notification': true,
      },
      'input_message_content': content,
    });
    final committed = await _awaitCommittedMessage(sent);
    return (committed['id'] as num).toInt();
  }

  @override
  Future<bool> checkMessageExists({
    required int chatId,
    required int messageId,
  }) async {
    try {
      await _send({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<TelegramDiscoveredFile> uploadDocument({
    required int chatId,
    required String localPath,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final totalBytes = await File(localPath).length();
    final sent = await _send({
      '@type': 'sendMessage',
      'chat_id': chatId,
      'options': {
        '@type': 'messageSendOptions',
        'disable_notification': true,
      },
      'input_message_content': {
        '@type': 'inputMessageDocument',
        'document': {
          '@type': 'inputFileLocal',
          'path': localPath,
        },
        'disable_content_type_detection': true,
        'caption': {
          '@type': 'formattedText',
          'text': caption ?? fileName,
        },
      },
    });
    final committed = await _awaitCommittedMessage(sent);
    onProgress?.call(totalBytes, totalBytes);
    final doc = committed['content']?['document'] as Map<String, dynamic>?;
    final fileObj = doc?['document'] as Map<String, dynamic>?;
    final committedMsgId = (committed['id'] as num).toInt();
    final uploadedFileId = (fileObj?['id'] as num?)?.toInt();
    if (uploadedFileId != null && uploadedFileId > 0) {
      _sessionFileIds[(chatId, committedMsgId)] = uploadedFileId;
    }
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: committedMsgId,
      name: fileName,
      mimeType: doc?['mime_type'] as String? ?? 'application/octet-stream',
      sizeBytes: totalBytes,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      telegramFileId: fileObj?['id']?.toString(),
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
    final tempDir = Directory(_tdlibDir ?? Directory.systemTemp.path);
    if (!await tempDir.exists()) {
      await tempDir.create(recursive: true);
    }
    final tmp = File(p.join(
      tempDir.path,
      'upload_${DateTime.now().millisecondsSinceEpoch}_$fileName',
    ));
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      return await uploadDocument(
        chatId: chatId,
        localPath: tmp.path,
        fileName: fileName,
        caption: caption,
        onProgress: onProgress,
      );
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  int? _extractPrimaryFileIdFromMessage(Map<String, dynamic> msg) {
    final content = msg['content'] as Map<String, dynamic>? ?? const {};
    final direct = content['document']?['document']?['id'] ??
        content['video']?['video']?['id'] ??
        content['audio']?['audio']?['id'] ??
        content['animation']?['animation']?['id'] ??
        content['voice_note']?['voice']?['id'] ??
        content['video_note']?['video']?['id'];
    if (direct is num && direct > 0) {
      return direct.toInt();
    }
    final sizes = (content['photo']?['sizes'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    if (sizes.isEmpty) return null;
    Map<String, dynamic> largest = sizes.last;
    var maxPixels = -1;
    for (final s in sizes) {
      final pixels = ((s['width'] as num?)?.toInt() ?? 0) *
          ((s['height'] as num?)?.toInt() ?? 0);
      if (pixels >= maxPixels) {
        maxPixels = pixels;
        largest = s;
      }
    }
    final photoId = largest['photo']?['id'];
    if (photoId is num && photoId > 0) {
      return photoId.toInt();
    }
    return null;
  }

  bool _isStaleFileIdError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('invalid file identifier') ||
        lower.contains('file not found') ||
        lower.contains('file_id');
  }

  bool _isChatNotFoundError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('chat not found') ||
        lower.contains('chat_id_invalid') ||
        lower.contains('chat info not found');
  }

  bool _isMissingMessageError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('message_id_invalid') ||
        lower.contains('message not found');
  }

  Future<void> _ensureChatLoaded(int chatId) async {
    try {
      if (chatId <= -1000000000000) {
        final sgId = (-chatId) - 1000000000000;
        if (sgId > 0) {
          await _send({
            '@type': 'createSupergroupChat',
            'supergroup_id': sgId,
            'force': false,
          }).catchError((_) => <String, dynamic>{});
        }
      } else if (chatId < 0) {
        final bgId = -chatId;
        await _send({
          '@type': 'createBasicGroupChat',
          'basic_group_id': bgId,
          'force': false,
        }).catchError((_) => <String, dynamic>{});
      } else if (chatId > 0) {
        await _send({
          '@type': 'createPrivateChat',
          'user_id': chatId,
          'force': false,
        }).catchError((_) => <String, dynamic>{});
      }
      await _send({'@type': 'getChat', 'chat_id': chatId})
          .catchError((_) => <String, dynamic>{});
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _getMessageSafely(
    int chatId,
    int messageId,
  ) async {
    try {
      return await _send({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
    } catch (e) {
      if (!_isChatNotFoundError(e)) rethrow;
    }

    await _ensureChatLoaded(chatId);
    try {
      return await _send({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
    } catch (e) {
      if (!_isChatNotFoundError(e)) rethrow;
    }

    // Last resort: load chat list pages in case this chat has not been fetched yet.
    for (var i = 0; i < 3; i++) {
      try {
        await _send({'@type': 'loadChats', 'limit': 200});
      } catch (_) {
        break;
      }
    }
    await _ensureChatLoaded(chatId);
    return await _send({
      '@type': 'getMessage',
      'chat_id': chatId,
      'message_id': messageId,
    });
  }

  Future<int> _resolveTdFileId(
    int chatId,
    int messageId,
    String? knownFileId, {
    bool forceRefresh = false,
  }) async {
    // Only reuse file_ids learned in this active TDLib session; SQLite-synced
    // telegram_file_id integers are specific to the indexing device's td.binlog.
    final key = (chatId, messageId);
    if (!forceRefresh) {
      final cached = _sessionFileIds[key];
      if (cached != null && cached > 0) return cached;
    } else {
      _sessionFileIds.remove(key);
    }

    try {
      final msg = await _getMessageSafely(chatId, messageId);
      final id = _extractPrimaryFileIdFromMessage(msg);
      if (id != null && id > 0) {
        _sessionFileIds[key] = id;
        return id;
      }
    } catch (e) {
      if (_isMissingMessageError(e)) {
        throw MissingTelegramMessageException(chatId, messageId);
      }
      rethrow;
    }
    throw MissingTelegramMessageException(chatId, messageId);
  }

  Future<String> _downloadResolvedFileToPath({
    required int fileId,
    required String destinationPath,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) async {
    final controller = StreamController<Map<String, dynamic>>.broadcast();
    _fileUpdateStreams[fileId] = controller;
    final sub = controller.stream.listen((f) {
      final local = f['local'] as Map<String, dynamic>? ?? const {};
      final downloaded = (local['downloaded_size'] as num?)?.toInt() ?? 0;
      final total = (f['size'] as num?)?.toInt() ?? 0;
      onProgress?.call(downloaded, total);
    });

    try {
      final res = await _send(
        {
          '@type': 'downloadFile',
          'file_id': fileId,
          'priority': 32,
          'offset': 0,
          'limit': 0,
          'synchronous': true,
        },
        timeout: const Duration(minutes: 15),
      );
      final tdPath = res['local']?['path'] as String?;
      if (tdPath == null || tdPath.isEmpty) {
        throw StateError('TDLib download produced an empty path.');
      }
      final dest = File(destinationPath);
      await dest.parent.create(recursive: true);
      await File(tdPath).copy(dest.path);
      return dest.path;
    } finally {
      await sub.cancel();
      _fileUpdateStreams.remove(fileId);
      await controller.close();
    }
  }

  @override
  Future<String> downloadToPath({
    required int chatId,
    required int messageId,
    required String destinationPath,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) async {
    final fileId = await _resolveTdFileId(chatId, messageId, telegramFileId);
    try {
      return await _downloadResolvedFileToPath(
        fileId: fileId,
        destinationPath: destinationPath,
        onProgress: onProgress,
      );
    } catch (e) {
      if (!_isStaleFileIdError(e)) rethrow;
      final freshId = await _resolveTdFileId(
        chatId,
        messageId,
        null,
        forceRefresh: true,
      );
      return await _downloadResolvedFileToPath(
        fileId: freshId,
        destinationPath: destinationPath,
        onProgress: onProgress,
      );
    }
  }

  @override
  Future<Uint8List> downloadBytes({
    required int chatId,
    required int messageId,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) async {
    final tmpPath = p.join(
      _tdlibDir ?? Directory.systemTemp.path,
      'dl_${chatId}_${messageId}_${DateTime.now().millisecondsSinceEpoch}',
    );
    try {
      await downloadToPath(
        chatId: chatId,
        messageId: messageId,
        destinationPath: tmpPath,
        telegramFileId: telegramFileId,
        onProgress: onProgress,
      );
      return await File(tmpPath).readAsBytes();
    } finally {
      final f = File(tmpPath);
      if (await f.exists()) await f.delete();
    }
  }

  @override
  Future<Uint8List?> downloadThumbnailBytes({
    required int chatId,
    required int messageId,
  }) =>
      _downloadMediaVariant(
        chatId: chatId,
        messageId: messageId,
        variant: TdlibMediaVariant.thumbnail,
      );

  @override
  Future<Uint8List?> downloadPreviewBytes({
    required int chatId,
    required int messageId,
  }) =>
      _downloadMediaVariant(
        chatId: chatId,
        messageId: messageId,
        variant: TdlibMediaVariant.preview,
      );

  Future<Uint8List?> _downloadMediaVariant({
    required int chatId,
    required int messageId,
    required TdlibMediaVariant variant,
  }) async {
    try {
      final msg = await _getMessageSafely(chatId, messageId);
      final selected = selectTdlibMediaPreview(msg, variant: variant);

      if (selected.fileId != null) {
        try {
          final fileObj = await _send({
            '@type': 'downloadFile',
            'file_id': selected.fileId,
            'priority': variant == TdlibMediaVariant.preview ? 24 : 16,
            'offset': 0,
            'limit': 0,
            'synchronous': true,
          });
          final localPath = fileObj['local']?['path'] as String?;
          if (localPath != null && localPath.isNotEmpty) {
            final bytes = await File(localPath).readAsBytes();
            if (bytes.isNotEmpty) return bytes;
          }
        } catch (_) {}
      }

      final miniB64 = selected.minithumbnailBase64;
      if (miniB64 != null && miniB64.isNotEmpty) {
        return base64Decode(miniB64);
      }
    } catch (_) {}
    return null;
  }

  Future<List<int>> _readChunkForFileId({
    required int fileId,
    required int offset,
    required int count,
  }) async {
    // Align to 4KB boundary for optimal Telegram DC chunk fetching
    const block = 4096;
    final alignedOffset = (offset ~/ block) * block;
    final delta = offset - alignedOffset;
    final alignedCount = min(1024 * 1024, ((delta + count + block - 1) ~/ block) * block);

    await _send({
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': 32,
      'offset': alignedOffset,
      'limit': alignedCount,
      'synchronous': true,
    });

    final part = await _send({
      '@type': 'readFilePart',
      'file_id': fileId,
      'offset': offset,
      'count': count,
    });
    final b64 = part['data'] as String? ?? '';
    return base64Decode(b64);
  }

  @override
  Future<List<int>> readFileChunk({
    required int chatId,
    required int messageId,
    required int offset,
    required int count,
    String? telegramFileId,
  }) async {
    final fileId = await _resolveTdFileId(chatId, messageId, telegramFileId);
    try {
      return await _readChunkForFileId(
        fileId: fileId,
        offset: offset,
        count: count,
      );
    } catch (e) {
      if (!_isStaleFileIdError(e)) rethrow;
      final freshId = await _resolveTdFileId(
        chatId,
        messageId,
        null,
        forceRefresh: true,
      );
      return await _readChunkForFileId(
        fileId: freshId,
        offset: offset,
        count: count,
      );
    }
  }

  @override
  Future<void> editMessageCaption({
    required int chatId,
    required int messageId,
    required String caption,
  }) async {
    await _send({
      '@type': 'editMessageCaption',
      'chat_id': chatId,
      'message_id': messageId,
      'caption': {
        '@type': 'formattedText',
        'text': caption,
      },
    });
  }

  @override
  Future<void> deleteMessages({
    required int chatId,
    required List<int> messageIds,
  }) async {
    if (messageIds.isEmpty) return;
    await _send({
      '@type': 'deleteMessages',
      'chat_id': chatId,
      'message_ids': messageIds,
      'revoke': true,
    });
  }
}
