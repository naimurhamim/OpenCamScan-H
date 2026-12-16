import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_tokens.dart';

/// Metadata describing a newer GitHub release available for installation.
@immutable
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.notes,
    required this.downloadUrl,
    required this.releasePageUrl,
  });

  final String currentVersion;
  final String latestVersion;
  final String notes;
  final String downloadUrl;
  final String releasePageUrl;
}

/// Thrown when the user cancels an in-app APK update download.
class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => 'Download cancelled';
}

/// Checks GitHub Releases for newer builds of OpenCamScan-H and installs updates in-app.
class UpdateService {
  static const String repoOwner = 'naimurhamim';
  static const String repoName = 'OpenCamScan-H';
  static const String repoUrl = 'https://github.com/$repoOwner/$repoName';
  static const String releasesUrl =
      'https://github.com/$repoOwner/$repoName/releases';
  static const String latestApiUrl =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
  static const MethodChannel _nativeChannel =
      MethodChannel('com.h.opencamscan/native_import');

  /// Queries Android `Build.SUPPORTED_ABIS` so split APK releases pick the device's native ABI first.
  static Future<List<String>> getSupportedAbis() async {
    try {
      final abis = await _nativeChannel.invokeListMethod<String>(
        'getSupportedAbis',
      );
      if (abis != null) return abis;
    } catch (_) {}
    return const [];
  }

