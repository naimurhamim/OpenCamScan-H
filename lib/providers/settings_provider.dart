import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/filter_type.dart';
import '../models/pdf_options.dart';

/// Persists user preferences (theme mode, scanner defaults, PDF export defaults) locally.
class SettingsProvider extends ChangeNotifier {
  static const String _themeModeKey = 'settings.theme_mode';
  static const String _autoCaptureKey = 'settings.live_auto_detect';
  static const String _autoFlattenKey = 'settings.auto_flatten';
  static const String _autoRotateKey = 'settings.auto_rotate';
  static const String _shutterSoundKey = 'settings.shutter_sound';
  static const String _antiShakeKey = 'settings.anti_shake';
  static const String _defaultFilterKey = 'settings.default_filter';
  static const String _defaultPdfPageSizeKey = 'settings.pdf_page_size';
  static const String _defaultPdfQualityKey = 'settings.pdf_quality';

  ThemeMode _themeMode = ThemeMode.system;
  bool _autoCapture = false;
  bool _autoFlatten = true;
  bool _autoRotate = true;
  bool _shutterSound = true;
  bool _antiShake = true;
  FilterType _defaultFilter = FilterType.magicColor;
  PdfPageSize _defaultPdfPageSize = PdfPageSize.a4;
  PdfQuality _defaultPdfQuality = PdfQuality.medium;
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  bool get autoCapture => _autoCapture;
  bool get autoFlatten => _autoFlatten;
  bool get autoRotate => _autoRotate;
  bool get shutterSound => _shutterSound;
  bool get antiShake => _antiShake;
  FilterType get defaultFilter => _defaultFilter;
  PdfPageSize get defaultPdfPageSize => _defaultPdfPageSize;
  PdfQuality get defaultPdfQuality => _defaultPdfQuality;
  bool get loaded => _loaded;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final modeIdx = prefs.getInt(_themeModeKey);
    if (modeIdx != null && modeIdx >= 0 && modeIdx < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[modeIdx];
    }
    _autoCapture = prefs.getBool(_autoCaptureKey) ?? false;
    _autoFlatten = prefs.getBool(_autoFlattenKey) ?? true;
    _autoRotate = prefs.getBool(_autoRotateKey) ?? true;
    _shutterSound = prefs.getBool(_shutterSoundKey) ?? true;
    _antiShake = prefs.getBool(_antiShakeKey) ?? true;
    _defaultFilter = FilterType.fromName(prefs.getString(_defaultFilterKey));
    _defaultPdfPageSize =
        PdfPageSize.fromName(prefs.getString(_defaultPdfPageSizeKey));
    _defaultPdfQuality =
        PdfQuality.fromName(prefs.getString(_defaultPdfQualityKey));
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

  Future<void> setAutoFlatten(bool enabled) async {
    if (_autoFlatten == enabled) return;
    _autoFlatten = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoFlattenKey, enabled);
  }

  Future<void> setAutoRotate(bool enabled) async {
    if (_autoRotate == enabled) return;
    _autoRotate = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoRotateKey, enabled);
  }

  Future<void> setShutterSound(bool enabled) async {
    if (_shutterSound == enabled) return;
    _shutterSound = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_shutterSoundKey, enabled);
  }

  Future<void> setAntiShake(bool enabled) async {
    if (_antiShake == enabled) return;
    _antiShake = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_antiShakeKey, enabled);
  }

  Future<void> setDefaultFilter(FilterType filter) async {
    if (_defaultFilter == filter) return;
    _defaultFilter = filter;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_defaultFilterKey, filter.name);
  }

  Future<void> setDefaultPdfPageSize(PdfPageSize size) async {
    if (_defaultPdfPageSize == size) return;
    _defaultPdfPageSize = size;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_defaultPdfPageSizeKey, size.name);
  }

  Future<void> setDefaultPdfQuality(PdfQuality quality) async {
    if (_defaultPdfQuality == quality) return;
    _defaultPdfQuality = quality;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_defaultPdfQualityKey, quality.name);
  }
}
