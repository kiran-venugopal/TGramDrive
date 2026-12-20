import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_release_service.dart';
import '../platform/platform_bridge.dart';
import 'app_logger.dart';

class DiagnosticLogActions {
  static Future<String> buildReport() async {
    final versionInfo = await AppVersionInfo.load();
    return AppLogger.instance.formatReport(
      appVersion: versionInfo.displayVersion,
      platformLabel: getPlatformOsLabel(),
    );
  }

  static Future<void> exportToFile(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final versionInfo = await AppVersionInfo.load();
      final bytes = AppLogger.instance.exportBytes(
        appVersion: versionInfo.displayVersion,
        platformLabel: getPlatformOsLabel(),
      );
      final saved = await savePlatformBytes(
        fileName: AppLogger.instance.suggestedFileName(),
        bytes: bytes,
        mimeType: 'text/plain',
      );
      if (saved) {
        messenger?.showSnackBar(
          const SnackBar(content: Text('Diagnostic logs exported.')),
        );
      }
    } catch (e, st) {
      AppLogger.instance.error('LogExport', e, st);
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not export logs: $e')),
      );
    }
  }

  static Future<void> copyToClipboard(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final report = await buildReport();
    await Clipboard.setData(ClipboardData(text: report));
    messenger?.showSnackBar(
      const SnackBar(content: Text('Diagnostic logs copied to clipboard.')),
    );
  }
}
