import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'geometry.dart';
import 'ml_utils.dart';

/// Offline ONNX document corner detector backed by DocAligner (`lcnet100`, Apache 2.0)
/// executed through OpenCV DNN (`opencv_dart`).
class MlCornerDetector {
  MlCornerDetector._(this._net) {
    _net.setPreferableBackend(cv.DNN_BACKEND_OPENCV);
    _net.setPreferableTarget(cv.DNN_TARGET_CPU);
  }

  /// Loads the bundled ONNX model from memory bytes.
  factory MlCornerDetector.fromBytes(Uint8List bytes) =>
      MlCornerDetector._(cv.Net.fromOnnxBytes(bytes));

  /// Loads an ONNX model directly from disk (used in standalone benchmarks/tests).
  factory MlCornerDetector.fromFile(String path) =>
      MlCornerDetector._(cv.Net.fromOnnx(path));

  /// Asset key bundled into the Flutter application.
  static const String assetPath = 'assets/models/docaligner_lcnet100.onnx';

  static const int _inputSize = 256;
  static const double _minPeakThreshold = 0.05;
  static const double _pass1AcceptPeak = 0.30;
  static const double _padFraction = 0.14;
  static const double _minQuadArea = 0.04;

  final cv.Net _net;
  bool _disposed = false;

  /// Detects normalized `[0..1]` document corners using a two-pass strategy:
  /// Pass 1 inspects the raw frame; Pass 2 adds dark padding when edges hug
  /// the viewport or corner heatmap peaks are weak. Returns null if uncertain.
  Quad? detect(cv.Mat src) {
    if (_disposed || src.isEmpty || src.cols < 16 || src.rows < 16) {
      return null;
    }

    final bgrRes = ensureBgr3Channel(src);
    if (bgrRes == null) return null;

    try {
      final bgr = bgrRes.bgr;
      final pass1 = _inferSinglePass(bgr, 0.0);
      if (pass1.quad != null && pass1.minPeak >= _pass1AcceptPeak) {
        return pass1.quad;
      }

      final pass2 = _inferSinglePass(bgr, _padFraction);
      if (pass2.quad != null &&
          (pass1.quad == null || pass2.minPeak > pass1.minPeak)) {
        return pass2.quad;
      }

      return pass1.quad;
    } finally {
      bgrRes.owned?.dispose();
    }
  }

  ({Quad? quad, double minPeak}) _inferSinglePass(
    cv.Mat bgr,
    double padFraction,
  ) {
    final w = bgr.cols;
    final h = bgr.rows;
    final ph = padFraction > 0 ? (h * padFraction).round() : 0;
    final pw = padFraction > 0 ? (w * padFraction).round() : 0;

    cv.Mat? padded;
    cv.Mat? small;
    cv.Mat? blob;
    cv.Mat? outBlob;

    try {
      final cv.Mat work;
      if (ph > 0 || pw > 0) {
        padded = cv.copyMakeBorder(
          bgr,
          ph,
          ph,
          pw,
          pw,
          cv.BORDER_CONSTANT,
          value: cv.Scalar(30, 30, 30, 255),
        );
        work = padded;
      } else {
        work = bgr;
      }

      small = cv.resize(
        work,
        (_inputSize, _inputSize),
        interpolation: cv.INTER_AREA,
      );
      blob = cv.blobFromImage(
        small,
        scalefactor: 1.0 / 255.0,
        size: (_inputSize, _inputSize),
        swapRB: false,
        crop: false,
      );
      _net.setInput(blob, name: 'img');
      outBlob = _net.forward(outputName: 'heatmap');

      final pts = <Offset>[];
      var minPeak = double.infinity;

      for (var k = 0; k < 4; k++) {
        cv.Mat? ch;
        try {
          ch = cv.getBlobChannel(outBlob, 0, k);
          final res = _heatmapChannelCentroid(ch);
          if (res == null) {
            return (quad: null, minPeak: 0.0);
          }
          if (res.peak < minPeak) minPeak = res.peak;
          pts.add(res.point);
        } finally {
          ch?.dispose();
        }
      }

      var quad = sortCorners(pts);
      if (!quad.isConvex || quad.area < _minQuadArea) {
        return (quad: null, minPeak: 0.0);
      }

      if (ph > 0 || pw > 0) {
        final paddedW = w + 2 * pw;
        final paddedH = h + 2 * ph;
        Offset unpad(Offset pt) => Offset(
              (pt.dx * paddedW - pw) / w,
              (pt.dy * paddedH - ph) / h,
            );
        quad = Quad(
          tl: unpad(quad.tl),
          tr: unpad(quad.tr),
          br: unpad(quad.br),
          bl: unpad(quad.bl),
        ).clamped();
        if (!quad.isConvex || quad.area < _minQuadArea) {
          return (quad: null, minPeak: 0.0);
        }
      }

      return (quad: quad, minPeak: minPeak);
    } finally {
      outBlob?.dispose();
      blob?.dispose();
      small?.dispose();
      padded?.dispose();
    }
  }

  ({Offset point, double peak})? _heatmapChannelCentroid(cv.Mat ch) {
    final w = ch.cols;
    final h = ch.rows;
    final total = w * h;
    if (total <= 0) return null;

    final data = extractFloatChannel(ch);
    var bestIdx = 0;
    var peak = -double.infinity;
    for (var i = 0; i < total; i++) {
      final v = data[i];
      if (v > peak) {
        peak = v;
        bestIdx = i;
      }
    }
    if (!peak.isFinite || peak < _minPeakThreshold) {
      return null;
    }

    final thr = math.max(_minPeakThreshold * 0.5, peak * 0.45);
    final visited = Uint8List(total);
    final queue = Int32List(total);
    var head = 0;
    var tail = 0;

    visited[bestIdx] = 1;
    queue[tail++] = bestIdx;

    var sumW = 0.0;
    var sumX = 0.0;
    var sumY = 0.0;

    while (head < tail) {
      final idx = queue[head++];
      final v = data[idx];
      final x = idx % w;
      final y = idx ~/ w;
      sumW += v;
      sumX += x * v;
      sumY += y * v;

      void tryPush(int nIdx) {
        if (visited[nIdx] == 0 && data[nIdx] >= thr) {
          visited[nIdx] = 1;
          queue[tail++] = nIdx;
        }
      }

      if (x > 0) tryPush(idx - 1);
      if (x + 1 < w) tryPush(idx + 1);
      if (y > 0) tryPush(idx - w);
      if (y + 1 < h) tryPush(idx + w);
    }

    if (sumW <= 1e-6) return null;
    return (
      point: Offset(
        (sumX / sumW) / math.max(1, w - 1),
        (sumY / sumW) / math.max(1, h - 1),
      ),
      peak: peak,
    );
  }

  /// Releases the underlying OpenCV DNN network. Safe to call multiple times.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _net.dispose();
  }
}
