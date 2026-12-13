import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists user preferences (theme mode and scanner defaults) locally.
class SettingsProvider extends ChangeNotifier {
  static const String _themeModeKey = 'settings.theme_mode';
  static const String _autoCaptureKey = 'settings.auto_capture';

  ThemeMode _themeMode = ThemeMode.system;
  bool _autoCapture = true;
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  bool get autoCapture => _autoCapture;
  bool get loaded => _loaded;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final modeIdx = prefs.getInt(_themeModeKey);
    if (modeIdx != null && modeIdx >= 0 && modeIdx < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[modeIdx];
    }
    _autoCapture = prefs.getBool(_autoCaptureKey) ?? true;
    _loaded = true;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_themeModeKey, mode.index);
  }

  Future<void> setAutoCapture(bool enabled) async {
    if (_autoCapture == enabled) return;
    _autoCapture = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoCaptureKey, enabled);
  }
}
