import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../models/scan_document.dart';
import '../models/scan_folder.dart';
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

  Future<File> _foldersFile() async {
    final root = await rootDir();
    return File('${root.path}${Platform.pathSeparator}folders.json');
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

  Future<List<ScanFolder>> loadFolders() async {
    final file = await _foldersFile();
    if (!file.existsSync()) return [];
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ScanFolder.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Atomically writes `folders.json` via a temporary file + rename.
  Future<void> saveFolders(List<ScanFolder> folders) async {
    final file = await _foldersFile();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    final encoded = jsonEncode(
      folders.map((f) => f.toJson()).toList(growable: false),
    );
    await tmp.writeAsString(encoded, flush: true);
    await tmp.rename(file.path);
  }

  Future<({String origPath, String procPath, String thumbPath})> _createPagePaths(
    String docId,
    String pageId,
  ) async {
    final docFolder = await _docDir(docId);
    final sep = Platform.pathSeparator;
    final origDir = Directory('${docFolder.path}${sep}original');
    final procDir = Directory('${docFolder.path}${sep}processed');
    final thumbDir = Directory('${docFolder.path}${sep}thumb');

    await origDir.create(recursive: true);
    await procDir.create(recursive: true);
    await thumbDir.create(recursive: true);

    return (
      origPath: '${origDir.path}$sep$pageId.jpg',
      procPath: '${procDir.path}$sep$pageId.jpg',
      thumbPath: '${thumbDir.path}$sep$pageId.jpg',
    );
  }

  /// Copies a staged scan page into permanent document storage and builds a thumbnail.
  Future<ScanPage> persistStagedPage(
    String docId,
    StagedScanPage staged,
    ScannerEngine engine,
  ) async {
    final paths = await _createPagePaths(docId, staged.id);

    await File(staged.originalPath).copy(paths.origPath);
    final resolvedProc = (staged.processedPath.isNotEmpty &&
            File(staged.processedPath).existsSync())
        ? staged.processedPath
        : staged.originalPath;
    await File(resolvedProc).copy(paths.procPath);
    if (staged.thumbPath.isNotEmpty && File(staged.thumbPath).existsSync()) {
      await File(staged.thumbPath).copy(paths.thumbPath);
    } else {
      await engine.thumbnail(paths.procPath, paths.thumbPath, 720);
    }

    await evictImagePaths([paths.origPath, paths.procPath, paths.thumbPath]);

    return ScanPage(
      id: staged.id,
      originalPath: paths.origPath,
      processedPath: paths.procPath,
      thumbPath: paths.thumbPath,
      quad: staged.quad,
      filter: staged.filter,
      rotation: staged.rotation,
      brightness: staged.brightness,
      contrast: staged.contrast,
    );
  }

  /// Persists an already-rendered PDF page or imported image into document storage.
  Future<ScanPage> persistImportedPage({
    required String docId,
    required String pageId,
    required String sourceImagePath,
    required ScannerEngine engine,
  }) async {
    final paths = await _createPagePaths(docId, pageId);

    await File(sourceImagePath).copy(paths.origPath);
    await File(sourceImagePath).copy(paths.procPath);
    await engine.thumbnail(paths.procPath, paths.thumbPath, 720);

    await evictImagePaths([paths.origPath, paths.procPath, paths.thumbPath]);

    return ScanPage(
      id: pageId,
      originalPath: paths.origPath,
      processedPath: paths.procPath,
      thumbPath: paths.thumbPath,
      quad: Quad.fullInset(0.0),
      filter: FilterType.original,
    );
  }

  Future<void> refreshPageThumbAndCache(
    ScanPage page,
    ScannerEngine engine,
  ) async {
    await engine.thumbnail(page.processedPath, page.thumbPath, 720);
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
