import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import '../../core/config/telegram_config.dart';
import '../../core/utils/flood_wait.dart';
import '../models/auth_state.dart';
import '../models/source_channel.dart';
import 'tdlib_media_selector.dart';
import 'telegram_gateway.dart';

@JS('TGramWebBridge')
external _TGramWebBridgeJs get _webBridge;

@JS()
extension type _TGramWebBridgeJs._(JSObject _) implements JSObject {
  external int createTdClient(JSFunction onUpdateJson);
  external JSPromise<JSString> sendTdRequest(int clientId, String requestJson);
  external JSPromise<JSString> uploadBlobDocument(
    int clientId,
    int chatId,
    String fileName,
    String caption,
    JSUint8Array uint8Bytes,
  );
  external JSPromise<JSNumber> upsertIndexBlob(
    int clientId,
    int chatId,
    int existingMessageId,
    JSUint8Array uint8Bytes,
  );
  external JSPromise<JSUint8Array> downloadFileBytes(int clientId, int fileId);
  external JSPromise<JSUint8Array> readChunkBytes(
    int clientId,
    int chatId,
    int messageId,
    String knownFileId,
    int offset,
    int count,
  );
  external JSPromise<JSBoolean> syncTdDatabase(int clientId);
  external JSPromise<JSAny?> destroyTdClient(int clientId);
  external JSPromise<JSAny?> resetTdDatabase();
}

/// Web TDLib WASM gateway using `tdweb.js` over `dart:js_interop`.
class TdwebTelegramGateway implements TelegramGateway {
  final _authController = StreamController<AuthState>.broadcast();
  AuthState _authState = const AuthState(step: AuthStep.initializing);

  int? _clientId;
  TelegramConfig? _config;
  String? _pendingPhoneNumber;
  bool _isLoggingOut = false;
  bool _isDisposed = false;
  bool _handlingReady = false;
  bool _tdlibParametersApplied = false;
  bool _didRecoverCorruptDb = false;
  Timer? _initWatchdog;
  Future<void> _authQueue = Future<void>.value();
  final Map<int, StreamController<Map<String, dynamic>>> _fileUpdateStreams = {};
  final Map<(int, int), int> _sessionFileIds = {};

  @override
  Stream<AuthState> get authStream => _authController.stream;

  @override
  AuthState get currentAuth => _authState;

  @override
  bool get isNativeTdlibLoaded => true;

  int? get clientId => _clientId;

  void _emitAuth(AuthState next) {
    if (next.step != AuthStep.initializing) {
      _initWatchdog?.cancel();
      _initWatchdog = null;
    }
    _authState = next;
    if (!_authController.isClosed) {
      _authController.add(next);
    }
  }

  void _armInitWatchdog() {
    _initWatchdog?.cancel();
    _initWatchdog = Timer(const Duration(seconds: 30), () {
      if (_isDisposed || _authState.step != AuthStep.initializing) return;
      _emitAuth(_authState.copyWith(
        step: AuthStep.error,
        errorMessage:
            'TDLib Web initialization timed out. Tap Retry Connection to try again.',
        isBusy: false,
      ));
    });
  }

