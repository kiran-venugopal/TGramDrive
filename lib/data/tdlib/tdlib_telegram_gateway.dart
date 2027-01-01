import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;

import '../../core/config/telegram_config.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/flood_wait.dart';
import '../../core/utils/formatters.dart';
import '../models/auth_state.dart';
import '../models/source_channel.dart';
import 'tdlib_ffi.dart';
import 'tdlib_media_selector.dart';
import 'telegram_gateway.dart';

/// Single process-wide background isolate calling TDLib's global `td_receive`.
/// TDLib aborts (`Client.cpp:282`) if two threads call `td_receive` concurrently,
/// so all `TdlibTelegramGateway` instances share one dispatcher keyed by `@client_id`.
/// Uses [IsolateNameServer] so Flutter Hot Restart rebinds to the surviving loop
/// and closes orphaned TDLib client IDs before creating a new client (preventing
/// `td.binlog` file lock errors).
class _TdlibReceiveDispatcher {
  static const String _ctrlPortName = 'tgramdrive.tdlib.dispatcher_ctrl';

  static ReceivePort? _receivePort;
  static SendPort? _ctrlPort;
  static Future<void>? _starting;
  static String? _isolateError;
  static final Map<int, void Function(Map<String, dynamic>)> _clients = {};

  static void register(int clientId, void Function(Map<String, dynamic>) handler) {
    _clients[clientId] = handler;
    _ctrlPort?.send({'cmd': 'track', 'clientId': clientId});
    if (_isolateError != null) {
      handler({
        '@type': '_tgramdriveIsolateError',
        'message': _isolateError,
      });
    }
  }

  static void unregister(int? clientId) {
    if (clientId != null) {
      _clients.remove(clientId);
      _ctrlPort?.send({'cmd': 'untrack', 'clientId': clientId});
    }
  }

  static Future<void> ensureStarted({TdlibFfi? ffi}) {
    if (_receivePort != null) return Future.value();
    if (_starting != null) return _starting!;
    _starting = _start(ffi).whenComplete(() {
      if (_receivePort == null) _starting = null;
    });
    return _starting!;
  }

  static Future<void> _start(TdlibFfi? ffi) async {
    final port = ReceivePort();
    _receivePort = port;
    port.listen(_onRaw);

    final existingCtrl = IsolateNameServer.lookupPortByName(_ctrlPortName);
    if (existingCtrl != null) {
      final orphans = await _tryRebind(existingCtrl, port.sendPort);
      if (orphans != null) {
        _ctrlPort = existingCtrl;
        if (ffi != null && orphans.isNotEmpty) {
          await _closeOrphanedClients(ffi, existingCtrl, orphans);
        }
        return;
      }
      IsolateNameServer.removePortNameMapping(_ctrlPortName);
    }

    final bootPort = ReceivePort();
    await Isolate.spawn(
      _tdlibReceiveLoop,
      [bootPort.sendPort, port.sendPort],
      debugName: 'tdlib_receive_loop',
    );
    final ctrlSendPort = await bootPort.first as SendPort;
    bootPort.close();
    IsolateNameServer.removePortNameMapping(_ctrlPortName);
    IsolateNameServer.registerPortWithName(ctrlSendPort, _ctrlPortName);
    _ctrlPort = ctrlSendPort;
  }

  static Future<List<int>?> _tryRebind(
    SendPort ctrl,
    SendPort newMainPort,
  ) async {
    final reply = ReceivePort();
    try {
      ctrl.send({
        'cmd': 'rebind',
        'mainPort': newMainPort,
        'replyPort': reply.sendPort,
      });
      final res = await reply.first.timeout(const Duration(seconds: 1));
      if (res is List) {
        return res.whereType<num>().map((n) => n.toInt()).toList();
      }
    } catch (_) {
      return null;
    } finally {
      reply.close();
    }
    return null;
  }

  static Future<void> _closeOrphanedClients(
    TdlibFfi ffi,
    SendPort ctrl,
    List<int> orphanIds,
  ) async {
    await Future.wait(orphanIds.map((cid) async {
      final closed = Completer<void>();
      _clients[cid] = (msg) {
        final type = msg['@type'] as String?;
        if (type == 'updateAuthorizationState') {
          final auth = msg['authorization_state'] as Map<String, dynamic>?;
          if (auth?['@type'] == 'authorizationStateClosed' &&
              !closed.isCompleted) {
            closed.complete();
          }
        } else if (type == 'error' && !closed.isCompleted) {
          closed.complete();
        }
      };
      try {
        ffi.send(cid, jsonEncode({'@type': 'close', '@extra': 'rebind_close_$cid'}));
        await closed.future.timeout(const Duration(seconds: 5));
      } catch (_) {
        // Ignore timeout if orphaned client was already closing or uninitialized.
      } finally {
        _clients.remove(cid);
        ctrl.send({'cmd': 'untrack', 'clientId': cid});
      }
    }));
  }

