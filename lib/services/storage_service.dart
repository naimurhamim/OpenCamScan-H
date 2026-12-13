import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../models/scan_document.dart';
import '../models/scan_page.dart';
import '../providers/scan_session_provider.dart';
import '../scanner/scanner_engine.dart';

/// Persists document metadata atomically in `index.json` and stores page files
/// under `<appDocs>/opencamscan/docs/<docId>/{original,processed,thumb}/`.
class StorageService {
  StorageService({Future<Directory> Function()? rootProvider})
      : _rootProvider = rootProvider;

  final Future<Directory> Function()? _rootProvider;
  Directory? _cachedRoot;

  Future<Directory> rootDir() async {
    if (_cachedRoot != null) return _cachedRoot!;
    final base = _rootProvider != null
        ? await _rootProvider()
        : await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}opencamscan');
    if (!root.existsSync()) {
      await root.create(recursive: true);
    }
    _cachedRoot = root;
    return root;
  }

  Future<File> _indexFile() async {
    final root = await rootDir();
    return File('${root.path}${Platform.pathSeparator}index.json');
  }

  Future<Directory> _docDir(String docId) async {
    final root = await rootDir();
    return Directory(
      '${root.path}${Platform.pathSeparator}docs${Platform.pathSeparator}$docId',
    );
  }

  Future<List<ScanDocument>> loadDocuments() async {
    final file = await _indexFile();
    if (!file.existsSync()) return [];
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ScanDocument.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Atomically writes `index.json` via a temporary file + rename.
  Future<void> saveDocuments(List<ScanDocument> documents) async {
    final file = await _indexFile();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    final encoded = jsonEncode(
      documents.map((d) => d.toJson()).toList(growable: false),
    );
    await tmp.writeAsString(encoded, flush: true);
    await tmp.rename(file.path);
  }

  /// Copies a staged scan page into permanent document storage and builds a thumbnail.
  Future<ScanPage> persistStagedPage(
    String docId,
    StagedScanPage staged,
    ScannerEngine engine,
  ) async {
    final docFolder = await _docDir(docId);
    final sep = Platform.pathSeparator;
    final origDir = Directory('${docFolder.path}${sep}original');
    final procDir = Directory('${docFolder.path}${sep}processed');
    final thumbDir = Directory('${docFolder.path}${sep}thumb');

    await origDir.create(recursive: true);
    await procDir.create(recursive: true);
    await thumbDir.create(recursive: true);

    final origPath = '${origDir.path}$sep${staged.id}.jpg';
    final procPath = '${procDir.path}$sep${staged.id}.jpg';
    final thumbPath = '${thumbDir.path}$sep${staged.id}.jpg';

    await File(staged.originalPath).copy(origPath);
    await File(staged.processedPath).copy(procPath);
    if (staged.thumbPath.isNotEmpty && File(staged.thumbPath).existsSync()) {
      await File(staged.thumbPath).copy(thumbPath);
    } else {
      await engine.thumbnail(procPath, thumbPath, 360);
    }

    await evictImagePaths([origPath, procPath, thumbPath]);

    return ScanPage(
      id: staged.id,
      originalPath: origPath,
      processedPath: procPath,
      thumbPath: thumbPath,
      quad: staged.quad,
      filter: staged.filter,
      rotation: staged.rotation,
      brightness: staged.brightness,
      contrast: staged.contrast,
    );
  }

  Future<void> refreshPageThumbAndCache(
    ScanPage page,
    ScannerEngine engine,
  ) async {
    await engine.thumbnail(page.processedPath, page.thumbPath, 360);
    await evictImagePaths([page.processedPath, page.thumbPath]);
  }

  Future<void> deletePageFiles(ScanPage page) async {
    for (final p in [page.originalPath, page.processedPath, page.thumbPath]) {
      final f = File(p);
      if (f.existsSync()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    await evictImagePaths([
      page.originalPath,
      page.processedPath,
      page.thumbPath,
    ]);
  }

  Future<void> deleteDocumentFolder(String docId) async {
    final dir = await _docDir(docId);
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> evictImagePaths(Iterable<String> paths) async {
    for (final path in paths) {
      try {
        await FileImage(File(path)).evict();
      } catch (_) {}
    }
  }
}