  Future<void> _flushDatabase({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final cid = _clientId;
    if (cid == null || _isDisposed) return;
    try {
      await _webBridge.syncTdDatabase(cid).toDart.timeout(timeout);
    } catch (_) {}
  }

  @override
  Future<void> initialize(TelegramConfig config, {String? tdlibDir}) async {
    _config = config;
    _isDisposed = false;
    if (_clientId != null) return;

    try {
      _tdlibParametersApplied = false;
      _armInitWatchdog();
      _clientId = _webBridge.createTdClient(
        ((JSString raw) => _handleIncomingRaw(raw.toDart)).toJS,
      );

      // Kick the tdweb event loop. Authorization is applied from
      // `updateAuthorizationState` only — handling getAuthorizationState here
      // races the first update and double-sends setTdlibParameters.
      await _send({'@type': 'getAuthorizationState'})
          .catchError((_) => <String, dynamic>{});
    } catch (e) {
      _emitAuth(_authState.copyWith(
        step: AuthStep.error,
        errorMessage: 'TDLib Web init failed: $e',
        isBusy: false,
      ));
      rethrow;
    }
  }

  void _handleIncomingRaw(String raw) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = msg['@type'] as String?;
    if (type == 'updateAuthorizationState') {
      final authStateObj =
          msg['authorization_state'] as Map<String, dynamic>? ?? const {};
      _authQueue = _authQueue.then((_) async {
        if (_isDisposed) return;
        await _handleAuthorizationUpdate(authStateObj);
      }).catchError((_) {});
    } else if (type == 'updateFile') {
      final file = msg['file'] as Map<String, dynamic>?;
      final fileId = (file?['id'] as num?)?.toInt();
      if (fileId != null && _fileUpdateStreams.containsKey(fileId)) {
        _fileUpdateStreams[fileId]!.add(file!);
      }
    } else if (type == 'updateFatalError') {
      final rawErr = msg['error'];
      final errMsg = (rawErr == null || rawErr.toString().trim().isEmpty || rawErr is Map)
          ? 'TDLib Web fatal error'
          : rawErr.toString();
      if (!_didRecoverCorruptDb &&
          (_authState.step == AuthStep.initializing ||
              _isCorruptTdDatabaseError(errMsg))) {
        unawaited(_recoverFromCorruptDatabase());
      } else {
        _emitAuth(_authState.copyWith(
          step: AuthStep.error,
          errorMessage: errMsg,
          isBusy: false,
        ));
      }
    }
  }

  bool _isCorruptTdDatabaseError(String msg) {
    final lower = msg.toLowerCase();
    return lower.contains('binlog') ||
        lower.contains('crc mismatch') ||
        lower.contains('td.binlog') ||
        lower.contains('database is malformed') ||
        lower.contains('memory access out of bounds') ||
        lower.contains('out of bounds') ||
        lower.contains('unreachable');
  }

  Future<void> _recoverFromCorruptDatabase() async {
    if (_didRecoverCorruptDb || _isDisposed) return;
    _didRecoverCorruptDb = true;
    _initWatchdog?.cancel();
    _initWatchdog = null;
    _handlingReady = false;
    _tdlibParametersApplied = false;
    _clientId = null;
    _emitAuth(const AuthState(step: AuthStep.initializing));
    await _webBridge.resetTdDatabase().toDart.catchError((_) => null);
    if (_isDisposed) return;
    _armInitWatchdog();
    _clientId = _webBridge.createTdClient(
      ((JSString raw) => _handleIncomingRaw(raw.toDart)).toJS,
    );
    await _send({'@type': 'getAuthorizationState'})
        .catchError((_) => <String, dynamic>{});
  }

