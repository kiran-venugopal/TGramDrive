import 'package:flutter/foundation.dart';

import 'share_handler_native.dart'
    if (dart.library.js_interop) 'share_handler_web.dart' as impl;

/// Handles incoming OS Share Sheet payloads (Android ACTION_SEND / SEND_MULTIPLE,
/// iOS/macOS Open-In file URLs) and outgoing "Share / Open In" exports (FR-4.7).
class ShareHandler {
  final impl.PlatformShareHandler _inner = impl.PlatformShareHandler();

  Stream<List<String>> get incomingFilesStream => _inner.incomingFilesStream;
  bool get hasPendingFiles => _inner.hasPendingFiles;

  Future<void> initialize() => _inner.initialize();

  /// Drains any files received before the workspace UI attached (cold start,
  /// biometric lock, login, or onboarding).
  List<String> consumePendingFiles() => _inner.consumePendingFiles();

  @visibleForTesting
  void simulateIncomingFiles(List<String> paths) =>
      _inner.simulateIncomingFiles(paths);

  Future<void> shareLocalFile(String path, {String? subject}) =>
      _inner.shareLocalFile(path, subject: subject);

  Future<void> shareBytes(
    Uint8List bytes, {
    required String fileName,
    String? mimeType,
    String? subject,
  }) =>
      _inner.shareBytes(
        bytes,
        fileName: fileName,
        mimeType: mimeType,
        subject: subject,
      );

  void dispose() => _inner.dispose();
}
