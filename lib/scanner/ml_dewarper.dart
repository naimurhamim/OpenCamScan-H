import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'ml_utils.dart';

/// Offline ONNX 3D document dewarping model backed by UVDoc executed through
/// OpenCV DNN (`opencv_dart`). Measures grid non-planarity and automatically
/// flattens curved or folded pages while leaving flat sheets untouched.
class MlDewarper {
  MlDewarper._(this._net) {
    _net.setPreferableBackend(cv.DNN_BACKEND_OPENCV);
    _net.setPreferableTarget(cv.DNN_TARGET_CPU);
  }

  /// Loads the bundled ONNX model from memory bytes.
  factory MlDewarper.fromBytes(Uint8List bytes) =>
      MlDewarper._(cv.Net.fromOnnxBytes(bytes));

  /// Loads an ONNX model directly from disk (used in standalone benchmarks/tests).
  factory MlDewarper.fromFile(String path) =>
      MlDewarper._(cv.Net.fromOnnx(path));

  /// Asset key bundled into the Flutter application.
  static const String assetPath = 'assets/models/uvdoc_grid.onnx';

  static const int _inW = 496;
  static const int _inH = 720;

  /// Default 90th-percentile non-planarity threshold separating curved books
  /// (`>= 0.045`) from flat sheets (`< 0.045`).
  static const double defaultCurvatureThreshold = 0.045;

  final cv.Net _net;
  bool _disposed = false;

  /// Measures 90th-percentile grid non-planarity on [srcWithMargin] (which should
  /// include extra background margin around the document quad).
  double? measureCurvature(cv.Mat srcWithMargin) {
    if (_disposed ||
        srcWithMargin.isEmpty ||
        srcWithMargin.cols < 32 ||
        srcWithMargin.rows < 32) {
      return null;
    }

    final bgrRes = ensureBgr3Channel(srcWithMargin);
    if (bgrRes == null) return null;

    cv.Mat? rotated;
    try {
      final bgr = bgrRes.bgr;
      final work = bgr.cols > bgr.rows
          ? (rotated = cv.rotate(bgr, cv.ROTATE_90_CLOCKWISE))
          : bgr;
      final grid = _inferGrid(work);
      if (grid == null) return null;
      final curv = grid.curvature;
      grid.gx.dispose();
      grid.gy.dispose();
      return curv;
    } finally {
      rotated?.dispose();
      bgrRes.owned?.dispose();
    }
  }

  /// Automatically flattens [srcWithMargin] if its 90th-percentile grid
  /// non-planarity meets [curvatureThreshold] (or whenever [force] is true).
  /// Returns `null` when the page is already planar or the grid is uncertain,
  /// allowing callers to keep a crisp planar perspective warp.
  ({cv.Mat mat, double curvature})? dewarpIfCurved(
    cv.Mat srcWithMargin, {
    double curvatureThreshold = defaultCurvatureThreshold,
    bool force = false,
  }) {
    if (_disposed ||
        srcWithMargin.isEmpty ||
        srcWithMargin.cols < 32 ||
        srcWithMargin.rows < 32) {
      return null;
    }

    final bgrRes = ensureBgr3Channel(srcWithMargin);
    if (bgrRes == null) return null;

    cv.Mat? rotatedWork;
    cv.Mat? gxTrim;
    cv.Mat? gyTrim;
    cv.Mat? gxFull;
    cv.Mat? gyFull;
    cv.Mat? mapX;
    cv.Mat? mapY;
    cv.Mat? remapped;
    cv.Mat? unrotated;
    _GridPrediction? grid;

    try {
      final bgr = bgrRes.bgr;
      final wasLandscape = bgr.cols > bgr.rows;
      final work = wasLandscape
          ? (rotatedWork = cv.rotate(bgr, cv.ROTATE_90_CLOCKWISE))
          : bgr;

      grid = _inferGrid(work);
      if (grid == null) return null;
      if (!force && grid.curvature < curvatureThreshold) {
        return null;
      }

      final gw = grid.gx.cols;
      final gh = grid.gx.rows;
      final targetSize = _computeTargetSize(
        grid.gxData,
        grid.gyData,
        gw,
        gh,
        work.cols,
        work.rows,
      );

      // Trim outer 1 grid cell around the 45x31 lattice to eliminate corner/edge black slivers.
      final trimRect = cv.Rect(1, 1, gw - 2, gh - 2);
      gxTrim = grid.gx.region(trimRect);
      gyTrim = grid.gy.region(trimRect);

      gxFull = cv.resize(
        gxTrim,
        targetSize,
        interpolation: cv.INTER_CUBIC,
      );
      gyFull = cv.resize(
        gyTrim,
        targetSize,
        interpolation: cv.INTER_CUBIC,
      );

      final halfW = 0.5 * (work.cols - 1);
      final halfH = 0.5 * (work.rows - 1);
      mapX = gxFull.convertTo(cv.MatType.CV_32FC1, alpha: halfW, beta: halfW);
      mapY = gyFull.convertTo(cv.MatType.CV_32FC1, alpha: halfH, beta: halfH);

      remapped = cv.remap(
        work,
        mapX,
        mapY,
        cv.INTER_CUBIC,
        borderMode: cv.BORDER_REPLICATE,
      );

      if (wasLandscape) {
        unrotated = cv.rotate(remapped, cv.ROTATE_90_COUNTERCLOCKWISE);
        final out = unrotated;
        unrotated = null;
        return (mat: out, curvature: grid.curvature);
      }

      final out = remapped;
      remapped = null;
      return (mat: out, curvature: grid.curvature);
    } finally {
      unrotated?.dispose();
      remapped?.dispose();
      mapY?.dispose();
      mapX?.dispose();
      gyFull?.dispose();
      gxFull?.dispose();
      gyTrim?.dispose();
      gxTrim?.dispose();
      grid?.gy.dispose();
      grid?.gx.dispose();
      rotatedWork?.dispose();
      bgrRes.owned?.dispose();
    }
  }

