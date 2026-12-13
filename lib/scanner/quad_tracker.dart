import 'dart:math' as math;
import 'dart:typed_data';

import 'geometry.dart';

/// Tracks and stabilizes live camera quad detections across frames.
class QuadTracker {
  QuadTracker({
    this.emaAlpha = 0.35,
    this.jumpFraction = 0.15,
    this.jumpAgreeFraction = 0.05,
    this.jumpRequiredFrames = 3,
    this.missClearFrames = 6,
    this.stableFraction = 0.015,
    this.stableRequiredFrames = 10,
    this.autoCaptureCooldown = const Duration(milliseconds: 1500),
  });

  static final double _normDiag = math.sqrt(2.0);

  final double emaAlpha;
  final double jumpFraction;
  final double jumpAgreeFraction;
  final int jumpRequiredFrames;
  final int missClearFrames;
  final double stableFraction;
  final int stableRequiredFrames;
  final Duration autoCaptureCooldown;

  Quad? _current;
  Quad? _jumpCandidate;
  int _jumpAgreeCount = 0;
  int _missCount = 0;
  int _stableFrames = 0;
  DateTime? _lastAutoCapture;

  Quad? get current => _current;
  int get stableFrames => _stableFrames;
  bool get isStable => _current != null && _stableFrames >= stableRequiredFrames;
  double get stabilityProgress =>
      _current == null ? 0.0 : (_stableFrames / stableRequiredFrames).clamp(0.0, 1.0);

  /// Processes a single normalized detection frame and returns the smoothed quad.
  Quad? update(Quad? raw) {
    if (raw == null) {
      _missCount++;
      _stableFrames = 0;
      _jumpCandidate = null;
      _jumpAgreeCount = 0;
      if (_missCount >= missClearFrames) {
        _current = null;
      }
      return _current;
    }

    _missCount = 0;
    if (_current == null) {
      _current = raw;
      _stableFrames = 1;
      _jumpCandidate = null;
      _jumpAgreeCount = 0;
      return _current;
    }

    final distFromCurrent = raw.maxCornerDistance(_current!);
    if (distFromCurrent > jumpFraction * _normDiag) {
      if (_jumpCandidate != null &&
          raw.maxCornerDistance(_jumpCandidate!) <= jumpAgreeFraction * _normDiag) {
        _jumpAgreeCount++;
        _jumpCandidate = _jumpCandidate!.lerpTo(raw, 0.5);
        if (_jumpAgreeCount >= jumpRequiredFrames) {
          _current = _jumpCandidate;
          _jumpCandidate = null;
          _jumpAgreeCount = 0;
          _stableFrames = 1;
        }
      } else {
        _jumpCandidate = raw;
        _jumpAgreeCount = 1;
      }
      return _current;
    }

    _jumpCandidate = null;
    _jumpAgreeCount = 0;

    final next = _current!.lerpTo(raw, emaAlpha);
    final move = next.maxCornerDistance(_current!);
    _current = next;

    if (move < stableFraction * _normDiag) {
      _stableFrames = math.min(stableRequiredFrames, _stableFrames + 1);
    } else {
      _stableFrames = 0;
    }
    return _current;
  }

  bool canAutoCapture(DateTime now) {
    if (!isStable) return false;
    final last = _lastAutoCapture;
    if (last == null) return true;
    return now.difference(last) >= autoCaptureCooldown;
  }

  void markAutoCaptured(DateTime now) {
    _lastAutoCapture = now;
    _stableFrames = 0;
  }

  void reset() {
    _current = null;
    _jumpCandidate = null;
    _jumpAgreeCount = 0;
    _missCount = 0;
    _stableFrames = 0;
  }
}

/// Maps a normalized quad from landscape sensor coordinates into portrait preview space.
Quad mapSensorQuadToPortrait(Quad sensorQuad, int sensorOrientation) {
  final turns = ((sensorOrientation ~/ 90) % 4 + 4) % 4;
  return sensorQuad.rotate90(turns, 1.0, 1.0).clamped();
}

/// Extracts a tightly packed width*height grayscale buffer from an Android YUV420 Y-plane.
Uint8List extractCompactYPlane(
  Uint8List planeBytes,
  int width,
  int height,
  int bytesPerRow,
) {
  final total = width * height;
  if (bytesPerRow == width && planeBytes.length >= total) {
    return planeBytes.length == total
        ? planeBytes
        : Uint8List.sublistView(planeBytes, 0, total);
  }
  final out = Uint8List(total);
  for (var row = 0; row < height; row++) {
    final srcStart = row * bytesPerRow;
    if (srcStart >= planeBytes.length) break;
    final available = planeBytes.length - srcStart;
    final copyLen = available < width ? available : width;
    out.setRange(row * width, row * width + copyLen, planeBytes, srcStart);
  }
  return out;
}

/// Extracts a subsampled grayscale Y plane whose longest side is at most [maxLongSide]
/// to avoid transferring multi-megapixel preview frames across the worker isolate.
({Uint8List bytes, int width, int height}) extractSubsampledYPlane(
  Uint8List planeBytes,
  int width,
  int height,
  int bytesPerRow, {
  int maxLongSide = 512,
}) {
  if (width <= 0 || height <= 0) {
    return (bytes: Uint8List(0), width: 0, height: 0);
  }
  final longSide = math.max(width, height);
  final step = maxLongSide > 0 && longSide > maxLongSide
      ? math.max(1, longSide ~/ maxLongSide)
      : 1;
  if (step == 1) {
    return (
      bytes: extractCompactYPlane(planeBytes, width, height, bytesPerRow),
      width: width,
      height: height,
    );
  }

  final outW = (width + step - 1) ~/ step;
  final outH = (height + step - 1) ~/ step;
  final out = Uint8List(outW * outH);
  var dstIdx = 0;

  for (var row = 0; row < height; row += step) {
    final rowOffset = row * bytesPerRow;
    if (rowOffset >= planeBytes.length) break;
    final rowEnd = math.min(planeBytes.length, rowOffset + width);
    for (var col = 0; col < width; col += step) {
      final srcIdx = rowOffset + col;
      out[dstIdx++] = srcIdx < rowEnd ? planeBytes[srcIdx] : 0;
    }
  }
  return (bytes: out, width: outW, height: outH);
}
