import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_document.dart';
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
  bool _loading = true;
  Future<void> _writeChain = Future.value();

  List<ScanDocument> get documents => List.unmodifiable(_documents);
  bool get loading => _loading;

  ScanDocument? findById(String id) {
    for (final doc in _documents) {
      if (doc.id == id) return doc;
    }
    return null;
  }

  Future<void> load() async {
    if (!_loading) {
      _loading = true;
      notifyListeners();
    }
    _documents = await _storage.loadDocuments();
    _loading = false;
    notifyListeners();
  }

  Future<void> _persistIndex() {
    final snapshot = List<ScanDocument>.unmodifiable(_documents);
    _writeChain = _writeChain.then((_) => _storage.saveDocuments(snapshot));
    return _writeChain;
  }

  /// Persists all pages staged in [session] into either an existing or new document.
  Future<ScanDocument> saveSession(ScanSessionProvider session) async {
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
        title: ScanDocument.defaultTitleFor(now),
        createdAt: now,
        updatedAt: now,
        pages: persistedPages,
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

  Future<void> deleteDocument(String docId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    final doc = _documents[idx];
    _documents = List<ScanDocument>.from(_documents)..removeAt(idx);
    notifyListeners();

    await _storage.evictImagePaths(
      doc.pages.expand((p) => [p.originalPath, p.processedPath, p.thumbPath]),
    );
    await _storage.deleteDocumentFolder(docId);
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
    );
    await _storage.refreshPageThumbAndCache(updatedPage, _engine);

    final nextPages = List<ScanPage>.from(doc.pages)..[pIdx] = updatedPage;
    _documents = List<ScanDocument>.from(_documents)
      ..[idx] = doc.copyWith(pages: nextPages, updatedAt: DateTime.now());
    notifyListeners();
    await _persistIndex();
  }
}