  /// Parses a GitHub Releases payload and returns [AppUpdateInfo] only if
  /// the tagged version is newer than [currentVersion].
  @visibleForTesting
  static AppUpdateInfo? parseReleasePayload(
    String body, {
    required String currentVersion,
    List<String>? supportedAbis,
  }) {
    final data = jsonDecode(body) as Map<String, dynamic>;
    final rawTag = (data['tag_name'] ?? '0.0.0').toString();
    final latestVersion = rawTag.replaceFirst(RegExp(r'^[vV]'), '').trim();
    if (!isNewerVersion(latestVersion, currentVersion)) {
      return null;
    }

    final rawNotes = (data['body'] ?? '').toString().trim();
    final releaseNotes = rawNotes.isNotEmpty
        ? rawNotes
        : 'New improvements and fixes included.';
    final releasePageUrl = (data['html_url'] ?? releasesUrl).toString();

    final assets = data['assets'];
    final downloadUrl = assets is List
        ? selectPreferredApkUrl(
            assets,
            fallbackUrl: releasePageUrl,
            supportedAbis: supportedAbis,
          )
        : releasePageUrl;

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      notes: releaseNotes,
      downloadUrl: downloadUrl,
      releasePageUrl: releasePageUrl,
    );
  }

  /// Returns true when [url] points directly to a downloadable `.apk` asset.
  static bool isDirectApkUrl(String url) {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null) return false;
    return parsed.path.toLowerCase().endsWith('.apk');
  }

  /// Streams a release APK to [destination], reporting byte progress and cleaning up partial files on error/cancel.
  static Future<File> downloadApkToFile({
    required String url,
    required File destination,
    http.Client? client,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
    await destination.parent.create(recursive: true);
    final partFile = File('${destination.path}.part');
    if (partFile.existsSync()) {
      try {
        await partFile.delete();
      } catch (_) {}
    }

    IOSink? sink;
    var succeeded = false;
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..headers['Accept'] = 'application/octet-stream';
      final response = await httpClient
          .send(request)
          .timeout(const Duration(seconds: 30));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Download failed (HTTP ${response.statusCode})',
          uri: Uri.parse(url),
        );
      }

      final totalBytes = response.contentLength ?? -1;
      var receivedBytes = 0;
      onProgress?.call(0, totalBytes);

      sink = partFile.openWrite();
      await for (final chunk in response.stream) {
        if (isCancelled?.call() == true) {
          throw const DownloadCancelledException();
        }
        sink.add(chunk);
        receivedBytes += chunk.length;
        onProgress?.call(receivedBytes, totalBytes);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (isCancelled?.call() == true) {
        throw const DownloadCancelledException();
      }

      if (!partFile.existsSync() || partFile.lengthSync() == 0) {
        throw const FileSystemException('Downloaded APK file is empty');
      }

      if (destination.existsSync()) {
        await destination.delete();
      }
      await partFile.rename(destination.path);
      succeeded = true;
      return destination;
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (!succeeded && partFile.existsSync()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      if (ownedClient) {
        httpClient.close();
      }
    }
  }

  /// Launches Android's native Package Installer for [apkPath].
  /// Returns `'launched'`, `'needs_permission'`, or throws [PlatformException].
  static Future<String> installApk(String apkPath) async {
    final status = await _nativeChannel.invokeMethod<String>(
      'installApk',
      {'path': apkPath},
    );
    return status ?? 'launched';
  }

  /// Opens Android's "Install unknown apps" permission screen for OpenCamScan-H.
  static Future<void> openInstallPermissionSettings() async {
    try {
      await _nativeChannel.invokeMethod<bool>('openInstallPermissionSettings');
    } catch (_) {}
  }

  /// Selects the best APK URL across split/universal release assets, preferring
  /// the device's primary supported ABI when available.
  static String selectPreferredApkUrl(
    List<dynamic> assets, {
    required String fallbackUrl,
    List<String>? supportedAbis,
  }) {
    final apkEntries = <({String url, String combined})>[];
    String? universalUrl;
    String? arm64Url;
    String? firstApkUrl;

    for (final asset in assets) {
      if (asset is! Map) continue;
      final url = asset['browser_download_url']?.toString().trim() ?? '';
      if (url.isEmpty) continue;
      final name = asset['name']?.toString().trim() ?? '';
      final urlPath = Uri.tryParse(url)?.path.toLowerCase() ?? '';
      final isApk = urlPath.endsWith('.apk') || name.toLowerCase().endsWith('.apk');
      if (!isApk) continue;

      final combined = '$name $url'.toLowerCase();
      apkEntries.add((url: url, combined: combined));
      firstApkUrl ??= url;
      if (combined.contains('universal')) {
        universalUrl ??= url;
      } else if (combined.contains('arm64-v8a') || combined.contains('arm64')) {
        arm64Url ??= url;
      }
    }

    if (supportedAbis != null && supportedAbis.isNotEmpty) {
      for (final rawAbi in supportedAbis) {
        final abi = rawAbi.trim().toLowerCase();
        if (abi.isEmpty) continue;
        for (final entry in apkEntries) {
          if (entry.combined.contains(abi)) {
            return entry.url;
          }
        }
      }
    }

    return universalUrl ?? arm64Url ?? firstApkUrl ?? fallbackUrl;
  }

  /// Silently checks GitHub Releases on launch and returns info only if a newer version exists.
  static Future<AppUpdateInfo?> fetchLatestUpdate({
    http.Client? client,
    String? currentVersionOverride,
  }) async {
    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
    final currentVersion =
        currentVersionOverride ?? await getCurrentVersion();

    try {
      final response = await httpClient
          .get(
            Uri.parse(latestApiUrl),
            headers: const {'Accept': 'application/vnd.github.v3+json'},
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) return null;
      final abis = await getSupportedAbis();
      return parseReleasePayload(
        response.body,
        currentVersion: currentVersion,
        supportedAbis: abis,
      );
    } catch (_) {
      return null;
    } finally {
      if (ownedClient) {
        httpClient.close();
      }
    }
  }

  static Future<void> showUpdateAvailableDialog(
    BuildContext context,
    AppUpdateInfo info,
  ) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: colors.glassBorder),
        ),
        title: Row(
          children: [
            Icon(Icons.system_update_rounded, color: colors.primary),
            const SizedBox(width: AppSpacing.sm),
            const Expanded(child: Text('Update Available')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Installed: v${info.currentVersion}  •  Latest: v${info.latestVersion}',
                style: textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Release Notes',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              _ReleaseNotesView(markdown: info.notes),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Later'),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              if (!kIsWeb &&
                  Platform.isAndroid &&
                  isDirectApkUrl(info.downloadUrl)) {
                if (context.mounted) {
                  await showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => _ApkDownloadAndInstallDialog(info: info),
                  );
                }
                return;
              }
              final uri = Uri.tryParse(info.downloadUrl);
              if (uri != null) {
                try {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                } catch (_) {}
              }
            },
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Update Now'),
          ),
        ],
      ),
    );
  }

  /// Compares two semantic version strings (e.g. "v1.2.0" vs "1.0.0+1").
  static bool isNewerVersion(String latestRaw, String currentRaw) {
    final latestParts = _parseVersionParts(latestRaw);
    final currentParts = _parseVersionParts(currentRaw);
    final maxLen = latestParts.length > currentParts.length
        ? latestParts.length
        : currentParts.length;

    for (var i = 0; i < maxLen; i++) {
      final l = i < latestParts.length ? latestParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  static List<int> _parseVersionParts(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    cleaned = cleaned.split('+').first.split('-').first;
    if (cleaned.isEmpty) return const [0];
    return cleaned
        .split('.')
        .map((segment) => int.tryParse(segment.trim()) ?? 0)
        .toList();
  }

  static Future<String> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.trim().isNotEmpty) {
        return info.version.trim();
      }
    } catch (_) {
      // Fallback when platform channel is unavailable (e.g., widget tests).
    }
    return '1.0.3';
  }

  static Future<void> checkForUpdate(
    BuildContext context, {
    http.Client? client,
    VoidCallback? onUpToDate,
    ValueChanged<AppUpdateInfo>? onUpdateFound,
  }) async {
    final colors = context.appColors;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: colors.glassBorder),
        ),
        content: const Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
            SizedBox(width: 16),
            Expanded(child: Text('Checking for updates...')),
          ],
        ),
      ),
    );

    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
    final currentVersion = await getCurrentVersion();

    try {
      final response = await httpClient
          .get(
            Uri.parse(latestApiUrl),
            headers: const {'Accept': 'application/vnd.github.v3+json'},
          )
          .timeout(const Duration(seconds: 15));

      final abis = response.statusCode == 200
          ? await getSupportedAbis()
          : const <String>[];

      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      if (response.statusCode == 200) {
        final info = parseReleasePayload(
          response.body,
          currentVersion: currentVersion,
          supportedAbis: abis,
        );

        if (info != null) {
          onUpdateFound?.call(info);
          await showUpdateAvailableDialog(context, info);
        } else {
          onUpToDate?.call();
          await _showInfoDialog(
            context,
            title: 'Up to Date',
            message:
                'You are running the latest version of OpenCamScan-H (v$currentVersion).',
            icon: Icons.verified_rounded,
          );
        }
      } else if (response.statusCode == 404) {
        onUpToDate?.call();
        await _showInfoDialog(
          context,
          title: 'Up to Date',
          message:
              'You are running OpenCamScan-H v$currentVersion. No GitHub releases have been published yet.',
          icon: Icons.verified_outlined,
        );
      } else {
        await _showInfoDialog(
          context,
          title: 'Update Check Failed',
          message:
              'Could not reach GitHub Releases (HTTP ${response.statusCode}).',
          icon: Icons.cloud_off_rounded,
        );
      }
    } catch (_) {
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      await _showInfoDialog(
        context,
        title: 'Network Error',
        message:
            'Unable to check for updates right now. Please check your internet connection.',
        icon: Icons.wifi_off_rounded,
      );
    } finally {
      if (ownedClient) {
        httpClient.close();
      }
    }
  }

  static Future<void> _showInfoDialog(
    BuildContext context, {
    required String title,
    required String message,
    required IconData icon,
  }) {
    final colors = context.appColors;
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: colors.glassBorder),
        ),
        title: Row(
          children: [
            Icon(icon, color: colors.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(title)),
          ],
        ),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  /// Parses GitHub release Markdown notes into clean styled blocks without raw syntax symbols.
  static List<ReleaseNoteBlock> parseReleaseNotes(String markdown) {
    final blocks = <ReleaseNoteBlock>[];
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    var inCodeFence = false;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.startsWith('```')) {
        inCodeFence = !inCodeFence;
        continue;
      }
      if (inCodeFence) {
        if (line.isNotEmpty) {
          blocks.add(
            ReleaseNoteBlock(
              kind: ReleaseNoteKind.paragraph,
              segments: [ReleaseNoteSegment(line, code: true)],
            ),
          );
        }
        continue;
      }
      if (line.isEmpty) continue;
      if (RegExp(r'^[-*_]{3,}$').hasMatch(line)) continue;

      final headingMatch = RegExp(r'^#{1,6}\s+(.*)$').firstMatch(line);
      if (headingMatch != null) {
        final content = headingMatch.group(1)!.trim();
        if (content.isNotEmpty) {
          blocks.add(
            ReleaseNoteBlock(
              kind: ReleaseNoteKind.heading,
              segments: _parseInlineSegments(content),
            ),
          );
        }
        continue;
      }

      final bulletMatch = RegExp(r'^(?:[-*+•])\s+(.*)$').firstMatch(line);
      if (bulletMatch != null) {
        final content = bulletMatch.group(1)!.trim();
        if (content.isNotEmpty) {
          blocks.add(
            ReleaseNoteBlock(
              kind: ReleaseNoteKind.bullet,
              segments: _parseInlineSegments(content),
            ),
          );
        }
        continue;
      }

      final numberedMatch = RegExp(r'^(\d+\.)\s+(.*)$').firstMatch(line);
      if (numberedMatch != null) {
        final marker = numberedMatch.group(1)!;
        final content = numberedMatch.group(2)!.trim();
        if (content.isNotEmpty) {
          blocks.add(
            ReleaseNoteBlock(
              kind: ReleaseNoteKind.numbered,
              marker: marker,
              segments: _parseInlineSegments(content),
            ),
          );
        }
        continue;
      }

      blocks.add(
        ReleaseNoteBlock(
          kind: ReleaseNoteKind.paragraph,
          segments: _parseInlineSegments(line),
        ),
      );
    }

    return blocks;
  }

  static List<ReleaseNoteSegment> _parseInlineSegments(String input) {
    final withLinksCleaned = input.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (m) => m.group(1) ?? '',
    );

    final segments = <ReleaseNoteSegment>[];
    final tokenRegex = RegExp(
      r'(\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`|\*([^*]+?)\*)',
    );
    var cursor = 0;

    for (final match in tokenRegex.allMatches(withLinksCleaned)) {
      if (match.start > cursor) {
        segments.add(
          ReleaseNoteSegment(withLinksCleaned.substring(cursor, match.start)),
        );
      }
      if (match.group(2) != null) {
        segments.add(ReleaseNoteSegment(match.group(2)!, bold: true));
      } else if (match.group(3) != null) {
        segments.add(ReleaseNoteSegment(match.group(3)!, bold: true));
      } else if (match.group(4) != null) {
        segments.add(ReleaseNoteSegment(match.group(4)!, code: true));
      } else if (match.group(5) != null) {
        segments.add(ReleaseNoteSegment(match.group(5)!, italic: true));
      }
      cursor = match.end;
    }

    if (cursor < withLinksCleaned.length) {
      segments.add(ReleaseNoteSegment(withLinksCleaned.substring(cursor)));
    }

    return segments.isEmpty ? [ReleaseNoteSegment(withLinksCleaned)] : segments;
  }
}

