import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_document.dart';
import '../scanner/scanner_engine.dart';

/// Transient page staged during an active scan session before saving to a document.
class StagedScanPage {
  const StagedScanPage({
    required this.id,
    required this.originalPath,
    required this.processedPath,
    required this.thumbPath,
    required this.quad,
    required this.filter,
    required this.rotation,
    required this.brightness,
    required this.contrast,
    this.autoFlatten = true,
    this.isProcessing = false,
    this.version = 0,
  });

  final String id;
  final String originalPath;
  final String processedPath;
  final String thumbPath;
  final Quad quad;
  final FilterType filter;
  final int rotation;
  final double brightness;
  final double contrast;
  final bool autoFlatten;
  final bool isProcessing;
  final int version;

  /// Best available path for full-size review preview.
  String get displayImagePath =>
      (!isProcessing && processedPath.isNotEmpty) ? processedPath : originalPath;

  /// Best available path for dock / strip thumbnails.
  String get displayThumbPath {
    if (!isProcessing && thumbPath.isNotEmpty) return thumbPath;
    if (!isProcessing && processedPath.isNotEmpty) return processedPath;
    return originalPath;
  }

  StagedScanPage copyWith({
    String? id,
    String? originalPath,
    String? processedPath,
    String? thumbPath,
    Quad? quad,
    FilterType? filter,
    int? rotation,
    double? brightness,
    double? contrast,
    bool? autoFlatten,
    bool? isProcessing,
    int? version,
  }) {
    return StagedScanPage(
      id: id ?? this.id,
      originalPath: originalPath ?? this.originalPath,
      processedPath: processedPath ?? this.processedPath,
      thumbPath: thumbPath ?? this.thumbPath,
      quad: quad ?? this.quad,
      filter: filter ?? this.filter,
      rotation: rotation ?? this.rotation,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      autoFlatten: autoFlatten ?? this.autoFlatten,
      isProcessing: isProcessing ?? this.isProcessing,
      version: version ?? this.version,
    );
  }
}

/// Holds transient pages captured during an active scanning session and drives
/// non-blocking background OpenCV processing per staged page.
class ScanSessionProvider extends ChangeNotifier {
  ScanSessionProvider({Future<Directory> Function()? tempDirProvider})
      : _tempDirProvider = tempDirProvider;

  final Future<Directory> Function()? _tempDirProvider;
  final Uuid _uuid = const Uuid();
  final List<StagedScanPage> _pages = [];
  final Map<String, int> _tokens = {};
  final Map<String, Future<void>> _inFlight = {};
  final Set<String> _ownedTempFiles = {};

  String? _targetDocumentId;
  String? _targetFolderId;
  String _documentTitle = '';

  String? get targetDocumentId => _targetDocumentId;
  String? get targetFolderId => _targetFolderId;
  String get documentTitle => _documentTitle;
  List<StagedScanPage> get pages => List.unmodifiable(_pages);
  bool get hasProcessingPages => _pages.any((p) => p.isProcessing);
  List<String> get stagedThumbnails =>
      _pages.map((p) => p.displayThumbPath).toList(growable: false);

  int indexOfPage(String pageId) => _pages.indexWhere((p) => p.id == pageId);

  StagedScanPage? findPageById(String pageId) {
    final idx = indexOfPage(pageId);
    return idx >= 0 ? _pages[idx] : null;
  }

  Future<Directory> resolveTempDir() async {
    if (_tempDirProvider != null) return _tempDirProvider();
    return getTemporaryDirectory();
  }

  void startSession({
    String? targetDocumentId,
    String? targetFolderId,
    String? initialTitle,
  }) {
    _invalidateAllJobs();
    unawaited(_cleanupAllOwnedTempFiles());
    _pages.clear();
    _targetDocumentId = targetDocumentId;
    _targetFolderId = targetFolderId;
    _documentTitle = (initialTitle != null && initialTitle.trim().isNotEmpty)
        ? initialTitle.trim()
        : ScanDocument.defaultTitleFor(DateTime.now());
    notifyListeners();
  }

