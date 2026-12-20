import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

typedef _TdCreateClientIdNative = Int32 Function();
typedef _TdCreateClientIdDart = int Function();

typedef _TdSendNative = Void Function(Int32 clientId, Pointer<Utf8> request);
typedef _TdSendDart = void Function(int clientId, Pointer<Utf8> request);

typedef _TdReceiveNative = Pointer<Utf8> Function(Double timeout);
typedef _TdReceiveDart = Pointer<Utf8> Function(double timeout);

typedef _TdExecuteNative = Pointer<Utf8> Function(Pointer<Utf8> request);
typedef _TdExecuteDart = Pointer<Utf8> Function(Pointer<Utf8> request);

/// Native FFI bindings to TDLib's `libtdjson` C JSON interface.
class TdlibFfi {
  TdlibFfi._(DynamicLibrary lib)
      : _createClientId = lib
            .lookup<NativeFunction<_TdCreateClientIdNative>>('td_create_client_id')
            .asFunction(),
        _send = lib
            .lookup<NativeFunction<_TdSendNative>>('td_send')
            .asFunction(),
        _receive = lib
            .lookup<NativeFunction<_TdReceiveNative>>('td_receive')
            .asFunction(),
        _execute = lib
            .lookup<NativeFunction<_TdExecuteNative>>('td_execute')
            .asFunction();

  final _TdCreateClientIdDart _createClientId;
  final _TdSendDart _send;
  final _TdReceiveDart _receive;
  final _TdExecuteDart _execute;

  static String? lastLoadError;

  static TdlibFfi? tryLoad() {
    final candidates = _candidatePaths();
    final errors = <String>[];
    for (final path in candidates) {
      try {
        final lib = path == '__PROCESS__'
            ? DynamicLibrary.process()
            : DynamicLibrary.open(path);
        lastLoadError = null;
        return TdlibFfi._(lib);
      } catch (e) {
        errors.add('$path: $e');
      }
    }
    lastLoadError = errors.isEmpty ? null : errors.first;
    return null;
  }

  static List<String> _candidatePaths() {
    if (Platform.isMacOS) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir/../Frameworks/libtdjson.dylib',
        'libtdjson.dylib',
        '/opt/homebrew/opt/tdlib/lib/libtdjson.dylib',
        '/opt/homebrew/lib/libtdjson.dylib',
        '/usr/local/opt/tdlib/lib/libtdjson.dylib',
        '/usr/local/lib/libtdjson.dylib',
      ];
    }
    if (Platform.isIOS) {
      return [
        '__PROCESS__',
        'tdjson.framework/tdjson',
      ];
    }
    if (Platform.isAndroid) {
      return ['libtdjson.so'];
    }
    if (Platform.isLinux) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir/lib/libtdjson.so',
        'libtdjson.so',
        '/usr/local/lib/libtdjson.so',
        '/usr/lib/libtdjson.so',
      ];
    }
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir\\tdjson.dll',
        'tdjson.dll',
      ];
    }
    return const [];
  }

  int createClientId() => _createClientId();

  void send(int clientId, String jsonRequest) {
    final ptr = jsonRequest.toNativeUtf8();
    try {
      _send(clientId, ptr);
    } finally {
      malloc.free(ptr);
    }
  }

  String? receive(double timeoutSeconds) {
    final ptr = _receive(timeoutSeconds);
    if (ptr == nullptr) return null;
    return ptr.toDartString();
  }

  String? execute(String jsonRequest) {
    final ptr = jsonRequest.toNativeUtf8();
    try {
      final res = _execute(ptr);
      if (res == nullptr) return null;
      return res.toDartString();
    } finally {
      malloc.free(ptr);
    }
  }
}
