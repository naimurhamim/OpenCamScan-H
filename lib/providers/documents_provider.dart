import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_document.dart';
import '../models/scan_folder.dart';
import '../models/scan_page.dart';
import '../scanner/scanner_engine.dart';
import '../services/storage_service.dart';
import 'scan_session_provider.dart';

/// Manages locally persisted scanned documents and page edits.
class DocumentsProvider extends ChangeNotifier {
  DocumentsProvider({
    required StorageService storage,
    required ScannerEngine engine,
  })  : _storage = storage,
        _engine = engine;

  final StorageService _storage;
  final ScannerEngine _engine;
  final Uuid _uuid = const Uuid();

  List<ScanDocument> _documents = [];
  List<ScanFolder> _folders = [];
  bool _loading = true;
  Future<void> _writeChain = Future.value();
  Future<void> _folderWriteChain = Future.value();

  List<ScanDocument> get documents =>
      List.unmodifiable(_documents.where((d) => !d.isTrashed));

  List<ScanDocument> get trashedDocuments {
    final trashed = _documents.where((d) => d.isTrashed).toList()
      ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return List.unmodifiable(trashed);
  }

  int get trashedCount => _documents.where((d) => d.isTrashed).length;
  List<ScanFolder> get folders => List.unmodifiable(_folders);
  bool get loading => _loading;

  ScanDocument? findById(String id, {bool includeTrashed = false}) {
    for (final doc in _documents) {
      if (doc.id == id) {
        if (!includeTrashed && doc.isTrashed) return null;
        return doc;
      }
    }
    return null;
  }

  ScanFolder? findFolderById(String? id) {
    if (id == null) return null;
    for (final folder in _folders) {
      if (folder.id == id) return folder;
    }
    return null;
  }

  int countDocumentsInFolder(String? folderId) {
    if (folderId == null) {
      return _documents.where((d) => !d.isTrashed).length;
    }
    var count = 0;
    for (final doc in _documents) {
      if (!doc.isTrashed && doc.folderId == folderId) count++;
    }
    return count;
  }

  Future<void> load() async {
    if (!_loading) {
      _loading = true;
      notifyListeners();
    }
    final results = await Future.wait([
      _storage.loadDocuments(),
      _storage.loadFolders(),
    ]);
    _documents = results[0] as List<ScanDocument>;
    _folders = results[1] as List<ScanFolder>;
    await purgeExpiredTrash(notify: false);
    _loading = false;
    notifyListeners();
  }

  Future<void> _persistIndex() {
    final snapshot = List<ScanDocument>.unmodifiable(_documents);
    _writeChain = _writeChain.then((_) => _storage.saveDocuments(snapshot));
    return _writeChain;
  }

  Future<void> _persistFolders() {
    final snapshot = List<ScanFolder>.unmodifiable(_folders);
    _folderWriteChain = _folderWriteChain.then(
      (_) => _storage.saveFolders(snapshot),
    );
    return _folderWriteChain;
  }

  /// Persists all pages staged in [session] into either an existing or new document.
  Future<ScanDocument> saveSession(ScanSessionProvider session) async {
    await session.waitForAllProcessed();
    final staged = session.pages;
    if (staged.isEmpty) {
      throw StateError('No pages staged in session');
    }

    final now = DateTime.now();
    final targetId = session.targetDocumentId;
    final existingIdx = targetId == null
        ? -1
        : _documents.indexWhere((d) => d.id == targetId);

    final docId = existingIdx >= 0 ? targetId! : _uuid.v4();
    final persistedPages = <ScanPage>[];
    for (final page in staged) {
      persistedPages.add(
        await _storage.persistStagedPage(docId, page, _engine),
      );
    }

    final customTitle = session.documentTitle.trim();
    late final ScanDocument result;
    if (existingIdx >= 0) {
      final current = _documents[existingIdx];
      result = current.copyWith(
        updatedAt: now,
        pages: [...current.pages, ...persistedPages],
      );
      _documents = List<ScanDocument>.from(_documents)..[existingIdx] = result;
    } else {
      result = ScanDocument(
        id: docId,
        title: customTitle.isNotEmpty
            ? customTitle
            : ScanDocument.defaultTitleFor(now),
        createdAt: now,
        updatedAt: now,
        pages: persistedPages,
        folderId: session.targetFolderId,
      );
      _documents = [result, ..._documents];
    }

    session.clear();
    notifyListeners();
    await _persistIndex();
    return result;
  }

  /// Adds bulk-imported documents, keeping Recent order sorted by updatedAt descending.
  Future<void> addImportedDocuments(List<ScanDocument> docs) async {
    final valid = docs.where((d) => d.pages.isNotEmpty).toList(growable: false);
    if (valid.isEmpty) return;

    _documents = [...valid, ..._documents]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
    await _persistIndex();
  }