  void setDocumentTitle(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty || trimmed == _documentTitle) return;
    _documentTitle = trimmed;
    notifyListeners();
  }

  void addPage(StagedScanPage page) {
    _pages.add(page);
    notifyListeners();
  }

  void updatePage(
    String pageId,
    StagedScanPage Function(StagedScanPage current) updater,
  ) {
    final idx = indexOfPage(pageId);
    if (idx < 0) return;
    _pages[idx] = updater(_pages[idx]);
    notifyListeners();
  }

  void replacePageAt(int index, StagedScanPage replacement) {
    if (index < 0 || index >= _pages.length) return;
    final old = _pages[index];
    _invalidateJob(old.id);
    _scheduleDeleteOwnedTemp(old.processedPath);
    _scheduleDeleteOwnedTemp(old.thumbPath);
    _pages[index] = replacement;
    notifyListeners();
  }

  StagedScanPage? removeLastPage() {
    if (_pages.isEmpty) return null;
    final removed = _pages.removeLast();
    _invalidateJob(removed.id);
    _scheduleDeleteOwnedTemp(removed.processedPath);
    _scheduleDeleteOwnedTemp(removed.thumbPath);
    notifyListeners();
    return removed;
  }

  void removePageAt(int index) {
    if (index < 0 || index >= _pages.length) return;
    final removed = _pages.removeAt(index);
    _invalidateJob(removed.id);
    _scheduleDeleteOwnedTemp(removed.processedPath);
    _scheduleDeleteOwnedTemp(removed.thumbPath);
    notifyListeners();
  }

  void removePage(String pageId) {
    final idx = indexOfPage(pageId);
    if (idx < 0) return;
    removePageAt(idx);
  }

  void clear() {
    _invalidateAllJobs();
    unawaited(_cleanupAllOwnedTempFiles());
    _pages.clear();
    _targetDocumentId = null;
    _targetFolderId = null;
    _documentTitle = '';
    notifyListeners();
  }

  /// Synchronously stages a newly captured image and processes edges + enhancement
  /// asynchronously on the worker isolate without blocking the camera shutter.
  StagedScanPage stageAndProcessCapture({
    required String originalPath,
    required ScannerEngine engine,
    required FilterType defaultFilter,
    Quad? liveQuad,
    bool autoFlatten = true,
    bool autoRotate = true,
  }) {
    final page = StagedScanPage(
      id: _uuid.v4(),
      originalPath: originalPath,
      processedPath: '',
      thumbPath: '',
      quad: liveQuad ?? Quad.fullInset(0.05),
      filter: defaultFilter,
      rotation: 0,
      brightness: 0.0,
      contrast: 1.0,
      autoFlatten: autoFlatten,
      isProcessing: true,
      version: 0,
    );
    _pages.add(page);
    notifyListeners();

    unawaited(
      _launchProcessingJob(
        pageId: page.id,
        engine: engine,
        detectEdges: true,
        detectOrientation: autoRotate,
        fallbackQuad: liveQuad,
      ),
    );
    return page;
  }

  /// Updates parameters on an existing staged page and re-renders it cleanly.
  Future<void> reprocessPage({
    required String pageId,
    required ScannerEngine engine,
    Quad? quad,
    FilterType? filter,
    int? rotation,
    double? brightness,
    double? contrast,
    bool reDetectEdges = false,
  }) {
    final idx = indexOfPage(pageId);
    if (idx < 0) return Future.value();

    final current = _pages[idx];
    _pages[idx] = current.copyWith(
      quad: quad,
      filter: filter,
      rotation: rotation,
      brightness: brightness,
      contrast: contrast,
      isProcessing: true,
    );
    notifyListeners();

    return _launchProcessingJob(
      pageId: pageId,
      engine: engine,
      detectEdges: reDetectEdges,
      fallbackQuad: quad ?? current.quad,
    );
  }

  /// Replaces a specific slot (e.g. Retake in Review) and processes the new image.
  Future<void> retakePageAt({
    required int index,
    required String newOriginalPath,
    required ScannerEngine engine,
    required FilterType defaultFilter,
    bool autoFlatten = true,
    bool autoRotate = true,
  }) {
    if (index < 0 || index >= _pages.length) return Future.value();
    final current = _pages[index];
    final replacement = StagedScanPage(
      id: current.id,
      originalPath: newOriginalPath,
      processedPath: '',
      thumbPath: '',
      quad: Quad.fullInset(0.05),
      filter: defaultFilter,
      rotation: 0,
      brightness: 0.0,
      contrast: 1.0,
      autoFlatten: autoFlatten,
      isProcessing: true,
      version: current.version + 1,
    );
    replacePageAt(index, replacement);

    return _launchProcessingJob(
      pageId: replacement.id,
      engine: engine,
      detectEdges: true,
      detectOrientation: autoRotate,
    );
  }

  /// Applies the chosen filter, brightness, and contrast to every page in the session.
  Future<void> applyFilterToAll({
    required ScannerEngine engine,
    required FilterType filter,
    required double brightness,
    required double contrast,
  }) async {
    final ids = _pages.map((p) => p.id).toList(growable: false);
    final futures = <Future<void>>[];
    for (final id in ids) {
      futures.add(
        reprocessPage(
          pageId: id,
          engine: engine,
          filter: filter,
          brightness: brightness,
          contrast: contrast,
        ),
      );
    }
    await Future.wait(futures);
  }

  /// Waits until every staged page in the session has finished background processing.
  Future<void> waitForAllProcessed() async {
    while (_inFlight.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_inFlight.values));
    }
  }

  Future<void> _launchProcessingJob({
    required String pageId,
    required ScannerEngine engine,
    required bool detectEdges,
    bool detectOrientation = false,
    Quad? fallbackQuad,
  }) {
    final token = (_tokens[pageId] ?? 0) + 1;
    _tokens[pageId] = token;

    late final Future<void> job;
    job = _runProcessingJob(
      pageId: pageId,
      token: token,
      engine: engine,
      detectEdges: detectEdges,
      detectOrientation: detectOrientation,
      fallbackQuad: fallbackQuad,
    ).whenComplete(() {
      if (identical(_inFlight[pageId], job)) {
        _inFlight.remove(pageId);
      }
    });

    _inFlight[pageId] = job;
    return job;
  }

  Future<void> _runProcessingJob({
    required String pageId,
    required int token,
    required ScannerEngine engine,
    required bool detectEdges,
    required bool detectOrientation,
    Quad? fallbackQuad,
  }) async {
    String? newProcPath;
    String? newThumbPath;

    try {
      final initialPage = findPageById(pageId);
      if (initialPage == null || _tokens[pageId] != token) return;

      var resolvedQuad = initialPage.quad;
      if (detectEdges) {
        Quad? detected;
        try {
          detected = await engine.detectImageFile(initialPage.originalPath);
        } catch (e) {
          debugPrint('Background edge detect error: $e');
        }
        if (findPageById(pageId) == null || _tokens[pageId] != token) return;
        resolvedQuad = detected ?? fallbackQuad ?? Quad.fullInset(0.05);
      }

      var resolvedRotation = initialPage.rotation;
      if (detectOrientation) {
        try {
          resolvedRotation = await engine.detectOrientation(
            initialPage.originalPath,
            resolvedQuad,
          );
        } catch (e) {
          debugPrint('Background orientation detect error: $e');
        }
        if (findPageById(pageId) == null || _tokens[pageId] != token) return;
      }

      final pageSnapshot = findPageById(pageId);
      if (pageSnapshot == null || _tokens[pageId] != token) return;

      final tmpDir = await resolveTempDir();
      final sep = Platform.pathSeparator;
      newProcPath = '${tmpDir.path}${sep}scan_proc_${pageId}_v$token.jpg';
      newThumbPath = '${tmpDir.path}${sep}scan_thumb_${pageId}_v$token.jpg';
      _ownedTempFiles.add(newProcPath);
      _ownedTempFiles.add(newThumbPath);

      await engine.process(
        pageSnapshot.originalPath,
        resolvedQuad,
        resolvedRotation,
        pageSnapshot.filter,
        pageSnapshot.brightness,
        pageSnapshot.contrast,
        newProcPath,
        autoFlatten: pageSnapshot.autoFlatten,
      );
      if (findPageById(pageId) == null || _tokens[pageId] != token) {
        await _deleteTempFileIfOwned(newProcPath);
        await _deleteTempFileIfOwned(newThumbPath);
        return;
      }

      await engine.thumbnail(newProcPath, newThumbPath, 720);

      final latestIdx = indexOfPage(pageId);
      if (latestIdx < 0 || _tokens[pageId] != token) {
        await _deleteTempFileIfOwned(newProcPath);
        await _deleteTempFileIfOwned(newThumbPath);
        return;
      }

      final current = _pages[latestIdx];
      final oldProc = current.processedPath;
      final oldThumb = current.thumbPath;

      _pages[latestIdx] = current.copyWith(
        quad: resolvedQuad,
        rotation: resolvedRotation,
        processedPath: newProcPath,
        thumbPath: newThumbPath,
        isProcessing: false,
        version: token,
      );
      notifyListeners();

      if (oldProc.isNotEmpty && oldProc != newProcPath) {
        _scheduleDeleteOwnedTemp(oldProc);
      }
      if (oldThumb.isNotEmpty && oldThumb != newThumbPath) {
        _scheduleDeleteOwnedTemp(oldThumb);
      }
    } catch (e) {
      debugPrint('Background page processing failed: $e');
      if (newProcPath != null) unawaited(_deleteTempFileIfOwned(newProcPath));
      if (newThumbPath != null) unawaited(_deleteTempFileIfOwned(newThumbPath));

      final idx = indexOfPage(pageId);
      if (idx >= 0 && _tokens[pageId] == token) {
        _pages[idx] = _pages[idx].copyWith(isProcessing: false);
        notifyListeners();
      }
    }
  }

  void _invalidateJob(String pageId) {
    _tokens[pageId] = (_tokens[pageId] ?? 0) + 1;
  }

  void _invalidateAllJobs() {
    for (final key in _tokens.keys.toList(growable: false)) {
      _tokens[key] = (_tokens[key] ?? 0) + 1;
    }
  }

  void _scheduleDeleteOwnedTemp(String path) {
    if (path.isEmpty || !_ownedTempFiles.contains(path)) return;
    unawaited(_deleteTempFileIfOwned(path));
  }

  Future<void> _deleteTempFileIfOwned(String path) async {
    if (!_ownedTempFiles.remove(path)) return;
    try {
      final f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }

  Future<void> _cleanupAllOwnedTempFiles() async {
    final copy = _ownedTempFiles.toList(growable: false);
    _ownedTempFiles.clear();
    for (final path in copy) {
      try {
        final f = File(path);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _invalidateAllJobs();
    unawaited(_cleanupAllOwnedTempFiles());
    super.dispose();
  }
}
