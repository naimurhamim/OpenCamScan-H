import 'package:flutter/foundation.dart';

/// Manages scanned documents stored locally on device.
class DocumentsProvider extends ChangeNotifier {
  bool _loading = false;

  bool get loading => _loading;

  Future<void> load() async {
    _loading = false;
    notifyListeners();
  }
}