  static void _onRaw(dynamic raw) {
    if (raw is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    if (msg['@type'] == '_tgramdriveIsolateError') {
      _isolateError = msg['message'] as String? ?? 'TDLib background isolate failed.';
      for (final handler in _clients.values.toList()) {
        handler(msg);
      }
      return;
    }

    final clientId = (msg['@client_id'] as num?)?.toInt();
    if (clientId != null) {
      _clients[clientId]?.call(msg);
    }
  }

  static Future<void> _tdlibReceiveLoop(List<dynamic> initArgs) async {
    final bootReply = initArgs[0] as SendPort;
    var activeMainPort = initArgs[1] as SendPort;
    final trackedClients = <int>{};
    final ctrlPort = ReceivePort();
    ctrlPort.listen((cmdMsg) {
      if (cmdMsg is! Map) return;
      switch (cmdMsg['cmd']) {
        case 'rebind':
          final nextPort = cmdMsg['mainPort'];
          final replyPort = cmdMsg['replyPort'];
          if (nextPort is SendPort) {
            activeMainPort = nextPort;
          }
          if (replyPort is SendPort) {
            replyPort.send(trackedClients.toList());
          }
        case 'track':
          final cid = cmdMsg['clientId'];
          if (cid is int) trackedClients.add(cid);
        case 'untrack':
          final cid = cmdMsg['clientId'];
          if (cid is int) trackedClients.remove(cid);
      }
    });
    bootReply.send(ctrlPort.sendPort);

    try {
      final ffi = TdlibFfi.tryLoad();
      if (ffi == null) {
        activeMainPort.send(jsonEncode({
          '@type': '_tgramdriveIsolateError',
          'message':
              'Native TDLib library (libtdjson) could not be loaded in background isolate.',
        }));
        return;
      }
      while (true) {
        var raw = ffi.receive(0.05);
        var drained = 0;
        while (raw != null && raw.isNotEmpty) {
          activeMainPort.send(raw);
          if (++drained >= 64) break;
          raw = ffi.receive(0.0);
        }
        await Future<void>.delayed(Duration.zero);
      }
    } catch (e) {
      activeMainPort.send(jsonEncode({
        '@type': '_tgramdriveIsolateError',
        'message': 'TDLib receive loop failed: $e',
      }));
    }
  }
}

/// Production TDLib implementation over Dart FFI (`libtdjson`).
/// Uses [_TdlibReceiveDispatcher] so `td_receive` runs in a single dedicated isolate.
class TdlibTelegramGateway implements TelegramGateway {
  TdlibTelegramGateway(this._ffi);

  final TdlibFfi _ffi;

  final _authController = StreamController<AuthState>.broadcast();
  AuthState _authState = const AuthState(step: AuthStep.initializing);

  int? _clientId;
  TelegramConfig? _config;
  String? _tdlibDir;
  String? _pendingPhoneNumber;
  Timer? _initWatchdog;
  String _lastTdAuthState = 'none';
  bool _sendingTdlibParams = false;
  bool _useWrappedInputDocument = false;

  int _extraCounter = 0;
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final TdlibSendCommitTracker _commitTracker = TdlibSendCommitTracker();
  final Map<int, StreamController<Map<String, dynamic>>> _fileUpdateStreams = {};
  final Map<(int, int), int> _sessionFileIds = {};
  final Map<int, Future<void>> _fileDownloadLocks = {};

  @override
  Stream<AuthState> get authStream => _authController.stream;

  @override
  AuthState get currentAuth => _authState;

  @override
  bool get isNativeTdlibLoaded => true;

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

