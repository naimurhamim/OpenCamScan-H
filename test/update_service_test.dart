import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opencamscan/providers/update_provider.dart';
import 'package:opencamscan/services/update_service.dart';

void main() {
  group('UpdateService version comparison', () {
    test('compares semantic versions accurately', () {
      expect(UpdateService.isNewerVersion('v1.2.0', '1.0.0+1'), isTrue);
      expect(UpdateService.isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(UpdateService.isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(UpdateService.isNewerVersion('v1.0.0', '1.0.0+5'), isFalse);
      expect(UpdateService.isNewerVersion('0.9.9', '1.0.0'), isFalse);
    });

    test('selects universal then arm64-v8a then first APK asset', () {
      const fallback = 'https://github.com/naimurhamim/OpenCamScan-H/releases';
      final withUniversal = [
        {
          'name': 'app-arm64-v8a-release.apk',
          'browser_download_url': 'https://example.com/arm64.apk',
        },
        {
          'name': 'app-universal-release.apk',
          'browser_download_url': 'https://example.com/universal.apk',
        },
      ];
      expect(
        UpdateService.selectPreferredApkUrl(withUniversal, fallbackUrl: fallback),
        'https://example.com/universal.apk',
      );

      final withArm64 = [
        {
          'name': 'OpenCamScan-H-armeabi-v7a.apk',
          'browser_download_url': 'https://example.com/v7a.apk',
        },
        {
          'name': 'OpenCamScan-H-arm64-v8a.apk',
          'browser_download_url': 'https://example.com/arm64.apk',
        },
      ];
      expect(
        UpdateService.selectPreferredApkUrl(withArm64, fallbackUrl: fallback),
        'https://example.com/arm64.apk',
      );

      expect(
        UpdateService.selectPreferredApkUrl([
          {'name': 'notes.txt', 'browser_download_url': 'https://example.com/notes.txt'},
        ], fallbackUrl: fallback),
        fallback,
      );
    });

    test('prefers device ABI asset when supportedAbis is provided', () {
      const fallback = 'https://github.com/naimurhamim/OpenCamScan-H/releases';
      final splitAssets = [
        {
          'name': 'OpenCamScan-H-v1.0.1-arm64-v8a.apk',
          'browser_download_url': 'https://example.com/arm64.apk',
        },
        {
          'name': 'OpenCamScan-H-v1.0.1-armeabi-v7a.apk',
          'browser_download_url': 'https://example.com/v7a.apk',
        },
        {
          'name': 'OpenCamScan-H-v1.0.1-x86_64.apk',
          'browser_download_url': 'https://example.com/x86_64.apk',
        },
      ];

      expect(
        UpdateService.selectPreferredApkUrl(
          splitAssets,
          fallbackUrl: fallback,
          supportedAbis: const ['armeabi-v7a', 'armeabi'],
        ),
        'https://example.com/v7a.apk',
      );
      expect(
        UpdateService.selectPreferredApkUrl(
          splitAssets,
          fallbackUrl: fallback,
          supportedAbis: const ['x86_64'],
        ),
        'https://example.com/x86_64.apk',
      );
      expect(
        UpdateService.selectPreferredApkUrl(
          splitAssets,
          fallbackUrl: fallback,
          supportedAbis: const ['arm64-v8a'],
        ),
        'https://example.com/arm64.apk',
      );
    });
  });

  group('UpdateService payload parsing & fetch', () {
    test('parseReleasePayload returns info only for newer releases', () {
      final payload = jsonEncode({
        'tag_name': 'v1.1.0',
        'body': '## Highlights\n- Faster detection\n- Sharper scans',
        'html_url': 'https://github.com/naimurhamim/OpenCamScan-H/releases/tag/v1.1.0',
        'assets': [
          {
            'name': 'app-arm64-v8a-release.apk',
            'browser_download_url':
                'https://github.com/naimurhamim/OpenCamScan-H/releases/download/v1.1.0/app-arm64-v8a-release.apk',
          },
        ],
      });

      final info = UpdateService.parseReleasePayload(
        payload,
        currentVersion: '1.0.0',
      );
      expect(info, isNotNull);
      expect(info!.latestVersion, '1.1.0');
      expect(info.downloadUrl, endsWith('app-arm64-v8a-release.apk'));

      expect(
        UpdateService.parseReleasePayload(payload, currentVersion: '1.1.0'),
        isNull,
      );
    });

    test('fetchLatestUpdate queries naimurhamim/OpenCamScan-H releases API', () async {
      late Uri requestedUri;
      final client = MockClient((req) async {
        requestedUri = req.url;
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.3.0',
            'body': '- **Fixed** edge lock',
            'html_url': UpdateService.releasesUrl,
            'assets': const [],
          }),
          200,
        );
      });

      final info = await UpdateService.fetchLatestUpdate(
        client: client,
        currentVersionOverride: '1.0.0',
      );
      expect(requestedUri.toString(), UpdateService.latestApiUrl);
      expect(info, isNotNull);
      expect(info!.latestVersion, '1.3.0');
      expect(info.downloadUrl, UpdateService.releasesUrl);
    });

    test('parseReleaseNotes parses headings, bullets, numbered items, and inline styling', () {
      final blocks = UpdateService.parseReleaseNotes(
        '## Updates\n- **Crisp** PDFs\n1. Check `Settings`\nPlain note [link](https://example.com)',
      );
      expect(blocks, hasLength(4));
      expect(blocks[0].kind, ReleaseNoteKind.heading);
      expect(blocks[1].kind, ReleaseNoteKind.bullet);
      expect(blocks[1].segments.first.bold, isTrue);
      expect(blocks[2].kind, ReleaseNoteKind.numbered);
      expect(blocks[2].segments[1].code, isTrue);
      expect(blocks[3].kind, ReleaseNoteKind.paragraph);
      expect(blocks[3].segments.single.text, 'Plain note link');
    });
  });

  group('UpdateProvider state transitions', () {
    test('tracks silent check, banner dismissal, and markUpToDate', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v2.0.0',
            'body': 'Major upgrade',
            'html_url': UpdateService.releasesUrl,
            'assets': const [],
          }),
          200,
        );
      });

      final provider = UpdateProvider(
        httpClient: client,
        currentVersionOverride: '1.0.0',
        autoCheckOnStart: false,
      );
      expect(provider.hasUpdate, isFalse);
      expect(provider.showTopBanner, isFalse);

      await provider.checkSilently();
      expect(provider.hasUpdate, isTrue);
      expect(provider.showTopBanner, isTrue);
      expect(provider.shouldPromptUpdateDialog, isTrue);
      expect(provider.availableUpdate!.latestVersion, '2.0.0');

      provider.markUpdateDialogPrompted();
      expect(provider.shouldPromptUpdateDialog, isFalse);

      provider.dismissTopBanner();
      expect(provider.showTopBanner, isFalse);
      expect(provider.hasUpdate, isTrue);

      provider.markUpToDate();
      expect(provider.hasUpdate, isFalse);
      expect(provider.showTopBanner, isFalse);
      expect(provider.shouldPromptUpdateDialog, isFalse);
      provider.dispose();
    });
  });
}
