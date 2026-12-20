import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

enum AppLogLevel { info, warning, error }

class AppLogEntry {
  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.stackTrace,
  });

  final DateTime timestamp;
  final AppLogLevel level;
  final String tag;
  final String message;
  final StackTrace? stackTrace;

  String formatLine() {
    final ts = timestamp.toUtc().toIso8601String();
    final lvl = level.name.toUpperCase();
    final base = '[$ts] [$lvl] [$tag] $message';
    if (stackTrace == null) return base;
    final trimmed = stackTrace.toString().trimRight();
    if (trimmed.isEmpty) return base;
    return '$base\n$trimmed';
  }
}

/// Bounded in-memory diagnostic logger (no external network calls).
/// Hooks Flutter framework errors, uncaught async errors, and `debugPrint`
/// so users can export diagnostic logs on any platform.
class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();
  static const int maxEntries = 500;

  final ListQueue<AppLogEntry> _entries = ListQueue<AppLogEntry>();
  bool _hooksInstalled = false;
  bool _loggingToDebugPrint = false;

  List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_entries);

  int get errorCount =>
      _entries.where((e) => e.level == AppLogLevel.error).length;

  void installGlobalHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;

    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.isNotEmpty && !_loggingToDebugPrint) {
        final lower = message.toLowerCase();
        final level = (lower.contains('error') ||
                lower.contains('exception') ||
                lower.contains('failed'))
            ? AppLogLevel.warning
            : AppLogLevel.info;
        _append(AppLogEntry(
          timestamp: DateTime.now(),
          level: level,
          tag: 'flutter',
          message: message,
        ));
      }
      previousDebugPrint(message, wrapWidth: wrapWidth);
    };

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      error('FlutterError', details.exception, details.stack);
      previousFlutterError?.call(details);
    };

    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object err, StackTrace stack) {
      error('UncaughtAsync', err, stack);
      if (previousPlatformError != null) {
        return previousPlatformError(err, stack);
      }
      return false;
    };
  }

  void info(String tag, String message) {
    _appendAndPrint(AppLogLevel.info, tag, message);
  }

  void warn(String tag, String message) {
    _appendAndPrint(AppLogLevel.warning, tag, message);
  }

  void error(String tag, Object err, [StackTrace? stackTrace]) {
    _appendAndPrint(AppLogLevel.error, tag, err.toString(), stackTrace);
  }

  void _appendAndPrint(
    AppLogLevel level,
    String tag,
    String message, [
    StackTrace? stackTrace,
  ]) {
    _append(AppLogEntry(
      timestamp: DateTime.now(),
      level: level,
      tag: tag,
      message: message,
      stackTrace: stackTrace,
    ));
    _loggingToDebugPrint = true;
    try {
      debugPrint('[$tag] $message');
    } finally {
      _loggingToDebugPrint = false;
    }
  }

  void _append(AppLogEntry entry) {
    if (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(entry);
  }

  void clear() => _entries.clear();

  String suggestedFileName([DateTime? now]) {
    final t = (now ?? DateTime.now()).toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'tgramdrive-logs-'
        '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.txt';
  }

  String formatReport({String? appVersion, String? platformLabel}) {
    final buf = StringBuffer()
      ..writeln('=== TGramDrive Diagnostic Logs ===')
      ..writeln('Generated (UTC): ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln('App Version: ${appVersion ?? 'unknown'}')
      ..writeln('Platform: ${platformLabel ?? 'unknown'}')
      ..writeln('Entries: ${_entries.length} (Errors: $errorCount)')
      ..writeln('==================================');

    if (_entries.isEmpty) {
      buf.writeln('(No diagnostic events recorded yet.)');
    } else {
      for (final entry in _entries) {
        buf.writeln(entry.formatLine());
      }
    }
    return buf.toString();
  }

  Uint8List exportBytes({String? appVersion, String? platformLabel}) {
    final text = formatReport(
      appVersion: appVersion,
      platformLabel: platformLabel,
    );
    return Uint8List.fromList(utf8.encode(text));
  }
}
