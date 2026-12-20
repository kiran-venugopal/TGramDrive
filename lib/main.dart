import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'app/app.dart';
import 'core/utils/app_logger.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.instance.installGlobalHooks();
  try {
    MediaKit.ensureInitialized();
  } catch (e, st) {
    // Graceful fallback if libmpv isn't initialized in headless test environments
    AppLogger.instance.warn('MediaKit', 'Initialization skipped: $e');
    AppLogger.instance.error('MediaKit', e, st);
  }
  runApp(const ProviderScope(child: TGramDriveApp()));
}
