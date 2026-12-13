import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_document.dart';
import '../models/scan_page.dart';
import '../scanner/scanner_engine.dart';
import 'storage_service.dart';

/// A single local file staged from Android Share or SAF bulk picker.
class ImportCandidate {
  const ImportCandidate({
    required this.path,
    required this.name,
    required this.mimeType,
    this.lastModified,
  });

  factory ImportCandidate.fromNativeMap(Map<Object?, Object?> raw) {
    final lmMs = (raw['lastModified'] as num?)?.toInt() ?? 0;
    return ImportCandidate(
      path: raw['path']! as String,
      name: raw['name']! as String,
      mimeType: (raw['mimeType'] as String?) ?? '',
      lastModified: lmMs > 0 ? DateTime.fromMillisecondsSinceEpoch(lmMs) : null,
    );
  }

  final String path;
  final String name;
  final String mimeType;
  final DateTime? lastModified;

  bool get isPdf =>
      mimeType.toLowerCase() == 'application/pdf' ||
      name.toLowerCase().endsWith('.pdf');
}

/// Logical document group derived from one PDF or a multi-page image batch.
class ImportGroup {
  const ImportGroup({
    required this.title,
    required this.timestamp,
    required this.isPdf,
    required this.files,
  });

  final String title;
  final DateTime timestamp;
  final bool isPdf;
  final List<ImportCandidate> files;
}

String _stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// Parses CamScanner-style timestamps (e.g. `CamScanner 07-09-2026 14.57_2.jpg`
/// or `CamScanner 10-12-2026 13.05.pdf`) and ISO dates from [fileName].
DateTime parseCamScannerDate(String fileName, {DateTime? fallback}) {
  final base = _stripExtension(fileName);

  // MM-DD-YYYY HH.mm(.ss) (or DD-MM-YYYY when first group > 12)
  final dmy = RegExp(
    r'(\d{2})-(\d{2})-(\d{4})[ _](\d{2})[.:](\d{2})(?:[.:](\d{2}))?',
  ).firstMatch(base);
  if (dmy != null) {
    final g1 = int.parse(dmy.group(1)!);
    final g2 = int.parse(dmy.group(2)!);
    final year = int.parse(dmy.group(3)!);
    final hour = int.parse(dmy.group(4)!);
    final minute = int.parse(dmy.group(5)!);
    final sec = dmy.group(6) != null ? int.parse(dmy.group(6)!) : 0;

    int? month;
    int? day;
    if (g1 >= 1 && g1 <= 12 && g2 >= 1 && g2 <= 31) {
      month = g1;
      day = g2;
    } else if (g1 > 12 && g1 <= 31 && g2 >= 1 && g2 <= 12) {
      day = g1;
      month = g2;
    }
    if (month != null &&
        day != null &&
        hour >= 0 &&
        hour <= 23 &&
        minute >= 0 &&
        minute <= 59 &&
        sec >= 0 &&
        sec <= 59) {
      return DateTime(year, month, day, hour, minute, sec);
    }
  }

  // YYYY-MM-DD HH.mm(.ss)
  final ymd = RegExp(
    r'(\d{4})-(\d{2})-(\d{2})[ _](\d{2})[.:](\d{2})(?:[.:](\d{2}))?',
  ).firstMatch(base);
  if (ymd != null) {
    final year = int.parse(ymd.group(1)!);
    final month = int.parse(ymd.group(2)!);
    final day = int.parse(ymd.group(3)!);
    final hour = int.parse(ymd.group(4)!);
    final minute = int.parse(ymd.group(5)!);
    final sec = ymd.group(6) != null ? int.parse(ymd.group(6)!) : 0;
    if (month >= 1 &&
        month <= 12 &&
        day >= 1 &&
        day <= 31 &&
        hour >= 0 &&
        hour <= 23 &&
        minute >= 0 &&
        minute <= 59 &&
        sec >= 0 &&
        sec <= 59) {
      return DateTime(year, month, day, hour, minute, sec);
    }
  }

  if (fallback != null && fallback.year >= 2000) {
    return fallback;
  }
  return DateTime.now();
}

/// Groups imported PDFs (1 PDF -> 1 multi-page doc) and image batches
/// (merges images sharing `<prefix>_<n>` or `<prefix> (<n>)` only when >= 2 share the prefix).
List<ImportGroup> groupImportCandidates(List<ImportCandidate> items) {
  final groups = <ImportGroup>[];
  final images = <ImportCandidate>[];

  for (final item in items) {
    if (item.isPdf) {
      groups.add(
        ImportGroup(
          title: _stripExtension(item.name).trim(),
          timestamp: parseCamScannerDate(item.name, fallback: item.lastModified),
          isPdf: true,
          files: [item],
        ),
      );
    } else {
      images.add(item);
    }
  }

  final suffixRegex = RegExp(r'^(.+?)(?:_(\d{1,4})|\s+\((\d{1,4})\))$');
  final buckets = <String, List<({ImportCandidate item, int pageNum})>>{};
  final singles = <ImportCandidate>[];

  for (final img in images) {
    final base = _stripExtension(img.name).trim();
    final m = suffixRegex.firstMatch(base);
    if (m != null) {
      final prefix = m.group(1)!.trim();
      final numStr = m.group(2) ?? m.group(3)!;
      final pageNum = int.parse(numStr);
      buckets.putIfAbsent(prefix, () => []).add((item: img, pageNum: pageNum));
    } else {
      singles.add(img);
    }
  }

  for (final entry in buckets.entries) {
    final list = entry.value;
    if (list.length >= 2) {
      list.sort((a, b) => a.pageNum.compareTo(b.pageNum));
      final first = list.first.item;
      groups.add(
        ImportGroup(
          title: entry.key,
          timestamp: parseCamScannerDate(first.name, fallback: first.lastModified),
          isPdf: false,
          files: list.map((e) => e.item).toList(growable: false),
        ),
      );
    } else {
      singles.add(list.single.item);
    }
  }

  for (final img in singles) {
    groups.add(
      ImportGroup(
        title: _stripExtension(img.name).trim(),
        timestamp: parseCamScannerDate(img.name, fallback: img.lastModified),
        isPdf: false,
        files: [img],
      ),
    );
  }

  return groups;
}

