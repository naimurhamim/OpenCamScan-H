import 'package:flutter/foundation.dart';

import '../models/filter_type.dart';
import '../scanner/geometry.dart';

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
}

/// Holds transient pages captured during an active scanning session.
class ScanSessionProvider extends ChangeNotifier {
  final List<StagedScanPage> _pages = [];
  String? _targetDocumentId;

  String? get targetDocumentId => _targetDocumentId;
  List<StagedScanPage> get pages => List.unmodifiable(_pages);
  List<String> get stagedThumbnails =>
      _pages.map((p) => p.thumbPath).toList(growable: false);

  void startSession({String? targetDocumentId}) {
    _pages.clear();
    _targetDocumentId = targetDocumentId;
    notifyListeners();
  }

  void addPage(StagedScanPage page) {
    _pages.add(page);
    notifyListeners();
  }

  void removePage(String pageId) {
    _pages.removeWhere((p) => p.id == pageId);
    notifyListeners();
  }

  void clear() {
    _pages.clear();
    _targetDocumentId = null;
    notifyListeners();
  }
}
