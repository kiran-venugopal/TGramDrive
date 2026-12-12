import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

class PlatformShareHandler {
  static const _channel = MethodChannel('com.tgramdrive/share');

  final _incomingController = StreamController<List<String>>.broadcast();
  final List<String> _pendingFiles = [];
  bool _initialized = false;
  bool _disposed = false;

  Stream<List<String>> get incomingFilesStream => _incomingController.stream;
  bool get hasPendingFiles => _pendingFiles.isNotEmpty;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      _initialized = true;
      return;
    }
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFiles') {
        final paths = (call.arguments as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((p) => p.isNotEmpty)
            .toList();
        if (paths.isNotEmpty) {
          _enqueueOrEmit(paths);
        }
      }
    });

    try {
      final initial =
          await _channel.invokeMethod<List<dynamic>>('consumeSharedFiles');
      if (initial != null && initial.isNotEmpty) {
        final paths = initial
            .map((e) => e.toString())
            .where((p) => p.isNotEmpty)
            .toList();
        if (paths.isNotEmpty) {
          _enqueueOrEmit(paths);
        }
      }
    } catch (_) {}
  }

  List<String> consumePendingFiles() {
    if (_pendingFiles.isEmpty) return const [];
    final copy = List<String>.from(_pendingFiles);
    _pendingFiles.clear();
    return copy;
  }

  void simulateIncomingFiles(List<String> paths) {
    final cleaned = paths.where((p) => p.isNotEmpty).toList();
    if (cleaned.isEmpty) return;
    _enqueueOrEmit(cleaned);
  }

  void _enqueueOrEmit(List<String> paths) {
    if (_disposed) return;
    if (_incomingController.hasListener) {
      _incomingController.add(paths);
    } else {
      _pendingFiles.addAll(paths);
    }
  }

  Future<void> shareLocalFile(String path, {String? subject}) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path)],
        subject: subject,
      ),
    );
  }

  Future<void> shareBytes(
    Uint8List bytes, {
    required String fileName,
    String? mimeType,
    String? subject,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            name: fileName,
            mimeType: mimeType ?? 'application/octet-stream',
          ),
        ],
        subject: subject,
      ),
    );
  }

  void dispose() {
    _disposed = true;
    _pendingFiles.clear();
    _incomingController.close();
  }
}