  Future<void> renameDocument(String docId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;

    final updated = _documents[idx].copyWith(
      title: trimmed,
      updatedAt: DateTime.now(),
    );
    _documents = List<ScanDocument>.from(_documents)..[idx] = updated;
    notifyListeners();
    await _persistIndex();
  }

  Future<void> deleteDocument(String docId) => deleteDocuments([docId]);

  /// Soft-deletes documents into the 30-day Trash bin without deleting files yet.
  Future<void> deleteDocuments(
    Iterable<String> docIds, {
    DateTime? now,
  }) async {
    final idSet = docIds.toSet();
    if (idSet.isEmpty) return;

    final deletedAt = now ?? DateTime.now();
    var changed = false;
    _documents = [
      for (final doc in _documents)
        if (idSet.contains(doc.id) && !doc.isTrashed)
          () {
            changed = true;
            return doc.copyWith(deletedAt: deletedAt);
          }()
        else
          doc,
    ];
    if (!changed) return;

    notifyListeners();
    await _persistIndex();
  }

  Future<void> restoreDocument(String docId) => restoreDocuments([docId]);

  /// Restores trashed documents back to the active library, clearing stale folder links.
  Future<void> restoreDocuments(Iterable<String> docIds) async {
    final idSet = docIds.toSet();
    if (idSet.isEmpty) return;

    var changed = false;
    _documents = [
      for (final doc in _documents)
        if (idSet.contains(doc.id) && doc.isTrashed)
          () {
            changed = true;
            final keepFolder =
                doc.folderId != null && findFolderById(doc.folderId) != null;
            return doc.copyWith(
              clearDeletedAt: true,
              clearFolder: !keepFolder,
            );
          }()
        else
          doc,
    ];
    if (!changed) return;

    notifyListeners();
    await _persistIndex();
  }

  Future<void> permanentlyDeleteDocument(String docId) =>
      permanentlyDeleteDocuments([docId]);

  /// Permanently removes documents from index, image cache, and disk storage.
  Future<void> permanentlyDeleteDocuments(
    Iterable<String> docIds, {
    bool notify = true,
  }) async {
    final idSet = docIds.toSet();
    if (idSet.isEmpty) return;

    final removed = <ScanDocument>[];
    final remaining = <ScanDocument>[];
    for (final doc in _documents) {
      if (idSet.contains(doc.id)) {
        removed.add(doc);
      } else {
        remaining.add(doc);
      }
    }
    if (removed.isEmpty) return;

    _documents = remaining;
    if (notify) notifyListeners();

    for (final doc in removed) {
      await _storage.evictImagePaths(
        doc.pages.expand((p) => [p.originalPath, p.processedPath, p.thumbPath]),
      );
      await _storage.deleteDocumentFolder(doc.id);
    }
    await _persistIndex();
  }

  Future<void> emptyTrash() {
    final ids = _documents
        .where((d) => d.isTrashed)
        .map((d) => d.id)
        .toList(growable: false);
    return permanentlyDeleteDocuments(ids);
  }

  /// Removes all trashed documents that have reached or exceeded the 30-day retention limit.
  Future<int> purgeExpiredTrash({DateTime? now, bool notify = true}) async {
    final expiredIds = _documents
        .where((d) => d.isExpiredInTrash(now: now))
        .map((d) => d.id)
        .toList(growable: false);
    if (expiredIds.isEmpty) return 0;
    await permanentlyDeleteDocuments(expiredIds, notify: notify);
    return expiredIds.length;
  }

  Future<ScanFolder?> createFolder(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final folder = ScanFolder(
      id: _uuid.v4(),
      name: trimmed,
      createdAt: DateTime.now(),
    );
    _folders = [..._folders, folder];
    notifyListeners();
    await _persistFolders();
    return folder;
  }

  Future<void> renameFolder(String folderId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final idx = _folders.indexWhere((f) => f.id == folderId);
    if (idx < 0) return;

    _folders = List<ScanFolder>.from(_folders)
      ..[idx] = _folders[idx].copyWith(name: trimmed);
    notifyListeners();
    await _persistFolders();
  }

  Future<void> deleteFolder(String folderId) async {
    final idx = _folders.indexWhere((f) => f.id == folderId);
    if (idx < 0) return;

    _folders = List<ScanFolder>.from(_folders)..removeAt(idx);
    var docsChanged = false;
    _documents = [
      for (final doc in _documents)
        if (doc.folderId == folderId)
          () {
            docsChanged = true;
            return doc.copyWith(clearFolder: true);
          }()
        else
          doc,
    ];
    notifyListeners();

    await _persistFolders();
    if (docsChanged) {
      await _persistIndex();
    }
  }