  _GridPrediction? _inferGrid(cv.Mat work) {
    cv.Mat? small;
    cv.Mat? blob;
    cv.Mat? outBlob;
    cv.Mat? gx;
    cv.Mat? gy;

    try {
      small = cv.resize(work, (_inW, _inH), interpolation: cv.INTER_AREA);
      blob = cv.blobFromImage(
        small,
        scalefactor: 1.0 / 255.0,
        size: (_inW, _inH),
        swapRB: true,
        crop: false,
      );
      _net.setInput(blob, name: 'image');
      outBlob = _net.forward(outputName: 'grid_2d');

      gx = cv.getBlobChannel(outBlob, 0, 0);
      gy = cv.getBlobChannel(outBlob, 0, 1);

      final gw = gx.cols;
      final gh = gx.rows;
      if (gw < 5 || gh < 5) {
        return null;
      }

      final gxData = extractFloatChannel(gx);
      final gyData = extractFloatChannel(gy);
      final total = gw * gh;
      var minX = double.infinity;
      var maxX = -double.infinity;
      var minY = double.infinity;
      var maxY = -double.infinity;

      for (var i = 0; i < total; i++) {
        final xv = gxData[i];
        final yv = gyData[i];
        if (!xv.isFinite || !yv.isFinite) {
          return null;
        }
        if (xv < minX) minX = xv;
        if (xv > maxX) maxX = xv;
        if (yv < minY) minY = yv;
        if (yv > maxY) maxY = yv;
      }

      if ((maxX - minX) < 0.35 || (maxY - minY) < 0.35) {
        return null;
      }

      final curvature = _computePlanarResidualP90(gxData, gyData, gw, gh);
      if (curvature == null || !curvature.isFinite || curvature >= 0.85) {
        return null;
      }

      final ownedGx = gx;
      final ownedGy = gy;
      gx = null;
      gy = null;
      return _GridPrediction(
        curvature: curvature,
        gx: ownedGx,
        gy: ownedGy,
        gxData: gxData,
        gyData: gyData,
      );
    } finally {
      gy?.dispose();
      gx?.dispose();
      outBlob?.dispose();
      blob?.dispose();
      small?.dispose();
    }
  }

