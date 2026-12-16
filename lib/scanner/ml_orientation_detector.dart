import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'ml_utils.dart';

/// Offline ONNX document orientation classifier backed by PaddleOCR
/// `PP-LCNet_x1_0_doc_ori` (Apache 2.0) executed through OpenCV DNN (`opencv_dart`).
class MlOrientationDetector {
  MlOrientationDetector._(this._net) {
    _net.setPreferableBackend(cv.DNN_BACKEND_OPENCV);
    _net.setPreferableTarget(cv.DNN_TARGET_CPU);
  }

  /// Loads the bundled ONNX model from memory bytes.
  factory MlOrientationDetector.fromBytes(Uint8List bytes) =>
      MlOrientationDetector._(cv.Net.fromOnnxBytes(bytes));

  /// Loads an ONNX model directly from disk (used in standalone benchmarks/tests).
  factory MlOrientationDetector.fromFile(String path) =>
      MlOrientationDetector._(cv.Net.fromOnnx(path));

  /// Asset key bundled into the Flutter application.
  static const String assetPath = 'assets/models/doc_ori.onnx';

  static const int _inputSize = 224;
  static const double defaultMinConfidence = 0.60;
  static const List<double> _mean = [0.485, 0.456, 0.406];
  static const List<double> _invStd = [
    1.0 / 0.229,
    1.0 / 0.224,
    1.0 / 0.225,
  ];

  final cv.Net _net;
  bool _disposed = false;

  /// Classifies the document rotation angle (`0=0°, 1=90° CW, 2=180°, 3=270° CW`)
  /// and returns the clockwise 90° turns `(4 - predictedClass) % 4` needed to
  /// restore it upright when confidence reaches [minConfidence].
  ({int clockwiseTurns, double confidence, int predictedClass}) detect(
    cv.Mat src, {
    double minConfidence = defaultMinConfidence,
  }) {
    if (_disposed || src.isEmpty || src.cols < 16 || src.rows < 16) {
      return (clockwiseTurns: 0, confidence: 0.0, predictedClass: 0);
    }

    final bgrRes = ensureBgr3Channel(src);
    if (bgrRes == null) {
      return (clockwiseTurns: 0, confidence: 0.0, predictedClass: 0);
    }

    cv.Mat? small;
    cv.Mat? blob;
    cv.Mat? outBlob;

    try {
      small = cv.resize(
        bgrRes.bgr,
        (_inputSize, _inputSize),
        interpolation: cv.INTER_AREA,
      );
      blob = cv.blobFromImage(
        small,
        scalefactor: 1.0 / 255.0,
        size: (_inputSize, _inputSize),
        swapRB: true,
        crop: false,
      );

      const planeLen = _inputSize * _inputSize;
      final rawBytes = blob.data;
      if (rawBytes.length >= 3 * planeLen * 4 &&
          rawBytes.offsetInBytes % 4 == 0) {
        final f32 = rawBytes.buffer.asFloat32List(
          rawBytes.offsetInBytes,
          3 * planeLen,
        );
        for (var c = 0; c < 3; c++) {
          final off = c * planeLen;
          final m = _mean[c];
          final inv = _invStd[c];
          for (var i = 0; i < planeLen; i++) {
            final idx = off + i;
            f32[idx] = (f32[idx] - m) * inv;
          }
        }
      }

      _net.setInput(blob, name: 'x');
      outBlob = _net.forward(outputName: 'fetch_name_0');
      if (outBlob.rows < 1 || outBlob.cols < 4) {
        return (clockwiseTurns: 0, confidence: 0.0, predictedClass: 0);
      }

      var bestClass = 0;
      var bestProb = -double.infinity;
      for (var k = 0; k < 4; k++) {
        final p = outBlob.atF32(0, i1: k);
        if (p.isFinite && p > bestProb) {
          bestProb = p;
          bestClass = k;
        }
      }

      if (!bestProb.isFinite || bestProb < minConfidence) {
        return (
          clockwiseTurns: 0,
          confidence: bestProb.isFinite ? bestProb : 0.0,
          predictedClass: bestClass,
        );
      }

      return (
        clockwiseTurns: (4 - bestClass) % 4,
        confidence: bestProb,
        predictedClass: bestClass,
      );
    } finally {
      outBlob?.dispose();
      blob?.dispose();
      small?.dispose();
      bgrRes.owned?.dispose();
    }
  }

  /// Returns clockwise 90° turns (`0..3`) needed to orient [src] upright.
  int detectClockwiseTurns(
    cv.Mat src, {
    double minConfidence = defaultMinConfidence,
  }) =>
      detect(src, minConfidence: minConfidence).clockwiseTurns;

  /// Releases the underlying OpenCV DNN network. Safe to call multiple times.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _net.dispose();
  }
}