/// Handles Android Share intents, SAF bulk picking, and native PdfRenderer import.
abstract final class CamScannerImportService {
  static const MethodChannel _channel =
      MethodChannel('com.h.opencamscan/native_import');
  static const Uuid _uuid = Uuid();

  static void Function(List<ImportCandidate>)? _shareCallback;
  static bool _handlerRegistered = false;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Registers the share listener and returns any pending files from app launch.
  static Future<List<ImportCandidate>> registerAndConsumeInitialShares(
    void Function(List<ImportCandidate> files) onNewShare,
  ) async {
    _shareCallback = onNewShare;
    if (!_isAndroid) return const [];

    if (!_handlerRegistered) {
      _handlerRegistered = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onSharedFiles' && call.arguments is List) {
          final parsed = (call.arguments as List)
              .whereType<Map<Object?, Object?>>()
              .map(ImportCandidate.fromNativeMap)
              .toList(growable: false);
          if (parsed.isNotEmpty) {
            _shareCallback?.call(parsed);
          }
        }
      });
    }

    try {
      final raw =
          await _channel.invokeMethod<List<Object?>>('consumeInitialSharedFiles');
      if (raw == null) return const [];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(ImportCandidate.fromNativeMap)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static void clearShareListener() {
    _shareCallback = null;
  }

  /// Opens multi-file picker for PDFs and images, resolving Android content URIs.
  static Future<List<ImportCandidate>> pickBulkFiles() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked.isEmpty) return const [];

    final out = <ImportCandidate>[];
    for (final pf in picked) {
      if (_isAndroid) {
        final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
          'resolveContentUri',
          {
            'uri': pf.uri.toString(),
            'fallbackName': pf.name,
          },
        );
        if (raw != null) {
          out.add(ImportCandidate.fromNativeMap(raw));
        }
      } else if (pf.path != null) {
        final f = File(pf.path!);
        out.add(
          ImportCandidate(
            path: pf.path!,
            name: pf.name,
            mimeType: '',
            lastModified: f.existsSync() ? f.lastModifiedSync() : null,
          ),
        );
      }
    }
    return out;
  }

  /// Renders PDFs / persists images into permanent [ScanDocument]s with original dates.
  static Future<List<ScanDocument>> importCandidates(
    List<ImportCandidate> candidates, {
    required StorageService storage,
    required ScannerEngine engine,
    void Function(int current, int total, String title)? onProgress,
  }) async {
    if (candidates.isEmpty) return const [];
    final groups = groupImportCandidates(candidates);
    final importedDocs = <ScanDocument>[];
    final tmpRoot = await getTemporaryDirectory();

    for (var i = 0; i < groups.length; i++) {
      final group = groups[i];
      onProgress?.call(i + 1, groups.length, group.title);

      final docId = _uuid.v4();
      final pages = <ScanPage>[];

      if (group.isPdf) {
        final pdfFile = group.files.first;
        final renderDir = Directory(
          '${tmpRoot.path}${Platform.pathSeparator}pdf_render_$docId',
        );
        try {
          final renderedPaths = await _channel.invokeMethod<List<Object?>>(
            'renderPdfToImages',
            {
              'pdfPath': pdfFile.path,
              'outDir': renderDir.path,
              'maxSide': 2200,
            },
          );
          for (final imgPath in (renderedPaths ?? const []).whereType<String>()) {
            final pageId = _uuid.v4();
            pages.add(
              await storage.persistImportedPage(
                docId: docId,
                pageId: pageId,
                sourceImagePath: imgPath,
                engine: engine,
              ),
            );
          }
        } finally {
          if (renderDir.existsSync()) {
            try {
              await renderDir.delete(recursive: true);
            } catch (_) {}
          }
        }
      } else {
        for (final img in group.files) {
          final pageId = _uuid.v4();
          pages.add(
            await storage.persistImportedPage(
              docId: docId,
              pageId: pageId,
              sourceImagePath: img.path,
              engine: engine,
            ),
          );
        }
      }

      if (pages.isNotEmpty) {
        importedDocs.add(
          ScanDocument(
            id: docId,
            title: group.title.isEmpty
                ? ScanDocument.defaultTitleFor(group.timestamp)
                : group.title,
            createdAt: group.timestamp,
            updatedAt: group.timestamp,
            pages: pages,
          ),
        );
      }
    }

    // Clean temporary staged copies inside cacheDir (picked_import / shared_import).
    for (final c in candidates) {
      final lower = c.path.toLowerCase();
      if (lower.contains('picked_import') || lower.contains('shared_import')) {
        try {
          final f = File(c.path);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
      }
    }

    return importedDocs;
  }
}