enum ReleaseNoteKind { heading, bullet, numbered, paragraph }

@immutable
class ReleaseNoteSegment {
  const ReleaseNoteSegment(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool code;
}

@immutable
class ReleaseNoteBlock {
  const ReleaseNoteBlock({
    required this.kind,
    required this.segments,
    this.marker,
  });

  final ReleaseNoteKind kind;
  final List<ReleaseNoteSegment> segments;
  final String? marker;
}

class _ReleaseNotesView extends StatelessWidget {
  const _ReleaseNotesView({required this.markdown});

  final String markdown;

  @override
  Widget build(BuildContext context) {
    final blocks = UpdateService.parseReleaseNotes(markdown);
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    if (blocks.isEmpty) {
      return Text(
        'Bug fixes and performance improvements.',
        style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++)
          _buildBlock(blocks[i], colors, textTheme, isFirst: i == 0),
      ],
    );
  }

  Widget _buildBlock(
    ReleaseNoteBlock block,
    AppColors colors,
    TextTheme textTheme, {
    required bool isFirst,
  }) {
    final baseStyle = (block.kind == ReleaseNoteKind.heading
            ? textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              )
            : textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.4,
              )) ??
        const TextStyle(fontSize: 13);

    final rich = Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          for (final seg in block.segments)
            TextSpan(
              text: seg.text,
              style: TextStyle(
                fontWeight: seg.bold ? FontWeight.w700 : null,
                fontStyle: seg.italic ? FontStyle.italic : null,
                fontFamily: seg.code ? 'monospace' : null,
                color: (seg.bold || seg.code) ? colors.textPrimary : null,
                backgroundColor: seg.code ? colors.surfaceSubtle : null,
              ),
            ),
        ],
      ),
    );

    if (block.kind == ReleaseNoteKind.heading) {
      return Padding(
        padding: EdgeInsets.only(top: isFirst ? 0 : AppSpacing.sm, bottom: 4),
        child: rich,
      );
    }

    if (block.kind == ReleaseNoteKind.bullet ||
        block.kind == ReleaseNoteKind.numbered) {
      final prefix =
          block.kind == ReleaseNoteKind.bullet ? '•' : (block.marker ?? '•');
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: block.kind == ReleaseNoteKind.bullet ? 14 : 22,
              child: Text(
                prefix,
                style: baseStyle.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(child: rich),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: rich,
    );
  }
}

