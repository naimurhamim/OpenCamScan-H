import 'package:flutter/foundation.dart';

/// Holds transient pages captured during an active scanning session.
class ScanSessionProvider extends ChangeNotifier {
  String? _targetDocumentId;

  String? get targetDocumentId => _targetDocumentId;

  void startSession({String? targetDocumentId}) {
    _targetDocumentId = targetDocumentId;
    notifyListeners();
  }

  void clear() {
    _targetDocumentId = null;
    notifyListeners();
  }
}