  @override
  Future<void> initialize(TelegramConfig config, {String? tdlibDir}) async {
    _config = config;
    _tdlibDir = tdlibDir;
    if (_clientId != null) return;

    _initWatchdog?.cancel();
    _initWatchdog = Timer(const Duration(seconds: 15), () {
      if (_authState.step == AuthStep.initializing) {
        _emitAuth(_authState.copyWith(
          step: AuthStep.error,
          errorMessage:
              'Timed out initializing Telegram client (last state: $_lastTdAuthState). Tap Retry Connection.',
          isBusy: false,
        ));
      }
    });

    // Quiet TDLib internal stdout logging
    _ffi.execute(jsonEncode({
      '@type': 'setLogVerbosityLevel',
      'new_verbosity_level': 1,
    }));

    await _TdlibReceiveDispatcher.ensureStarted(ffi: _ffi);
    final cid = _ffi.createClientId();
    _clientId = cid;
    _TdlibReceiveDispatcher.register(cid, _handleIncomingMessage);

    // Trigger initial authorizationStateWaitTdlibParameters update
    try {
      final authRes = await _send({'@type': 'getAuthorizationState'});
      final authType = authRes['@type'] as String?;
      debugPrint('TDLib getAuthorizationState -> $authType');
      if (authType != null &&
          authType.startsWith('authorizationState') &&
          _authState.step == AuthStep.initializing &&
          _lastTdAuthState == 'none') {
        await _handleAuthorizationUpdate(authRes);
      }
    } catch (e) {
      debugPrint('TDLib getAuthorizationState error: $e');
      if (_authState.step == AuthStep.initializing) {
        _emitAuth(_authState.copyWith(
          step: AuthStep.error,
          errorMessage: 'TDLib initialization failed: $e',
          isBusy: false,
        ));
      }
    }
  }

  void _handleIncomingMessage(Map<String, dynamic> msg) {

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
    if (type == '_tgramdriveIsolateError') {
      _emitAuth(_authState.copyWith(
        step: AuthStep.error,
        errorMessage: msg['message'] as String? ?? 'TDLib background isolate failed.',
        isBusy: false,
      ));
      return;
    }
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
      if (oldId != null && committed != null) {
        _commitTracker.onSendSucceeded(oldId, committed);
      }
    } else if (type == 'updateMessageSendFailed') {
      final oldId = (msg['old_message_id'] as num?)?.toInt();
      if (oldId != null) {
        final errText = msg['error_message'] as String? ?? 'Send failed';
        _commitTracker.onSendFailed(oldId, errText);
      }
    }
  }

  Future<Map<String, dynamic>> _awaitCommittedMessage(
    Map<String, dynamic> sent, {
    Duration timeout = const Duration(seconds: 60),
    bool requireCommitted = false,
  }) =>
      _commitTracker.awaitCommitted(
        sent,
        timeout: timeout,
        requireCommitted: requireCommitted,
      );

  Future<void> _handleAuthorizationUpdate(Map<String, dynamic> state) async {
    final stateType = state['@type'] as String?;
    if (stateType != null) {
      _lastTdAuthState = stateType;
      debugPrint('TDLib auth state -> $stateType');
    }
    switch (stateType) {
      case 'authorizationStateWaitTdlibParameters':
        if (_sendingTdlibParams) return;
        _sendingTdlibParams = true;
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
          debugPrint('TDLib flat setTdlibParameters -> $e');
          // Support TDLib 1.8.0 (e.g., Homebrew macOS) which wraps parameters.
          // Do not treat "Unexpected setTdlibParameters" as a nested fallback.
          final msg = e.toString();
          final lower = msg.toLowerCase();
          if (!lower.contains('unexpected settdlibparameters')) {
            final needsNested = lower.contains('tdlibparameters') ||
                lower.contains('field parameters') ||
                (lower.contains('parameters') &&
                    (lower.contains('required') ||
                        lower.contains('specified') ||
                        lower.contains('missing')));
            if (needsNested) {
              try {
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
              } catch (nestedErr) {
                debugPrint('TDLib nested setTdlibParameters -> $nestedErr');
                _emitAuth(_authState.copyWith(
                  step: AuthStep.error,
                  errorMessage: 'TDLib parameters error: $nestedErr',
                  isBusy: false,
                ));
              }
            } else {
              _emitAuth(_authState.copyWith(
                step: AuthStep.error,
                errorMessage: e.toString(),
                isBusy: false,
              ));
            }
          }
        } finally {
          _sendingTdlibParams = false;
        }
      case 'authorizationStateWaitEncryptionKey':
        try {
          await _send({
            '@type': 'checkDatabaseEncryptionKey',
            'encryption_key': '',
          });
        } catch (e) {
          _emitAuth(_authState.copyWith(
            step: AuthStep.error,
            errorMessage: 'TDLib encryption key check failed: $e',
            isBusy: false,
          ));
        }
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
        try {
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
        } catch (e) {
          _emitAuth(_authState.copyWith(
            step: AuthStep.error,
            errorMessage: 'Failed to load Telegram profile: $e',
            isBusy: false,
          ));
        }
      case 'authorizationStateClosed':
        _pending.clear();
        _sessionFileIds.clear();
        _fileDownloadLocks.clear();
        _TdlibReceiveDispatcher.unregister(_clientId);
        final nextCid = _ffi.createClientId();
        _clientId = nextCid;
        _TdlibReceiveDispatcher.register(nextCid, _handleIncomingMessage);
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
    _initWatchdog?.cancel();
    _initWatchdog = null;
    _commitTracker.clear();
    _sessionFileIds.clear();
    final cid = _clientId;
    if (cid != null) {
      await _send({'@type': 'close'}).catchError((_) => <String, dynamic>{});
      _TdlibReceiveDispatcher.unregister(cid);
      _clientId = null;
    }
    await _authController.close();
  }

