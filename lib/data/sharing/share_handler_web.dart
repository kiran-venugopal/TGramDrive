import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

class PlatformShareHandler {
  final _incomingController = StreamController<List<String>>.broadcast();
  final List<String> _pendingFiles = [];
  bool _disposed = false;

  Stream<List<String>> get incomingFilesStream => _incomingController.stream;
  bool get hasPendingFiles => _pendingFiles.isNotEmpty;

  Future<void> initialize() async {}

  List<String> consumePendingFiles() {
    if (_pendingFiles.isEmpty) return const [];
    final copy = List<String>.from(_pendingFiles);
    _pendingFiles.clear();
    return copy;
  }

  void simulateIncomingFiles(List<String> paths) {
    if (_disposed) return;
    final cleaned = paths.where((p) => p.isNotEmpty).toList();
    if (cleaned.isEmpty) return;
    if (_incomingController.hasListener) {
      _incomingController.add(cleaned);
    } else {
      _pendingFiles.addAll(cleaned);
    }
  }

  Future<void> shareLocalFile(String path, {String? subject}) async {}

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
