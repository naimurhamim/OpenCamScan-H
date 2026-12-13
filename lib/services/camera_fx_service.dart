import 'package:flutter/services.dart';

/// Result reported after waiting briefly for hand shake to settle before shutter capture.
class SteadyCheckResult {
  const SteadyCheckResult({
    required this.steady,
    required this.waitedMs,
  });

  final bool steady;
  final int waitedMs;
}

/// Native Android camera feedback bridge for shutter audio, haptics, and IMU anti-shake settle.
abstract final class CameraFxService {
  static const MethodChannel _channel =
      MethodChannel('com.h.opencamscan/camera_fx');

  /// Plays Android's native camera shutter sound (respecting silent/vibrate mode)
  /// along with a crisp haptic tap.
  static Future<void> playShutterSound({bool withHaptic = true}) async {
    if (withHaptic) {
      await playCaptureHaptic();
    }
    try {
      await _channel.invokeMethod<bool>('playShutterSound');
    } on MissingPluginException {
      // Non-Android / unit test environment without platform registration.
    } on PlatformException {
      // Ignore audio subsystem failures so capture flow never stalls.
    }
  }

  /// Plays a subtle tactile tap without audio (used when shutter sound is muted).
  static Future<void> playCaptureHaptic() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }

  /// Waits briefly after shutter tap for phone motion to settle so captures stay sharp.
  static Future<SteadyCheckResult> waitUntilSteady({
    int maxWaitMs = 700,
    int minDelayMs = 130,
    int stableWindowMs = 110,
    double threshold = 0.45,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'waitUntilSteady',
        <String, dynamic>{
          'maxWaitMs': maxWaitMs,
          'minDelayMs': minDelayMs,
          'stableWindowMs': stableWindowMs,
          'threshold': threshold,
        },
      );
      if (raw == null) {
        return const SteadyCheckResult(steady: true, waitedMs: 0);
      }
      final steady = (raw['steady'] as bool?) ?? true;
      final waitedMs = (raw['waitedMs'] as num?)?.toInt() ?? 0;
      return SteadyCheckResult(steady: steady, waitedMs: waitedMs);
    } on MissingPluginException {
      return const SteadyCheckResult(steady: true, waitedMs: 0);
    } on PlatformException {
      return const SteadyCheckResult(steady: true, waitedMs: 0);
    }
  }
}