  Future<void> _handleAuthorizationUpdate(Map<String, dynamic> state) async {
    final stateType = state['@type'] as String?;
    try {
      switch (stateType) {
        case 'authorizationStateWaitTdlibParameters':
          _handlingReady = false;
          await _applyTdlibParameters();
        case 'authorizationStateWaitEncryptionKey':
          await _send({
            '@type': 'checkDatabaseEncryptionKey',
            'encryption_key': '',
          });
        case 'authorizationStateWaitPhoneNumber':
          _handlingReady = false;
          unawaited(_flushDatabase());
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
          _handlingReady = false;
          unawaited(_flushDatabase());
          final codeInfo = state['code_info'] as Map<String, dynamic>?;
          final typeInfo = codeInfo?['type'] as Map<String, dynamic>?;
          _emitAuth(_authState.copyWith(
            step: AuthStep.waitCode,
            codeHint: typeInfo?['@type'] as String?,
            isBusy: false,
            clearError: true,
          ));
        case 'authorizationStateWaitOtherDeviceConfirmation':
          _handlingReady = false;
          _emitAuth(_authState.copyWith(
            step: AuthStep.waitQrConfirmation,
            qrLink: state['link'] as String?,
            isBusy: false,
            clearError: true,
          ));
        case 'authorizationStateWaitPassword':
          _handlingReady = false;
          unawaited(_flushDatabase());
          _emitAuth(_authState.copyWith(
            step: AuthStep.waitPassword,
            passwordHint: state['password_hint'] as String?,
            isBusy: false,
            clearError: true,
          ));
        case 'authorizationStateReady':
          if (_handlingReady || _authState.step == AuthStep.ready) return;
          _handlingReady = true;
          _initWatchdog?.cancel();
          _initWatchdog = null;
          Map<String, dynamic> me;
          try {
            me = await _send({'@type': 'getMe'});
          } catch (_) {
            await Future<void>.delayed(const Duration(milliseconds: 400));
            me = await _send({'@type': 'getMe'});
          }
          // Flush td.binlog / db.sqlite to IndexedDB immediately so a quick
          // page reload never loses the freshly-established Telegram session.
          await _flushDatabase();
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
          if (_isDisposed) return;
          _handlingReady = false;
          final prevId = _clientId;
          _clientId = null;
          if (prevId != null) {
            unawaited(
              _webBridge.destroyTdClient(prevId).toDart.catchError((_) => null),
            );
          }
          if (_isLoggingOut) {
            _isLoggingOut = false;
            _tdlibParametersApplied = false;
            _emitAuth(const AuthState(step: AuthStep.initializing));
            _clientId = _webBridge.createTdClient(
              ((JSString raw) => _handleIncomingRaw(raw.toDart)).toJS,
            );
            await _send({'@type': 'getAuthorizationState'})
                .catchError((_) => <String, dynamic>{});
          } else {
            _emitAuth(_authState.copyWith(
              step: AuthStep.error,
              errorMessage:
                  'Telegram Web session moved to another tab. Close other TGramDrive tabs and refresh this page to continue here.',
              isBusy: false,
            ));
          }
      }
    } catch (e) {
      _handlingReady = false;
      final formatted = _formatError(e);
      if (!_didRecoverCorruptDb && _isCorruptTdDatabaseError(formatted)) {
        await _recoverFromCorruptDatabase();
        return;
      }
      _emitAuth(_authState.copyWith(
        step: AuthStep.error,
        errorMessage: formatted,
        isBusy: false,
      ));
    }
  }

