import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

class AppVersionInfo {
  const AppVersionInfo({
    required this.version,
    required this.buildNumber,
  });

  static const String _envAppVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '',
  );

  final String version;
  final String buildNumber;

  String get displayVersion =>
      buildNumber.isNotEmpty ? '$version+$buildNumber' : version;

  static Future<AppVersionInfo> load() async {
    if (_envAppVersion.isNotEmpty) {
      final parts = _envAppVersion.split('+');
      return AppVersionInfo(
        version: parts.first,
        buildNumber: parts.length > 1 ? parts[1] : '',
      );
    }

    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) {
        return AppVersionInfo(
          version: info.version,
          buildNumber: info.buildNumber,
        );
      }
    } catch (_) {
      // Fallback when platform channel is unavailable (e.g. unit/widget tests).
    }

    return const AppVersionInfo(version: '1.0.0', buildNumber: '1');
  }
}

class GitHubReleaseCheckResult {
  const GitHubReleaseCheckResult({
    required this.currentVersion,
    required this.latestTag,
    required this.releaseName,
    required this.releaseUrl,
    required this.hasUpdate,
    this.recommendedAssetName,
    this.recommendedAssetUrl,
    this.publishedAt,
  });

  final String currentVersion;
  final String latestTag;
  final String releaseName;
  final String releaseUrl;
  final bool hasUpdate;
  final String? recommendedAssetName;
  final String? recommendedAssetUrl;
  final DateTime? publishedAt;
}

class AppReleaseService {
  static const String repositorySlug = 'kiran-venugopal/TGramDrive';
  static const String releasesPageUrl =
      'https://github.com/$repositorySlug/releases';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/$repositorySlug/releases/latest';

  /// Compares two SemVer strings (ignoring leading `v` and `+build` metadata).
  /// Returns `< 0` if [a] < [b], `0` if equal, `> 0` if [a] > [b].
  static int compareSemVer(String a, String b) {
    final parsedA = _parseSemVer(a);
    final parsedB = _parseSemVer(b);

    for (var i = 0; i < 3; i++) {
      final diff = parsedA.core[i].compareTo(parsedB.core[i]);
      if (diff != 0) return diff;
    }

    if (parsedA.preRelease.isEmpty && parsedB.preRelease.isEmpty) return 0;
    if (parsedA.preRelease.isEmpty) return 1;
    if (parsedB.preRelease.isEmpty) return -1;

    final maxLen = parsedA.preRelease.length > parsedB.preRelease.length
        ? parsedA.preRelease.length
        : parsedB.preRelease.length;
    for (var i = 0; i < maxLen; i++) {
      if (i >= parsedA.preRelease.length) return -1;
      if (i >= parsedB.preRelease.length) return 1;
      final partA = parsedA.preRelease[i];
      final partB = parsedB.preRelease[i];
      final numA = int.tryParse(partA);
      final numB = int.tryParse(partB);
      if (numA != null && numB != null) {
        final diff = numA.compareTo(numB);
        if (diff != 0) return diff;
      } else if (numA != null) {
        return -1;
      } else if (numB != null) {
        return 1;
      } else {
        final diff = partA.compareTo(partB);
        if (diff != 0) return diff;
      }
    }
    return 0;
  }

  static ({List<int> core, List<String> preRelease}) _parseSemVer(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx != -1) {
      s = s.substring(0, plusIdx);
    }
    final dashIdx = s.indexOf('-');
    final coreStr = dashIdx == -1 ? s : s.substring(0, dashIdx);
    final preStr = dashIdx == -1 ? '' : s.substring(dashIdx + 1);

    final parts = coreStr.split('.');
    final core = List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
    final preRelease = preStr.isEmpty ? const <String>[] : preStr.split('.');
    return (core: core, preRelease: preRelease);
  }

  /// Returns true only when [rawUrl] uses HTTPS and points to the official
  /// GitHub repository release pages or GitHub release asset storage.
  static bool isTrustedReleaseUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host == 'github.com') {
      final path = uri.path.toLowerCase();
      final repoPrefix = '/${repositorySlug.toLowerCase()}/releases';
      return path == repoPrefix || path.startsWith('$repoPrefix/');
    }
    return host == 'objects.githubusercontent.com';
  }

  static Future<GitHubReleaseCheckResult> checkLatestRelease({
    http.Client? client,
    String? currentVersionOverride,
    TargetPlatform? platformOverride,
    bool? isWebOverride,
  }) async {
    final versionInfo = currentVersionOverride != null
        ? AppVersionInfo(version: currentVersionOverride, buildNumber: '')
        : await AppVersionInfo.load();

    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient.get(
        Uri.parse(latestReleaseApiUrl),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'TGramDrive-App',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        throw Exception('GitHub API returned HTTP ${response.statusCode}');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final latestTag = (data['tag_name'] as String? ?? '').trim();
      final releaseName = (data['name'] as String? ?? latestTag).trim();
      final rawReleaseUrl =
          (data['html_url'] as String? ?? releasesPageUrl).trim();
      final releaseUrl =
          isTrustedReleaseUrl(rawReleaseUrl) ? rawReleaseUrl : releasesPageUrl;
      final publishedAtRaw = data['published_at'] as String?;
      final publishedAt =
          publishedAtRaw != null ? DateTime.tryParse(publishedAtRaw) : null;

      final assets = (data['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);

      final recommended = _pickPlatformAsset(
        assets,
        platform: platformOverride ?? defaultTargetPlatform,
        isWeb: isWebOverride ?? kIsWeb,
      );

      final hasUpdate = latestTag.isNotEmpty &&
          compareSemVer(versionInfo.version, latestTag) < 0;

      return GitHubReleaseCheckResult(
        currentVersion: versionInfo.version,
        latestTag: latestTag,
        releaseName: releaseName,
        releaseUrl: releaseUrl,
        hasUpdate: hasUpdate,
        recommendedAssetName: recommended?.name,
        recommendedAssetUrl: recommended?.url,
        publishedAt: publishedAt,
      );
    } finally {
      if (ownedClient) {
        httpClient.close();
      }
    }
  }

  static ({String name, String url})? _pickPlatformAsset(
    List<Map<String, dynamic>> assets, {
    required TargetPlatform platform,
    required bool isWeb,
  }) {
    final preferredSuffixes = switch ((isWeb, platform)) {
      (true, _) => const ['-web.zip', '-web.tar.gz'],
      (false, TargetPlatform.android) => const [
          '-android-arm64-v8a.apk',
          '-android-universal.apk',
        ],
      (false, TargetPlatform.macOS) => const ['-macos.zip'],
      (false, TargetPlatform.linux) => const ['-linux-x64.tar.gz'],
      (false, TargetPlatform.windows) => const ['-windows-x64.zip'],
      (false, TargetPlatform.iOS) => const ['-ios-unsigned.ipa'],
      (false, _) => const <String>[],
    };

    for (final suffix in preferredSuffixes) {
      for (final asset in assets) {
        final name = asset['name'] as String?;
        final url = asset['browser_download_url'] as String?;
        if (name != null &&
            url != null &&
            name.endsWith(suffix) &&
            isTrustedReleaseUrl(url)) {
          return (name: name, url: url);
        }
      }
    }
    return null;
  }
}