  @override
  Future<List<SourceChannel>> fetchAvailableChannels() {
    return fetchAvailableSourcesFromTdlib(
      send: _send,
      myUserId: _authState.user?.id,
    );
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
      final parsed = extractFileFromTdlibMessage(chatId, m);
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

    // 1. Check recent Saved Messages from server first so edits or newer index
    //    messages uploaded from other devices take precedence over stale local IDs.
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

    // 2. Search Saved Messages documents on server (covers older history or
    //    cases where user posted >50 messages after the index file).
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

    // 3. Fallback to knownMessageId if neither history nor search returned it.
    if (targetMsg == null && knownMessageId != null) {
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

    if (targetMsg == null) return null;
    final docFile =
        targetMsg['content']?['document']?['document'] as Map<String, dynamic>?;
    final fileId = (docFile?['id'] as num?)?.toInt();
    if (fileId == null) return null;

    final bytes = await _withFileLock<Uint8List?>(fileId, () async {
      final initialLocal = docFile?['local'] as Map<String, dynamic>?;
      final initialPath = initialLocal?['path'] as String?;
      if (initialLocal?['is_downloading_completed'] == true &&
          initialPath != null &&
          initialPath.isNotEmpty) {
        final existing = File(initialPath);
        if (await existing.exists()) {
          return await existing.readAsBytes();
        }
      }

      final fileObj = await _downloadWithRetry(
        fileId: fileId,
        offset: 0,
        limit: 0,
        timeout: const Duration(seconds: 45),
        contextLabel: 'Sync',
      );
      final localPath = fileObj['local']?['path'] as String?;
      if (localPath == null || localPath.isEmpty) return null;
      return await File(localPath).readAsBytes();
    });
    if (bytes == null) return null;
    return SavedIndexRemoteFile(
      chatId: chatId,
      messageId: (targetMsg['id'] as num).toInt(),
      bytes: bytes,
    );
  }

  Map<String, dynamic> _buildInputMessageDocument({
    required String localPath,
    required String captionText,
    required bool wrappedInputDocument,
  }) {
    final inputFile = <String, dynamic>{
      '@type': 'inputFileLocal',
      'path': localPath,
    };
    return <String, dynamic>{
      '@type': 'inputMessageDocument',
      'document': wrappedInputDocument
          ? <String, dynamic>{
              '@type': 'inputDocument',
              'document': inputFile,
              'disable_content_type_detection': true,
            }
          : inputFile,
      if (!wrappedInputDocument) 'disable_content_type_detection': true,
      'caption': <String, dynamic>{
        '@type': 'formattedText',
        'text': captionText,
      },
    };
  }

  bool _needsWrappedInputDocumentError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('inputfile is not specified') ||
        lower.contains('inputdocument') ||
        lower.contains('unexpected inputfilelocal');
  }