  static double? _computePlanarResidualP90(
    Float32List gx,
    Float32List gy,
    int gw,
    int gh,
  ) {
    final srcCorners = cv.VecPoint2f.fromList([
      cv.Point2f(-1.0, -1.0),
      cv.Point2f(1.0, -1.0),
      cv.Point2f(1.0, 1.0),
      cv.Point2f(-1.0, 1.0),
    ]);
    final tr = gw - 1;
    final bl = (gh - 1) * gw;
    final br = bl + tr;
    final dstCorners = cv.VecPoint2f.fromList([
      cv.Point2f(gx[0], gy[0]),
      cv.Point2f(gx[tr], gy[tr]),
      cv.Point2f(gx[br], gy[br]),
      cv.Point2f(gx[bl], gy[bl]),
    ]);

    cv.Mat? hMat;
    try {
      hMat = cv.getPerspectiveTransform2f(srcCorners, dstCorners);
      final useF32 = hMat.type.depth == cv.MatType.CV_32F;
      double atH(int r, int c) =>
          useF32 ? hMat!.atF32(r, i1: c) : hMat!.atF64(r, i1: c);

      final h00 = atH(0, 0);
      final h01 = atH(0, 1);
      final h02 = atH(0, 2);
      final h10 = atH(1, 0);
      final h11 = atH(1, 1);
      final h12 = atH(1, 2);
      final h20 = atH(2, 0);
      final h21 = atH(2, 1);
      final h22 = atH(2, 2);

      final residuals = Float64List(gw * gh);
      var k = 0;
      for (var r = 0; r < gh; r++) {
        final v = -1.0 + 2.0 * r / (gh - 1);
        final rowOff = r * gw;
        for (var c = 0; c < gw; c++) {
          final u = -1.0 + 2.0 * c / (gw - 1);
          final denom = h20 * u + h21 * v + h22;
          if (denom.abs() < 1e-6) return null;
          final px = (h00 * u + h01 * v + h02) / denom;
          final py = (h10 * u + h11 * v + h12) / denom;
          final dx = gx[rowOff + c] - px;
          final dy = gy[rowOff + c] - py;
          residuals[k++] = math.sqrt(dx * dx + dy * dy);
        }
      }

      residuals.sort();
      final p90Idx = (residuals.length * 0.90).floor().clamp(
            0,
            residuals.length - 1,
          );
      return residuals[p90Idx];
    } finally {
      hMat?.dispose();
      dstCorners.dispose();
      srcCorners.dispose();
    }
  }

  static (int, int) _computeTargetSize(
    Float32List gx,
    Float32List gy,
    int gw,
    int gh,
    int workW,
    int workH,
  ) {
    final sx = 0.5 * (workW - 1);
    final sy = 0.5 * (workH - 1);

    final sampleRows = [1, gh ~/ 2, gh - 2];
    var wSum = 0.0;
    for (final r in sampleRows) {
      final rowOff = r * gw;
      var arc = 0.0;
      for (var c = 1; c < gw - 2; c++) {
        final dx = (gx[rowOff + c + 1] - gx[rowOff + c]) * sx;
        final dy = (gy[rowOff + c + 1] - gy[rowOff + c]) * sy;
        arc += math.sqrt(dx * dx + dy * dy);
      }
      wSum += arc;
    }

    final sampleCols = [1, gw ~/ 2, gw - 2];
    var hSum = 0.0;
    for (final c in sampleCols) {
      var arc = 0.0;
      for (var r = 1; r < gh - 2; r++) {
        final i0 = r * gw + c;
        final i1 = (r + 1) * gw + c;
        final dx = (gx[i1] - gx[i0]) * sx;
        final dy = (gy[i1] - gy[i0]) * sy;
        arc += math.sqrt(dx * dx + dy * dy);
      }
      hSum += arc;
    }

    var outW = (wSum / sampleRows.length).round().clamp(32, 10000);
    var outH = (hSum / sampleCols.length).round().clamp(32, 10000);

    const maxOutputSide = 3200;
    final longSide = math.max(outW, outH);
    if (longSide > maxOutputSide) {
      final scale = maxOutputSide / longSide;
      outW = math.max(32, (outW * scale).round());
      outH = math.max(32, (outH * scale).round());
    }
    return (outW, outH);
  }

  /// Releases the underlying OpenCV DNN network. Safe to call multiple times.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _net.dispose();
  }
}

class _GridPrediction {
  const _GridPrediction({
    required this.curvature,
    required this.gx,
    required this.gy,
    required this.gxData,
    required this.gyData,
  });

  final double curvature;
  final cv.Mat gx;
  final cv.Mat gy;
  final Float32List gxData;
  final Float32List gyData;
}