  Future<void> _applyTdlibParameters() async {
    if (_tdlibParametersApplied) return;
    _tdlibParametersApplied = true;
    final cfg = _config ?? TelegramConfig.defaults;
    final flatParams = <String, dynamic>{
      '@type': 'setTdlibParameters',
      'use_test_dc': false,
      'database_directory': '/db',
      'files_directory': '/files',
      'database_encryption_key': '',
      'use_file_database': true,
      'use_chat_info_database': true,
      'use_message_database': true,
      'use_secret_chats': false,
      'api_id': cfg.apiId,
      'api_hash': cfg.apiHash,
      'system_language_code': 'en',
      'device_model': 'Web Browser',
      'system_version': 'Web',
      'application_version': '2.1.0',
    };
    try {
      await _send(flatParams);
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('Unexpected setTdlibParameters')) {
        return;
      }
      // TDLib 1.8.0 expects nested `parameters`; do not match the word
      // "parameters" inside "Unexpected setTdlibParameters".
      final needsNested = msg.contains('tdlibParameters') ||
          msg.contains('Field parameters') ||
          (msg.contains('parameters') && msg.contains('required'));
      if (needsNested) {
        await _send({
          '@type': 'setTdlibParameters',
          'parameters': {
            '@type': 'tdlibParameters',
            'use_test_dc': false,
            'database_directory': '/db',
            'files_directory': '/files',
            'use_file_database': true,
            'use_chat_info_database': true,
            'use_message_database': true,
            'use_secret_chats': false,
            'api_id': cfg.apiId,
            'api_hash': cfg.apiHash,
            'system_language_code': 'en',
            'device_model': 'Web Browser',
            'system_version': 'Web',
            'application_version': '2.1.0',
            'enable_storage_optimizer': true,
            'ignore_file_names': false,
          },
        });
      } else {
        _tdlibParametersApplied = false;
        rethrow;
      }
    }
  }

  Future<Map<String, dynamic>> _send(Map<String, dynamic> request) async {
    final cid = _clientId;
    if (cid == null) {
      throw StateError('tdweb client is not initialized.');
    }
    try {
      final raw = await _webBridge.sendTdRequest(cid, jsonEncode(request)).toDart;
      final decoded = jsonDecode(raw.toDart) as Map<String, dynamic>;
      if (decoded['@type'] == 'error') {
        final msg = decoded['message'] as String? ?? 'TDLib error';
        final secs = FloodWaitException.parseSeconds(msg);
        if (secs != null) throw FloodWaitException(secs, msg);
        throw Exception(msg);
      }
      return decoded;
    } catch (e) {
      final secs = FloodWaitException.parseSeconds(e.toString());
      if (secs != null) throw FloodWaitException(secs, e.toString());
      rethrow;
    }
  }

  String _formatError(Object error) {
    final raw = error.toString();
    if (raw.startsWith('Exception: ')) {
      return raw.substring('Exception: '.length);
    }
    return raw;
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
      _emitAuth(_authState.copyWith(
        isBusy: false,
        errorMessage: _formatError(e),
      ));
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
    _isLoggingOut = true;
    _handlingReady = false;
    _sessionFileIds.clear();
    await _send({'@type': 'logOut'}).catchError((_) => <String, dynamic>{});
  }

  @override
  Future<void> resetLocalSession() async {
    _initWatchdog?.cancel();
    _initWatchdog = null;
    _handlingReady = false;
    _tdlibParametersApplied = false;
    _didRecoverCorruptDb = false;
    _clientId = null;
    _sessionFileIds.clear();
    await _webBridge.resetTdDatabase().toDart.catchError((_) => null);
  }

  @override
  Future<void> dispose() async {
    _isDisposed = true;
    _initWatchdog?.cancel();
    _initWatchdog = null;
    _sessionFileIds.clear();
    for (final c in _fileUpdateStreams.values) {
      await c.close();
    }
    _fileUpdateStreams.clear();
    if (_clientId != null) {
      await _webBridge.destroyTdClient(_clientId!).toDart.catchError((_) => null);
      _clientId = null;
    }
    await _authController.close();
  }

  @override
  Future<List<SourceChannel>> fetchAvailableChannels() async {
    final myId = _authState.user?.id;
    try {
      await _send({'@type': 'loadChats', 'limit': 100});
    } catch (_) {}
    final chatsRes = await _send({'@type': 'getChats', 'limit': 200});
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
        if (_isSavedIndexDoc(msg)) {
          targetMsg = msg;
        }
      } catch (_) {
        targetMsg = null;
      }
    }

    // 1. Scan recent Saved Messages history directly (instant even for just-uploaded files).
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

    // 2. Fallback to Telegram server document search (partial query & empty document filter).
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

    final jsBytes = await _webBridge.downloadFileBytes(_clientId!, fileId).toDart;
    final bytes = jsBytes.toDart;
    if (bytes.isEmpty) return null;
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
    final msgId = await _webBridge
        .upsertIndexBlob(
          _clientId!,
          chatId,
          existingMessageId ?? 0,
          Uint8List.fromList(gzipBytes).toJS,
        )
        .toDart;
    return msgId.toDartInt;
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
  }) {
    throw UnsupportedError('Use uploadBytes on Web.');
  }

  @override
  Future<TelegramDiscoveredFile> uploadBytes({
    required int chatId,
    required Uint8List bytes,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final raw = await _webBridge
        .uploadBlobDocument(
          _clientId!,
          chatId,
          fileName,
          caption ?? fileName,
          bytes.toJS,
        )
        .toDart;
    onProgress?.call(bytes.length, bytes.length);
    final sent = jsonDecode(raw.toDart) as Map<String, dynamic>;
    if (sent['@type'] == 'error') {
      throw Exception(sent['message'] as String? ?? 'Upload failed');
    }
    final doc = sent['content']?['document'] as Map<String, dynamic>?;
    final fileObj = doc?['document'] as Map<String, dynamic>?;
    final sentMsgId = (sent['id'] as num).toInt();
    final uploadedFileId = (fileObj?['id'] as num?)?.toInt();
    if (uploadedFileId != null && uploadedFileId > 0) {
      _sessionFileIds[(chatId, sentMsgId)] = uploadedFileId;
    }
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: sentMsgId,
      name: fileName,
      mimeType: doc?['mime_type'] as String? ?? 'application/octet-stream',
      sizeBytes: bytes.length,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      telegramFileId: fileObj?['id']?.toString(),
      caption: caption,
    );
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
        await _send({
          '@type': 'createBasicGroupChat',
          'basic_group_id': -chatId,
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

  @override
  Future<String> downloadToPath({
    required int chatId,
    required int messageId,
    required String destinationPath,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) {
    throw UnsupportedError('Use downloadBytes on Web.');
  }

  Future<Uint8List> _downloadFileWithProgress(
    int fileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  ) async {
    StreamController<Map<String, dynamic>>? controller;
    StreamSubscription<Map<String, dynamic>>? sub;
    if (onProgress != null) {
      controller = StreamController<Map<String, dynamic>>.broadcast();
      _fileUpdateStreams[fileId] = controller;
      sub = controller.stream.listen((f) {
        final local = f['local'] as Map<String, dynamic>? ?? const {};
        final downloaded = (local['downloaded_size'] as num?)?.toInt() ?? 0;
        final total = (f['size'] as num?)?.toInt() ??
            (f['expected_size'] as num?)?.toInt() ??
            0;
        onProgress(downloaded, total);
      });
    }
    try {
      final jsBytes = await _webBridge.downloadFileBytes(_clientId!, fileId).toDart;
      return jsBytes.toDart;
    } finally {
      await sub?.cancel();
      if (controller != null) {
        _fileUpdateStreams.remove(fileId);
        await controller.close();
      }
    }
  }

  @override
  Future<Uint8List> downloadBytes({
    required int chatId,
    required int messageId,
    String? telegramFileId,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
  }) async {
    int fileId = await _resolveTdFileId(chatId, messageId, telegramFileId);
    Uint8List bytes = Uint8List(0);
    try {
      bytes = await _downloadFileWithProgress(fileId, onProgress);
    } catch (_) {}

    // Retry once with a forced fresh getMessage lookup in case TDLib rotated the local file_id.
    if (bytes.isEmpty) {
      fileId = await _resolveTdFileId(chatId, messageId, null, forceRefresh: true);
      bytes = await _downloadFileWithProgress(fileId, onProgress);
    }

    if (bytes.isEmpty) {
      throw StateError('Downloaded 0 bytes for message $messageId.');
    }
    onProgress?.call(bytes.length, bytes.length);
    return bytes;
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
          final jsBytes = await _webBridge
              .downloadFileBytes(_clientId!, selected.fileId!)
              .toDart;
          final bytes = jsBytes.toDart;
          if (bytes.isNotEmpty) return bytes;
        } catch (_) {}
      }

      final miniB64 = selected.minithumbnailBase64;
      if (miniB64 != null && miniB64.isNotEmpty) {
        return base64Decode(miniB64);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<int>> readFileChunk({
    required int chatId,
    required int messageId,
    required int offset,
    required int count,
    String? telegramFileId,
  }) async {
    final sessionId = _sessionFileIds[(chatId, messageId)];
    final jsBytes = await _webBridge
        .readChunkBytes(
          _clientId!,
          chatId,
          messageId,
          sessionId?.toString() ?? '',
          offset,
          count,
        )
        .toDart;
    return jsBytes.toDart;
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
      'caption': {'@type': 'formattedText', 'text': caption},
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