enum _ApkUpdateStage { downloading, installing, needsPermission, error }

class _ApkDownloadAndInstallDialog extends StatefulWidget {
  const _ApkDownloadAndInstallDialog({required this.info});

  final AppUpdateInfo info;

  @override
  State<_ApkDownloadAndInstallDialog> createState() =>
      _ApkDownloadAndInstallDialogState();
}

class _ApkDownloadAndInstallDialogState
    extends State<_ApkDownloadAndInstallDialog> {
  _ApkUpdateStage _stage = _ApkUpdateStage.downloading;
  int _receivedBytes = 0;
  int _totalBytes = -1;
  String? _downloadedApkPath;
  String? _errorMessage;
  bool _cancelled = false;
  http.Client? _client;
  DateTime _lastProgressPaint = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    unawaited(_startDownload());
  }

  @override
  void dispose() {
    _cancelled = true;
    _client?.close();
    _client = null;
    super.dispose();
  }

  Future<void> _cleanStaleUpdates(Directory cacheDir) async {
    try {
      if (!cacheDir.existsSync()) return;
      await for (final entity in cacheDir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _startDownload() async {
    _cancelled = false;
    _client?.close();
    final client = http.Client();
    _client = client;

    if (mounted) {
      setState(() {
        _stage = _ApkUpdateStage.downloading;
        _receivedBytes = 0;
        _totalBytes = -1;
        _errorMessage = null;
      });
    }

    try {
      final tmpDir = await getTemporaryDirectory();
      final updatesDir = Directory(
        '${tmpDir.path}${Platform.pathSeparator}apk_updates',
      );
      await updatesDir.create(recursive: true);
      await _cleanStaleUpdates(updatesDir);

      final safeVersion =
          widget.info.latestVersion.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
      final destFile = File(
        '${updatesDir.path}${Platform.pathSeparator}OpenCamScan-H-v$safeVersion.apk',
      );

      final downloaded = await UpdateService.downloadApkToFile(
        url: widget.info.downloadUrl,
        destination: destFile,
        client: client,
        isCancelled: () => _cancelled,
        onProgress: (received, total) {
          if (!mounted || _cancelled) return;
          final now = DateTime.now();
          if (received != total &&
              now.difference(_lastProgressPaint).inMilliseconds < 65) {
            return;
          }
          _lastProgressPaint = now;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );

      if (!mounted || _cancelled) return;
      _downloadedApkPath = downloaded.path;
      await _triggerInstall();
    } on DownloadCancelledException {
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (_cancelled) {
        if (mounted) {
          Navigator.of(context).pop();
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _stage = _ApkUpdateStage.error;
        _errorMessage =
            'Could not download or start the installer. You can retry or download via browser.\n($e)';
      });
    } finally {
      client.close();
      if (identical(_client, client)) {
        _client = null;
      }
    }
  }

  Future<void> _triggerInstall() async {
    final path = _downloadedApkPath;
    if (path == null) return;
    if (mounted) {
      setState(() => _stage = _ApkUpdateStage.installing);
    }
    try {
      final status = await UpdateService.installApk(path);
      if (!mounted) return;
      if (status == 'needs_permission') {
        setState(() => _stage = _ApkUpdateStage.needsPermission);
        return;
      }
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _ApkUpdateStage.error;
        _errorMessage = 'Failed to open Android installer: $e';
      });
    }
  }

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final hasTotal = _totalBytes > 0;
    final progress =
        hasTotal ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;
    final percentText =
        progress != null ? '${(progress * 100).round()}%' : null;
    final sizeText = hasTotal
        ? '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)} MB'
        : '${_formatMb(_receivedBytes)} MB downloaded';

    return PopScope(
      canPop: _stage != _ApkUpdateStage.downloading &&
          _stage != _ApkUpdateStage.installing,
      child: AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: colors.glassBorder),
        ),
        title: Row(
          children: [
            Icon(
              switch (_stage) {
                _ApkUpdateStage.downloading ||
                _ApkUpdateStage.installing =>
                  Icons.downloading_rounded,
                _ApkUpdateStage.needsPermission => Icons.security_update_good_rounded,
                _ApkUpdateStage.error => Icons.error_outline_rounded,
              },
              color: _stage == _ApkUpdateStage.error
                  ? colors.danger
                  : colors.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                switch (_stage) {
                  _ApkUpdateStage.downloading =>
                    'Downloading v${widget.info.latestVersion}',
                  _ApkUpdateStage.installing => 'Launching Installer...',
                  _ApkUpdateStage.needsPermission => 'Allow App Installs',
                  _ApkUpdateStage.error => 'Update Failed',
                },
              ),
            ),
          ],
        ),
        content: switch (_stage) {
          _ApkUpdateStage.downloading || _ApkUpdateStage.installing => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  value: _stage == _ApkUpdateStage.installing ? null : progress,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  minHeight: 7,
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _stage == _ApkUpdateStage.installing
                            ? 'Preparing Android package installer...'
                            : sizeText,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                    if (percentText != null &&
                        _stage == _ApkUpdateStage.downloading)
                      Text(
                        percentText,
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          _ApkUpdateStage.needsPermission => Text(
              'Android needs permission for OpenCamScan-H to install updates directly. Tap Open Settings, allow installing apps, then tap Install Now.',
              style: textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.45,
              ),
            ),
          _ApkUpdateStage.error => Text(
              _errorMessage ?? 'Unable to complete update.',
              style: textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.4,
              ),
            ),
        },
        actions: switch (_stage) {
          _ApkUpdateStage.downloading => [
              TextButton(
                onPressed: () {
                  _cancelled = true;
                  _client?.close();
                },
                child: const Text('Cancel'),
              ),
            ],
          _ApkUpdateStage.installing => const [],
          _ApkUpdateStage.needsPermission => [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              OutlinedButton(
                onPressed: () => unawaited(
                  UpdateService.openInstallPermissionSettings(),
                ),
                child: const Text('Open Settings'),
              ),
              FilledButton(
                onPressed: () => unawaited(_triggerInstall()),
                child: const Text('Install Now'),
              ),
            ],
          _ApkUpdateStage.error => [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
              TextButton(
                onPressed: () async {
                  final uri = Uri.tryParse(widget.info.downloadUrl);
                  if (uri != null) {
                    try {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    } catch (_) {}
                  }
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                },
                child: const Text('Open in Browser'),
              ),
              FilledButton(
                onPressed: () => unawaited(_startDownload()),
                child: const Text('Retry'),
              ),
            ],
        },
      ),
    );
  }
}
