import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tgramdrive/core/config/app_release_service.dart';

void main() {
  group('AppReleaseService', () {
    test('compareSemVer compares core versions and prereleases accurately', () {
      expect(AppReleaseService.compareSemVer('1.0.0', 'v1.0.1'), lessThan(0));
      expect(AppReleaseService.compareSemVer('v1.0.1+5', '1.0.1'), equals(0));
      expect(AppReleaseService.compareSemVer('1.2.0', '1.1.9'), greaterThan(0));
      expect(
        AppReleaseService.compareSemVer('1.0.0-beta.1', '1.0.0'),
        lessThan(0),
      );
      expect(
        AppReleaseService.compareSemVer('1.0.0-beta.2', '1.0.0-beta.1'),
        greaterThan(0),
      );
    });

    test('checkLatestRelease detects updates and selects platform asset',
        () async {
      final mockClient = MockClient((request) async {
        expect(request.url.toString(), AppReleaseService.latestReleaseApiUrl);
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.2.0',
            'name': 'TGramDrive v1.2.0',
            'html_url':
                'https://github.com/kiran-venugopal/TGramDrive/releases/tag/v1.2.0',
            'published_at': '2026-12-20T10:00:00Z',
            'assets': [
              {
                'name': 'tgramdrive-v1.2.0-android-universal.apk',
                'browser_download_url':
                    'https://example.com/tgramdrive-v1.2.0-android-universal.apk',
              },
              {
                'name': 'tgramdrive-v1.2.0-android-arm64-v8a.apk',
                'browser_download_url':
                    'https://example.com/tgramdrive-v1.2.0-android-arm64-v8a.apk',
              },
              {
                'name': 'tgramdrive-v1.2.0-macos.zip',
                'browser_download_url':
                    'https://example.com/tgramdrive-v1.2.0-macos.zip',
              },
            ],
          }),
          200,
        );
      });

      final androidResult = await AppReleaseService.checkLatestRelease(
        client: mockClient,
        currentVersionOverride: '1.0.0',
        platformOverride: TargetPlatform.android,
        isWebOverride: false,
      );

      expect(androidResult.hasUpdate, isTrue);
      expect(androidResult.latestTag, 'v1.2.0');
      expect(
        androidResult.recommendedAssetName,
        'tgramdrive-v1.2.0-android-arm64-v8a.apk',
      );

      final macResult = await AppReleaseService.checkLatestRelease(
        client: mockClient,
        currentVersionOverride: '1.2.0',
        platformOverride: TargetPlatform.macOS,
        isWebOverride: false,
      );

      expect(macResult.hasUpdate, isFalse);
      expect(macResult.recommendedAssetName, 'tgramdrive-v1.2.0-macos.zip');
    });

    test('checkLatestRelease throws on non-200 status', () async {
      final mockClient = MockClient(
        (_) async => http.Response('rate limit exceeded', 403),
      );

      expect(
        () => AppReleaseService.checkLatestRelease(
          client: mockClient,
          currentVersionOverride: '1.0.0',
        ),
        throwsException,
      );
    });
  });
}