  Future<Map<String, dynamic>> _sendWithDocumentSchemaFallback(
    Map<String, dynamic> Function(Map<String, dynamic> inputMessageContent)
        buildRequest, {
    required String localPath,
    required String captionText,
  }) async {
    final primaryContent = _buildInputMessageDocument(
      localPath: localPath,
      captionText: captionText,
      wrappedInputDocument: _useWrappedInputDocument,
    );
    try {
      return await _send(buildRequest(primaryContent));
    } catch (e) {
      if (!_useWrappedInputDocument && _needsWrappedInputDocumentError(e)) {
        _useWrappedInputDocument = true;
        AppLogger.instance.info(
          'TDLib',
          'Switching to wrapped inputDocument schema for TDLib compatibility',
        );
        final wrappedContent = _buildInputMessageDocument(
          localPath: localPath,
          captionText: captionText,
          wrappedInputDocument: true,
        );
        return await _send(buildRequest(wrappedContent));
      }
      rethrow;
    }
  }

  @override
  Future<int> upsertSavedMessagesIndex({
    required List<int> gzipBytes,
    int? existingMessageId,
  }) async {
    final chatId = await _savedMessagesChatId();
    final parentDir = Directory(_tdlibDir ?? Directory.systemTemp.path);
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }
    final uploadDir = await parentDir.createTemp('sync_tmp_');
    final tempFile = File(p.join(uploadDir.path, 'tgramdrive_index.v1.db.gz'));
    await tempFile.writeAsBytes(gzipBytes, flush: true);
    const captionText =
        '#tgramdrive_index v1 (do not delete to keep cross-device folder sync)';

    try {
      if (existingMessageId != null) {
        try {
          AppLogger.instance.info(
            'Sync',
            'TDLib editMessageMedia (chatId=$chatId, msgId=$existingMessageId, ${gzipBytes.length} bytes)',
          );
          final edited = await _sendWithDocumentSchemaFallback(
            (inputContent) => {
              '@type': 'editMessageMedia',
              'chat_id': chatId,
              'message_id': existingMessageId,
              'input_message_content': inputContent,
            },
            localPath: tempFile.path,
            captionText: captionText,
          );
          final committed = await _awaitCommittedMessage(edited);
          final committedId = (committed['id'] as num).toInt();
          AppLogger.instance.info(
            'Sync',
            'TDLib editMessageMedia committed msgId=$committedId',
          );
          return committedId;
        } catch (e) {
          AppLogger.instance.warn(
            'Sync',
            'editMessageMedia failed for msg $existingMessageId ($e); sending fresh index message',
          );
        }
      }

      AppLogger.instance.info(
        'Sync',
        'TDLib sendMessage (chatId=$chatId, ${gzipBytes.length} bytes)',
      );
      final sent = await _sendWithDocumentSchemaFallback(
        (inputContent) => {
          '@type': 'sendMessage',
          'chat_id': chatId,
          'options': {
            '@type': 'messageSendOptions',
            'disable_notification': true,
          },
          'input_message_content': inputContent,
        },
        localPath: tempFile.path,
        captionText: captionText,
      );
      final committed = await _awaitCommittedMessage(sent);
      final committedId = (committed['id'] as num).toInt();
      AppLogger.instance.info(
        'Sync',
        'TDLib sendMessage committed msgId=$committedId',
      );
      return committedId;
    } finally {
      try {
        if (await uploadDir.exists()) {
          await uploadDir.delete(recursive: true);
        }
      } catch (_) {}
    }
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
    onProgress?.call(0, totalBytes);
    final sent = await _sendWithDocumentSchemaFallback(
      (inputContent) => {
        '@type': 'sendMessage',
        'chat_id': chatId,
        'options': {
          '@type': 'messageSendOptions',
          'disable_notification': true,
        },
        'input_message_content': inputContent,
      },
      localPath: localPath,
      captionText: caption ?? fileName,
    );

    final sentFileId = _extractPrimaryFileIdFromMessage(sent);
    StreamController<Map<String, dynamic>>? uploadController;
    StreamSubscription<Map<String, dynamic>>? uploadSub;
    if (sentFileId != null &&
        sentFileId > 0 &&
        sent['sending_state'] != null) {
      uploadController = StreamController<Map<String, dynamic>>.broadcast();
      _fileUpdateStreams[sentFileId] = uploadController;
      uploadSub = uploadController.stream.listen((f) {
        final remote = f['remote'] as Map<String, dynamic>? ?? const {};
        final uploaded = (remote['uploaded_size'] as num?)?.toInt() ?? 0;
        final reportedTotal = tdlibFileSizeOf(f);
        final effectiveTotal = totalBytes > 0 ? totalBytes : reportedTotal;
        onProgress?.call(
          effectiveTotal > 0 ? min(uploaded, effectiveTotal) : uploaded,
          effectiveTotal,
        );
      });
    }