  Future<void> moveDocumentsToFolder(
    Iterable<String> docIds,
    String? folderId,
  ) async {
    final idSet = docIds.toSet();
    if (idSet.isEmpty) return;

    var changed = false;
    _documents = [
      for (final doc in _documents)
        if (idSet.contains(doc.id) && doc.folderId != folderId)
          () {
            changed = true;
            return doc.copyWith(
              folderId: folderId,
              clearFolder: folderId == null,
            );
          }()
        else
          doc,
    ];
    if (!changed) return;
    notifyListeners();
    await _persistIndex();
  }

  Future<void> reorderPages(String docId, int oldIndex, int newIndex) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    final doc = _documents[idx];
    final pages = List<ScanPage>.from(doc.pages);
    if (oldIndex < 0 || oldIndex >= pages.length) return;
    var insertAt = newIndex;
    if (oldIndex < insertAt) insertAt -= 1;
    insertAt = insertAt.clamp(0, pages.length - 1);

    final moved = pages.removeAt(oldIndex);
    pages.insert(insertAt, moved);

    _documents = List<ScanDocument>.from(_documents)
      ..[idx] = doc.copyWith(pages: pages, updatedAt: DateTime.now());
    notifyListeners();
    await _persistIndex();
  }

  Future<void> deletePage(String docId, String pageId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    final doc = _documents[idx];
    final pIdx = doc.pages.indexWhere((p) => p.id == pageId);
    if (pIdx < 0) return;

    final removed = doc.pages[pIdx];
    final nextPages = List<ScanPage>.from(doc.pages)..removeAt(pIdx);
    _documents = List<ScanDocument>.from(_documents)
      ..[idx] = doc.copyWith(pages: nextPages, updatedAt: DateTime.now());
    notifyListeners();

    await _storage.deletePageFiles(removed);
    await _persistIndex();
  }

  Future<void> rotatePage(String docId, String pageId) async {
    final doc = findById(docId);
    if (doc == null) return;
    final page = doc.pages.where((p) => p.id == pageId).firstOrNull;
    if (page == null) return;
    await updatePage(
      docId,
      pageId,
      rotation: (page.rotation + 1) % 4,
    );
  }

  Future<void> updatePage(
    String docId,
    String pageId, {
    Quad? quad,
    FilterType? filter,
    int? rotation,
    double? brightness,
    double? contrast,
    bool autoFlatten = false,
  }) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    final doc = _documents[idx];
    final pIdx = doc.pages.indexWhere((p) => p.id == pageId);
    if (pIdx < 0) return;

    final oldPage = doc.pages[pIdx];
    final updatedPage = oldPage.copyWith(
      quad: quad,
      filter: filter,
      rotation: rotation,
      brightness: brightness,
      contrast: contrast,
    );

    await _engine.process(
      updatedPage.originalPath,
      updatedPage.quad,
      updatedPage.rotation,
      updatedPage.filter,
      updatedPage.brightness,
      updatedPage.contrast,
      updatedPage.processedPath,
      autoFlatten: autoFlatten,
    );
    await _storage.refreshPageThumbAndCache(updatedPage, _engine);

    final nextPages = List<ScanPage>.from(doc.pages)..[pIdx] = updatedPage;
    _documents = List<ScanDocument>.from(_documents)
      ..[idx] = doc.copyWith(pages: nextPages, updatedAt: DateTime.now());
    notifyListeners();
    await _persistIndex();
  }

  /// Replaces a single page's rendered output image non-destructively (preserving [originalPath])
  /// and refreshes its thumbnail and Flutter image cache.
  Future<void> replacePageProcessedImage(
    String docId,
    String pageId,
    String newProcessedTempPath,
  ) =>
      replaceMultiplePageProcessedImages(docId, {pageId: newProcessedTempPath});

  /// Replaces processed images for one or more pages in [docId], refreshing thumbnails once cleanly.
  Future<void> replaceMultiplePageProcessedImages(
    String docId,
    Map<String, String> pageIdToTempPath,
  ) async {
    if (pageIdToTempPath.isEmpty) return;
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;

    final doc = _documents[idx];
    var changed = false;
    for (final entry in pageIdToTempPath.entries) {
      final page = doc.pages.where((p) => p.id == entry.key).firstOrNull;
      if (page == null) continue;
      final src = File(entry.value);
      if (!src.existsSync()) continue;
      await src.copy(page.processedPath);
      await _storage.refreshPageThumbAndCache(page, _engine);
      changed = true;
    }

    if (!changed) return;
    _documents = List<ScanDocument>.from(_documents)
      ..[idx] = doc.copyWith(updatedAt: DateTime.now());
    notifyListeners();
    await _persistIndex();
  }
}
