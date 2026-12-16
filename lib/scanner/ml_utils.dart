import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

/// Ensures [src] is a 3-channel BGR matrix. Returns `null` if [src] has an
/// unsupported channel count, or returns `(bgr, owned)` where `owned` must be
/// disposed by the caller when non-null.
({cv.Mat bgr, cv.Mat? owned})? ensureBgr3Channel(cv.Mat src) {
  if (src.channels == 3) {
    return (bgr: src, owned: null);
  }
  if (src.channels == 1) {
    final converted = cv.cvtColor(src, cv.COLOR_GRAY2BGR);
    return (bgr: converted, owned: converted);
  }
  if (src.channels == 4) {
    final converted = cv.cvtColor(src, cv.COLOR_BGRA2BGR);
    return (bgr: converted, owned: converted);
  }
  return null;
}

/// Copies a 2D `CV_32FC1` matrix into a flat contiguous [Float32List].
Float32List extractFloatChannel(cv.Mat ch) {
  final w = ch.cols;
  final h = ch.rows;
  final total = w * h;
  final raw = ch.data;
  if (ch.isContinuous &&
      raw.length >= total * 4 &&
      raw.offsetInBytes % 4 == 0) {
    return Float32List.fromList(
      raw.buffer.asFloat32List(raw.offsetInBytes, total),
    );
  }
  final out = Float32List(total);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      out[row + x] = ch.atF32(y, i1: x);
    }
  }
  return out;
}
