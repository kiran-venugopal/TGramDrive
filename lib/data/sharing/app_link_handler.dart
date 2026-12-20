import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/fs_node.dart';

enum AppLinkAction {
  openRoot,
  openFolder,
  openFile,
  openSection,
  search,
  upload,
  unknown,
}

class AppLinkTarget {
  const AppLinkTarget({
    required this.rawUri,
    required this.action,
    this.targetId,
    this.section,
    this.query,
    this.folderName,
  });

  final Uri rawUri;
  final AppLinkAction action;
  final String? targetId;
  final VirtualNavSection? section;
  final String? query;
  final String? folderName;

  static const String customScheme = 'tgramdrive';
  static const String appLinkHost = 'tgramdrive.app';

  static bool isSupportedUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == customScheme) return true;
    if (scheme == 'https' || scheme == 'http') {
      final host = uri.host.toLowerCase();
      return host == appLinkHost || host == 'www.$appLinkHost';
    }
    return false;
  }

  static AppLinkTarget? parse(String rawLink) {
    final trimmed = rawLink.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !isSupportedUri(uri)) return null;

    final scheme = uri.scheme.toLowerCase();
    final segments = <String>[];
    if (scheme == customScheme && uri.host.isNotEmpty) {
      segments.add(uri.host.toLowerCase());
    }
    for (final seg in uri.pathSegments) {
      if (seg.isNotEmpty) {
        segments.add(seg);
      }
    }

    if (segments.isEmpty) {
      return AppLinkTarget(rawUri: uri, action: AppLinkAction.openRoot);
    }

    final head = segments.first.toLowerCase();
    final second = segments.length > 1 ? segments[1] : null;

    switch (head) {
      case 'root':
      case 'folders':
      case 'home':
        return AppLinkTarget(rawUri: uri, action: AppLinkAction.openRoot);
      case 'folder':
        final folderId = second ?? uri.queryParameters['id'];
        if (folderId == null || folderId.isEmpty) {
          return AppLinkTarget(rawUri: uri, action: AppLinkAction.openRoot);
        }
        return AppLinkTarget(
          rawUri: uri,
          action: AppLinkAction.openFolder,
          targetId: folderId,
        );
      case 'file':
        final fileId = second ?? uri.queryParameters['id'];
        if (fileId == null || fileId.isEmpty) {
          return AppLinkTarget(rawUri: uri, action: AppLinkAction.unknown);
        }
        return AppLinkTarget(
          rawUri: uri,
          action: AppLinkAction.openFile,
          targetId: fileId,
        );
      case 'section':
        final sec = _parseSection(second ?? uri.queryParameters['name']);
        if (sec == null) {
          return AppLinkTarget(rawUri: uri, action: AppLinkAction.unknown);
        }
        return AppLinkTarget(
          rawUri: uri,
          action: AppLinkAction.openSection,
          section: sec,
        );
      case 'settings':
        return AppLinkTarget(
          rawUri: uri,
          action: AppLinkAction.openSection,
          section: VirtualNavSection.settings,
        );
      case 'search':
        final q = uri.queryParameters['q'] ?? second ?? '';
        return AppLinkTarget(
          rawUri: uri,
          action: AppLinkAction.search,
          query: q,
        );
      case 'upload':
        return AppLinkTarget(
          rawUri: uri,
          action: AppLinkAction.upload,
          targetId: uri.queryParameters['folderId'] ?? second,
          folderName: uri.queryParameters['folder'],
        );
      default:
        final directSection = _parseSection(head);
        if (directSection != null) {
          return AppLinkTarget(
            rawUri: uri,
            action: AppLinkAction.openSection,
            section: directSection,
          );
        }
        return AppLinkTarget(rawUri: uri, action: AppLinkAction.unknown);
    }
  }

  static VirtualNavSection? _parseSection(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    switch (raw.toLowerCase()) {
      case 'media':
        return VirtualNavSection.media;
      case 'myfolders':
      case 'my_folders':
      case 'folders':
        return VirtualNavSection.myFolders;
      case 'search':
        return VirtualNavSection.search;
      case 'all':
      case 'allfiles':
      case 'all_files':
        return VirtualNavSection.allFiles;
      case 'starred':
        return VirtualNavSection.starred;
      case 'recent':
        return VirtualNavSection.recent;
      case 'offline':
        return VirtualNavSection.offline;
      case 'trash':
        return VirtualNavSection.trash;
      case 'sources':
      case 'channels':
        return VirtualNavSection.sources;
      case 'settings':
        return VirtualNavSection.settings;
      default:
        return null;
    }
  }

  static Uri buildFolderUri(String? folderId, {bool universal = false}) {
    if (folderId == null || folderId.isEmpty) {
      return universal
          ? Uri.https(appLinkHost, '/folders')
          : Uri(scheme: customScheme, host: 'folders');
    }
    return universal
        ? Uri.https(appLinkHost, '/folder/$folderId')
        : Uri(scheme: customScheme, host: 'folder', pathSegments: [folderId]);
  }

  static Uri buildFileUri(String nodeId, {bool universal = false}) {
    return universal
        ? Uri.https(appLinkHost, '/file/$nodeId')
        : Uri(scheme: customScheme, host: 'file', pathSegments: [nodeId]);
  }

  static Uri buildSectionUri(VirtualNavSection section, {bool universal = false}) {
    return universal
        ? Uri.https(appLinkHost, '/section/${section.name}')
        : Uri(
            scheme: customScheme,
            host: 'section',
            pathSegments: [section.name],
          );
  }
}

/// Handles incoming App Links (`https://tgramdrive.app/...`) and custom URL
/// scheme deep links (`tgramdrive://...`) across Android, iOS, and macOS.
class AppLinkHandler {
  static const _channel = MethodChannel('com.tgramdrive/app_links');

  final _incomingController = StreamController<AppLinkTarget>.broadcast();
  final List<AppLinkTarget> _pendingLinks = [];
  bool _initialized = false;
  bool _disposed = false;

  Stream<AppLinkTarget> get incomingLinksStream => _incomingController.stream;

  bool get hasPendingLinks => _pendingLinks.isNotEmpty;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      _initialized = true;
      return;
    }
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onAppLink') {
        final raw = call.arguments?.toString();
        if (raw != null && raw.isNotEmpty) {
          _handleRawLink(raw);
        }
      }
    });

    try {
      final initial =
          await _channel.invokeMethod<List<dynamic>>('consumeAppLinks');
      if (initial != null && initial.isNotEmpty) {
        for (final item in initial) {
          final raw = item.toString();
          if (raw.isNotEmpty) {
            _handleRawLink(raw);
          }
        }
      }
    } catch (_) {
      // Safe fallback when native channel isn't registered (e.g. unit tests).
    }
  }

  List<AppLinkTarget> consumePendingLinks() {
    if (_pendingLinks.isEmpty) return const [];
    final copy = List<AppLinkTarget>.from(_pendingLinks);
    _pendingLinks.clear();
    return copy;
  }

  @visibleForTesting
  void simulateIncomingLink(String rawLink) {
    _handleRawLink(rawLink);
  }

  void _handleRawLink(String rawLink) {
    if (_disposed) return;
    final parsed = AppLinkTarget.parse(rawLink);
    if (parsed == null) return;
    if (_incomingController.hasListener) {
      _incomingController.add(parsed);
    } else {
      _pendingLinks.add(parsed);
    }
  }

  void dispose() {
    _disposed = true;
    _pendingLinks.clear();
    _incomingController.close();
  }
}