    final Map<String, dynamic> committed;
    try {
      committed = await _awaitCommittedMessage(
        sent,
        timeout: const Duration(hours: 4),
        requireCommitted: true,
      );
    } finally {
      await uploadSub?.cancel();
      if (sentFileId != null &&
          identical(_fileUpdateStreams[sentFileId], uploadController)) {
        _fileUpdateStreams.remove(sentFileId);
      }
      await uploadController?.close();
    }

    if (committed['sending_state'] != null) {
      throw StateError('Uploaded message was not committed by Telegram.');
    }
    final doc = committed['content']?['document'] as Map<String, dynamic>?;
    final fileObj = doc?['document'] as Map<String, dynamic>?;
    final committedSize = fileObj != null ? tdlibFileSizeOf(fileObj) : 0;
    final effectiveTotal = totalBytes > 0 ? totalBytes : committedSize;
    onProgress?.call(effectiveTotal, effectiveTotal);
    final committedMsgId = (committed['id'] as num).toInt();
    final uploadedFileId = (fileObj?['id'] as num?)?.toInt();
    if (uploadedFileId != null && uploadedFileId > 0) {
      _sessionFileIds[(chatId, committedMsgId)] = uploadedFileId;
    }
    final dateSec = (committed['date'] as num?)?.toInt() ?? 0;
    final remoteObj = fileObj?['remote'] as Map<String, dynamic>?;
    final uniqueId = (remoteObj?['unique_id'] as String?)?.trim();
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: committedMsgId,
      name: fileName,
      mimeType: doc?['mime_type'] as String? ?? 'application/octet-stream',
      sizeBytes: effectiveTotal,
      createdAtMs:
          dateSec > 0 ? dateSec * 1000 : DateTime.now().millisecondsSinceEpoch,
      telegramFileId: fileObj?['id']?.toString(),
      telegramUniqueId:
          (uniqueId != null && uniqueId.isNotEmpty) ? uniqueId : null,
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
    final parentDir = Directory(_tdlibDir ?? Directory.systemTemp.path);
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }
    final uploadDir = await parentDir.createTemp('upload_tmp_');
    final safeName = Formatters.sanitizeFileName(fileName, fallback: 'upload');
    final destPath = p.normalize(p.join(uploadDir.path, safeName));
    if (!p.isWithin(p.normalize(uploadDir.path), destPath)) {
      await uploadDir.delete(recursive: true);
      throw ArgumentError('Invalid upload file name: "$fileName"');
    }
    final tmp = File(destPath);
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      return await uploadDocument(
        chatId: chatId,
        localPath: tmp.path,
        fileName: safeName,
        caption: caption,
        onProgress: onProgress,
      );
    } finally {
      try {
        if (await uploadDir.exists()) {
          await uploadDir.delete(recursive: true);
        }
      } catch (_) {}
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

  bool _isRetryableDownloadError(Object error) {
    if (error is FloodWaitException) return false;
    if (error is TimeoutException) return true;
    final lower = error.toString().toLowerCase();
    return lower.contains('file download has failed') ||
        lower.contains('was canceled') ||
        lower.contains('was cancelled') ||
        lower.contains('download failed');
  }

  /// Serializes `downloadFile` / `readFilePart` operations for the same TDLib
  /// `file_id`. TDLib permits only one active download range per file; issuing
  /// overlapping requests (for example, mpv probing offset 0 and the trailing
  /// MP4 `moov` atom simultaneously) cancels the earlier request with
  /// "File download has failed or was canceled".
  Future<T> _withFileLock<T>(int fileId, Future<T> Function() action) async {
    final previous = _fileDownloadLocks[fileId];
    final completer = Completer<void>();
    _fileDownloadLocks[fileId] = completer.future;
    if (previous != null) {
      await previous;
    }
    try {
      return await action();
    } finally {
      if (identical(_fileDownloadLocks[fileId], completer.future)) {
        _fileDownloadLocks.remove(fileId);
      }
      completer.complete();
    }
  }

  Future<Map<String, dynamic>?> _getFileInfo(int fileId) async {
    try {
      return await _send({'@type': 'getFile', 'file_id': fileId});
    } catch (_) {
      return null;
    }
  }

  Future<int?> _getDownloadedPrefixSize(int fileId, int offset) async {
    try {
      final res = await _send({
        '@type': 'getFileDownloadedPrefixSize',
        'file_id': fileId,
        'offset': offset,
      });
      return (res['count'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<List<int>?> _readCompletedLocalChunk(
    Map<String, dynamic>? local,
    int offset,
    int count,
  ) async {
    if (local == null || local['is_downloading_completed'] != true) {
      return null;
    }
    final localPath = local['path'] as String?;
    if (localPath == null || localPath.isEmpty) return null;
    final file = File(localPath);
    if (!await file.exists()) return null;
    final raf = await file.open();
    try {
      final fileLen = await raf.length();
      if (offset >= fileLen) return const <int>[];
      await raf.setPosition(offset);
      final toRead = min(count, fileLen - offset);
      return await raf.read(toRead);
    } finally {
      await raf.close();
    }
  }

  Future<Map<String, dynamic>> _downloadWithRetry({
    required int fileId,
    required int offset,
    required int limit,
    required Duration timeout,
    required String contextLabel,
    int maxAttempts = 3,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        return await _send(
          {
            '@type': 'downloadFile',
            'file_id': fileId,
            'priority': 32,
            'offset': offset,
            'limit': limit,
            'synchronous': true,
          },
          timeout: timeout,
        );
      } catch (e) {
        lastError = e;
        if (e is FloodWaitException || _isStaleFileIdError(e)) {
          rethrow;
        }
        if (!_isRetryableDownloadError(e) || attempt >= maxAttempts - 1) {
          rethrow;
        }
        AppLogger.instance.warn(
          contextLabel,
          'Retrying downloadFile (fileId=$fileId, offset=$offset, limit=$limit, attempt=${attempt + 2}/$maxAttempts): $e',
        );
        if (e is TimeoutException) {
          await _send({
            '@type': 'cancelDownloadFile',
            'file_id': fileId,
            'only_if_pending': false,
          }).catchError((_) => <String, dynamic>{});
        }
        await Future<void>.delayed(
          Duration(milliseconds: attempt == 0 ? 300 : 800),
        );
      }
    }
    throw lastError ?? StateError('downloadFile failed for fileId=$fileId');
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
      final res = await _downloadWithRetry(
        fileId: fileId,
        offset: 0,
        limit: 0,
        timeout: const Duration(minutes: 15),
        contextLabel: 'Download',
        maxAttempts: 2,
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
  }) =>
      _withFileLock(fileId, () async {
        final fileInfo = await _getFileInfo(fileId);
        final totalSize = fileInfo != null ? tdlibFileSizeOf(fileInfo) : 0;
        if (totalSize > 0 && offset >= totalSize) {
          return const <int>[];
        }
        final effectiveCount =
            totalSize > 0 ? min(count, totalSize - offset) : count;
        if (effectiveCount <= 0) {
          return const <int>[];
        }

        // Fast path 1: file is already fully downloaded by TDLib.
        final initialLocal = fileInfo?['local'] as Map<String, dynamic>?;
        final localBytes = await _readCompletedLocalChunk(
          initialLocal,
          offset,
          effectiveCount,
        );
        if (localBytes != null) {
          return localBytes;
        }

        // Fast path 2: requested byte range is already present in TDLib's cache.
        final cachedPrefix = await _getDownloadedPrefixSize(fileId, offset);
        if (cachedPrefix != null && cachedPrefix >= effectiveCount) {
          final part = await _send({
            '@type': 'readFilePart',
            'file_id': fileId,
            'offset': offset,
            'count': effectiveCount,
          });
          return base64Decode(part['data'] as String? ?? '');
        }

        // Align to 4KB boundary for optimal Telegram DC chunk fetching.
        const block = 4096;
        final alignedOffset = (offset ~/ block) * block;
        final delta = offset - alignedOffset;
        var alignedCount = min(
          1024 * 1024,
          ((delta + effectiveCount + block - 1) ~/ block) * block,
        );
        if (totalSize > 0 && alignedOffset + alignedCount > totalSize) {
          alignedCount = totalSize - alignedOffset;
        }

        const maxAttempts = 3;
        Object? lastError;
        for (var attempt = 0; attempt < maxAttempts; attempt++) {
          try {
            final fileObj = await _downloadWithRetry(
              fileId: fileId,
              offset: alignedOffset,
              limit: alignedCount,
              timeout: const Duration(seconds: 45),
              contextLabel: 'Stream',
              maxAttempts: 1,
            );

            final completedBytes = await _readCompletedLocalChunk(
              fileObj['local'] as Map<String, dynamic>?,
              offset,
              effectiveCount,
            );
            if (completedBytes != null) {
              return completedBytes;
            }

            final available = await _getDownloadedPrefixSize(fileId, offset);
            if (available != null && available == 0) {
              // TDLib can return early from synchronous downloadFile when a
              // range is interrupted or superseded; retry after a short delay.
              lastError = StateError(
                'TDLib returned no downloaded bytes for fileId=$fileId offset=$offset',
              );
              if (attempt < maxAttempts - 1) {
                AppLogger.instance.warn(
                  'Stream',
                  'Incomplete chunk (fileId=$fileId, offset=$offset, attempt=${attempt + 2}/$maxAttempts); retrying',
                );
                await Future<void>.delayed(
                  Duration(milliseconds: attempt == 0 ? 250 : 750),
                );
                continue;
              }
              break;
            }

            final readCount = available != null
                ? min(effectiveCount, available)
                : effectiveCount;
            final part = await _send({
              '@type': 'readFilePart',
              'file_id': fileId,
              'offset': offset,
              'count': readCount,
            });
            final b64 = part['data'] as String? ?? '';
            return base64Decode(b64);
          } catch (e) {
            lastError = e;
            if (e is FloodWaitException || _isStaleFileIdError(e)) {
              rethrow;
            }
            if (!_isRetryableDownloadError(e) || attempt >= maxAttempts - 1) {
              rethrow;
            }
            AppLogger.instance.warn(
              'Stream',
              'Retrying chunk read (fileId=$fileId, offset=$offset, attempt=${attempt + 2}/$maxAttempts): $e',
            );
            if (e is TimeoutException) {
              await _send({
                '@type': 'cancelDownloadFile',
                'file_id': fileId,
                'only_if_pending': false,
              }).catchError((_) => <String, dynamic>{});
            }
            await Future<void>.delayed(
              Duration(milliseconds: attempt == 0 ? 250 : 750),
            );
          }
        }
        throw lastError ??
            StateError('Failed to read chunk for fileId=$fileId offset=$offset');
      });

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
      if (!_isStaleFileIdError(e) && !_isRetryableDownloadError(e)) rethrow;
      AppLogger.instance.warn(
        'Stream',
        'Refreshing file reference after chunk error (chatId=$chatId, msgId=$messageId, offset=$offset): $e',
      );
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

  /// Deletes backing messages from Telegram when emptying Trash (FR-4.5).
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

  @override
  Future<TelegramSenderInfo?> getMessageSenderInfo({
    required int chatId,
    required int messageId,
  }) async {
    try {
      return await resolveTelegramSenderInfoFromTdlib(
        send: _send,
        chatId: chatId,
        messageId: messageId,
        myUserId: _authState.user?.id,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> downloadMyProfilePhoto() async {
    try {
      final me = await _send({'@type': 'getMe'});
      final photo = me['profile_photo'] as Map<String, dynamic>?;
      if (photo == null) return null;

      final small = photo['small'] as Map<String, dynamic>?;
      final smallFileId = (small?['id'] as num?)?.toInt();
      if (smallFileId != null && smallFileId > 0) {
        try {
          final bytes = await _withFileLock<Uint8List?>(smallFileId, () async {
            final local = small?['local'] as Map<String, dynamic>?;
            final initialPath = local?['path'] as String?;
            if (local?['is_downloading_completed'] == true &&
                initialPath != null &&
                initialPath.isNotEmpty) {
              final f = File(initialPath);
              if (await f.exists()) {
                final b = await f.readAsBytes();
                if (b.isNotEmpty) return b;
              }
            }
            final downloaded = await _downloadWithRetry(
              fileId: smallFileId,
              offset: 0,
              limit: 0,
              timeout: const Duration(seconds: 15),
              contextLabel: 'ProfilePhoto',
            );
            final path = downloaded['local']?['path'] as String?;
            if (path != null && path.isNotEmpty) {
              final f = File(path);
              if (await f.exists()) {
                final b = await f.readAsBytes();
                if (b.isNotEmpty) return b;
              }
            }
            return null;
          });
          if (bytes != null && bytes.isNotEmpty) return bytes;
        } catch (_) {}
      }

      final miniB64 = photo['minithumbnail']?['data'] as String?;
      if (miniB64 != null && miniB64.isNotEmpty) {
        return base64Decode(miniB64);
      }
    } catch (_) {}
    return null;
  }
}
