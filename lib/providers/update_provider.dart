import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/update_service.dart';

/// Coordinates silent GitHub Releases update checks, auto-prompt state,
/// top banner state, and installed version info.
class UpdateProvider extends ChangeNotifier {
  UpdateProvider({
    http.Client? httpClient,
    String? currentVersionOverride,
    bool autoCheckOnStart = true,
    bool autoPromptDialog = true,
  })  : _httpClient = httpClient,
        _currentVersionOverride = currentVersionOverride,
        _autoPromptDialog = autoPromptDialog,
        _currentVersion = currentVersionOverride ?? '1.0.3' {
    unawaited(_init(autoCheckOnStart: autoCheckOnStart));
  }

  final http.Client? _httpClient;
  final String? _currentVersionOverride;
  final bool _autoPromptDialog;

  String _currentVersion;
  AppUpdateInfo? _availableUpdate;
  bool _showTopBanner = false;
  String? _promptedVersion;
  bool _checking = false;
  bool _hasChecked = false;
  bool _disposed = false;

  String get currentVersion => _currentVersion;
  AppUpdateInfo? get availableUpdate => _availableUpdate;
  bool get hasUpdate => _availableUpdate != null;
  bool get showTopBanner => _showTopBanner && _availableUpdate != null;
  bool get isChecking => _checking;
  bool get shouldPromptUpdateDialog =>
      _autoPromptDialog &&
      _availableUpdate != null &&
      _promptedVersion != _availableUpdate!.latestVersion;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _init({required bool autoCheckOnStart}) async {
    if (_currentVersionOverride == null) {
      final resolved = await UpdateService.getCurrentVersion();
      if (_disposed) return;
      if (resolved != _currentVersion) {
        _currentVersion = resolved;
        _safeNotify();
      }
    }
    if (autoCheckOnStart && !_disposed) {
      await checkSilently();
    }
  }

  Future<void> checkSilently({bool force = false}) async {
    if (_checking || (_hasChecked && !force) || _disposed) return;
    _checking = true;
    _hasChecked = true;

    try {
      final info = await UpdateService.fetchLatestUpdate(
        client: _httpClient,
        currentVersionOverride: _currentVersionOverride ?? _currentVersion,
      );
      if (_disposed) return;

      if (info == null) {
        final hadUpdate = _availableUpdate != null || _showTopBanner;
        _availableUpdate = null;
        _showTopBanner = false;
        if (hadUpdate) _safeNotify();
        return;
      }

      _availableUpdate = info;
      _showTopBanner = true;
      _safeNotify();
    } finally {
      _checking = false;
    }
  }

  void recordFoundUpdate(AppUpdateInfo info) {
    _availableUpdate = info;
    _showTopBanner = true;
    _promptedVersion = info.latestVersion;
    _safeNotify();
  }

  void markUpdateDialogPrompted() {
    _promptedVersion = _availableUpdate?.latestVersion;
  }

  void dismissTopBanner() {
    if (!_showTopBanner) return;
    _showTopBanner = false;
    _safeNotify();
  }

  void markUpToDate() {
    if (_availableUpdate == null && !_showTopBanner) return;
    _availableUpdate = null;
    _showTopBanner = false;
    _promptedVersion = null;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
