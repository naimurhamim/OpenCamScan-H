import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'geometry.dart';

/// Runs multi-candidate edge detection + geometric quad scoring + Hough fallback
/// on a single OpenCV matrix (1-channel gray or 3-channel BGR).
/// Returns normalized [0..1] coordinates, or null if no valid document quad is found.
Quad? detectQuadInMat(cv.Mat src) {
  if (src.isEmpty || src.rows < 16 || src.cols < 16) return null;

  final origH = src.rows;
  final origW = src.cols;
  final longSide = math.max(origW, origH);
  final scale = 512.0 / longSide;
  final rw = math.max(16, (origW * scale).round());
  final rh = math.max(16, (origH * scale).round());

  cv.Mat? resized;
  cv.Mat? gray;
  cv.Mat? blurred;
  cv.Mat? kernel3;
  cv.Mat? kernel5;

  final candidateMaps = <cv.Mat>[];

  try {
    resized = (rw == origW && rh == origH)
        ? src.clone()
        : cv.resize(
            src,
            (rw, rh),
            interpolation: scale < 1.0 ? cv.INTER_AREA : cv.INTER_LINEAR,
          );

    gray = resized.channels == 1
        ? resized.clone()
        : cv.cvtColor(resized, cv.COLOR_BGR2GRAY);

    blurred = cv.gaussianBlur(gray, (5, 5), 0);
    kernel3 = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
    kernel5 = cv.getStructuringElement(cv.MORPH_RECT, (5, 5));

    // (a) Auto-threshold Canny from median intensity -> dilate 3x3 + CLOSE 5x5.
    final med = _medianGray(blurred);
    final cannyA = _buildAutoCannyClosed(blurred, med, kernel3, kernel5);
    candidateMaps.add(cannyA);

    // (b) Adaptive threshold (Gaussian, block 21, C 5, inverted) -> CLOSE 5x5.
    final adaptMap = _buildAdaptiveClosed(blurred, kernel5);
    candidateMaps.add(adaptMap);

    // (c) HSV saturation channel Canny (color sources only).
    if (resized.channels >= 3) {
      final satMap = _buildSaturationCannyClosed(resized, kernel3, kernel5);
      if (satMap != null) candidateMaps.add(satMap);
    }

    Quad? bestQuad;
    var bestScore = -1.0;

    for (final map in candidateMaps) {
      final result = _bestContourQuad(map, rw.toDouble(), rh.toDouble());
      if (result != null && result.score > bestScore) {
        bestScore = result.score;
        bestQuad = result.quad;
      }
    }

    // Fallback: probabilistic Hough lines intersection on candidate edge maps.
    if (bestQuad == null) {
      for (final map in candidateMaps) {
        final houghResult = _houghFallbackQuad(map, rw, rh);
        if (houghResult != null && houghResult.score > bestScore) {
          bestScore = houghResult.score;
          bestQuad = houghResult.quad;
        }
      }
    }

    if (bestQuad == null) return null;
    return bestQuad.toNormalized(rw.toDouble(), rh.toDouble()).clamped();
  } finally {
    for (final m in candidateMaps) {
      m.dispose();
    }
    kernel5?.dispose();
    kernel3?.dispose();
    blurred?.dispose();
    gray?.dispose();
    resized?.dispose();
  }
}

cv.Mat _buildAutoCannyClosed(
  cv.Mat blurred,
  int medianValue,
  cv.Mat kernel3,
  cv.Mat kernel5, {
  double minLo = 22.0,
  double minHi = 55.0,
}) {
  final lo = math.max(minLo, 0.67 * medianValue);
  final hi = math.max(math.max(lo + 20.0, minHi), math.min(255.0, 1.33 * medianValue));
  cv.Mat? edges;
  cv.Mat? dilated;
  try {
    edges = cv.canny(blurred, lo, hi);
    dilated = cv.dilate(edges, kernel3);
    return cv.morphologyEx(dilated, cv.MORPH_CLOSE, kernel5);
  } finally {
    dilated?.dispose();
    edges?.dispose();
  }
}

cv.Mat _buildAdaptiveClosed(cv.Mat blurred, cv.Mat kernel5) {
  cv.Mat? adapt;
  try {
    adapt = cv.adaptiveThreshold(
      blurred,
      255,
      cv.ADAPTIVE_THRESH_GAUSSIAN_C,
      cv.THRESH_BINARY_INV,
      21,
      7,
    );
    return cv.morphologyEx(adapt, cv.MORPH_CLOSE, kernel5);
  } finally {
    adapt?.dispose();
  }
}

cv.Mat? _buildSaturationCannyClosed(
  cv.Mat bgr,
  cv.Mat kernel3,
  cv.Mat kernel5,
) {
  cv.Mat? hsv;
  cv.VecMat? channels;
  cv.Mat? satBlur;
  try {
    hsv = cv.cvtColor(bgr, cv.COLOR_BGR2HSV);
    channels = cv.split(hsv);
    if (channels.length < 2) return null;
    final sat = channels[1];
    satBlur = cv.gaussianBlur(sat, (7, 7), 0);
    final med = _medianGray(satBlur);
    return _buildAutoCannyClosed(
      satBlur,
      med,
      kernel3,
      kernel5,
      minLo: 40.0,
      minHi: 90.0,
    );
  } finally {
    satBlur?.dispose();
    if (channels != null) {
      for (var i = 0; i < channels.length; i++) {
        channels[i].dispose();
      }
      channels.dispose();
    }
    hsv?.dispose();
  }
}

int _medianGray(cv.Mat gray) {
  final Uint8List bytes = gray.data;
  if (bytes.isEmpty) return 128;
  final hist = Int32List(256);
  for (var i = 0; i < bytes.length; i++) {
    hist[bytes[i]]++;
  }
  final mid = bytes.length >> 1;
  var acc = 0;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= mid) return v;
  }
  return 128;
}

class _ScoredQuad {
  const _ScoredQuad(this.quad, this.score);
  final Quad quad;
  final double score;
}

_ScoredQuad? _bestContourQuad(cv.Mat map, double w, double h) {
  final (contours, hierarchy) = cv.findContours(
    map,
    cv.RETR_EXTERNAL,
    cv.CHAIN_APPROX_SIMPLE,
  );
  try {
    if (contours.isEmpty) return null;

    final indexed = <({int idx, double area})>[];
    for (var i = 0; i < contours.length; i++) {
      final area = cv.contourArea(contours[i]);
      if (area > 0) indexed.add((idx: i, area: area));
    }
    indexed.sort((a, b) => b.area.compareTo(a.area));

    final topCount = math.min(5, indexed.length);
    Quad? bestQuad;
    var bestScore = -1.0;

    for (var i = 0; i < topCount; i++) {
      final contour = contours[indexed[i].idx];
      cv.Mat? hullMat;
      cv.VecPoint? hull;
      try {
        hullMat = cv.convexHull(contour);
        hull = cv.VecPoint.fromMat(hullMat);
        final peri = cv.arcLength(hull, true);
        if (peri <= 1e-3) continue;

        for (final epsRatio in const [0.02, 0.03, 0.05]) {
          final approx = cv.approxPolyDP(hull, epsRatio * peri, true);
          try {
            if (approx.length != 4) continue;
            final pts = <Offset>[
              for (var k = 0; k < 4; k++)
                Offset(approx[k].x.toDouble(), approx[k].y.toDouble()),
            ];
            final quad = sortCorners(pts);
            final score = scoreQuad(quad, w, h);
            if (score > bestScore) {
              bestScore = score;
              bestQuad = quad;
            }
          } finally {
            approx.dispose();
          }
        }
      } finally {
        hull?.dispose();
        hullMat?.dispose();
      }
    }

    if (bestQuad == null || bestScore < 0) return null;
    return _ScoredQuad(bestQuad, bestScore);
  } finally {
    hierarchy.dispose();
    contours.dispose();
  }
}

_ScoredQuad? _houghFallbackQuad(cv.Mat edges, int w, int h) {
  final minDim = math.min(w, h).toDouble();
  final lines = cv.HoughLinesP(
    edges,
    1.0,
    math.pi / 180.0,
    60,
    minLineLength: 0.25 * minDim,
    maxLineGap: 20.0,
  );
  try {
    if (lines.isEmpty || lines.rows < 4) return null;

    final horizontals = <_LineSeg>[];
    final verticals = <_LineSeg>[];

    for (var i = 0; i < lines.rows; i++) {
      final v = lines.at<cv.Vec4i>(i, 0);
      final seg = _LineSeg(
        Offset(v.val1.toDouble(), v.val2.toDouble()),
        Offset(v.val3.toDouble(), v.val4.toDouble()),
      );
      v.dispose();
      final dx = (seg.b.dx - seg.a.dx).abs();
      final dy = (seg.b.dy - seg.a.dy).abs();
      final angleDeg = math.atan2(dy, dx) * 180.0 / math.pi;
      if (angleDeg < 30.0) {
        horizontals.add(seg);
      } else if (angleDeg > 60.0) {
        verticals.add(seg);
      }
    }

    if (horizontals.length < 2 || verticals.length < 2) return null;

    horizontals.sort((a, b) => a.midY.compareTo(b.midY));
    verticals.sort((a, b) => a.midX.compareTo(b.midX));

    final top = horizontals.first;
    final bottom = horizontals.last;
    final left = verticals.first;
    final right = verticals.last;

    final pTL = _intersect(top, left);
    final pTR = _intersect(top, right);
    final pBR = _intersect(bottom, right);
    final pBL = _intersect(bottom, left);
    if (pTL == null || pTR == null || pBR == null || pBL == null) return null;

    final pts = [pTL, pTR, pBR, pBL];
    for (final p in pts) {
      if (p.dx < -0.1 * w ||
          p.dx > 1.1 * w ||
          p.dy < -0.1 * h ||
          p.dy > 1.1 * h) {
        return null;
      }
    }

    final quad = sortCorners(pts);
    final score = scoreQuad(quad, w.toDouble(), h.toDouble());
    if (score < 0) return null;
    return _ScoredQuad(quad, score);
  } finally {
    lines.dispose();
  }
}

class _LineSeg {
  const _LineSeg(this.a, this.b);
  final Offset a;
  final Offset b;

  double get midX => (a.dx + b.dx) * 0.5;
  double get midY => (a.dy + b.dy) * 0.5;
}

Offset? _intersect(_LineSeg l1, _LineSeg l2) {
  final a1 = l1.b.dy - l1.a.dy;
  final b1 = l1.a.dx - l1.b.dx;
  final c1 = a1 * l1.a.dx + b1 * l1.a.dy;

  final a2 = l2.b.dy - l2.a.dy;
  final b2 = l2.a.dx - l2.b.dx;
  final c2 = a2 * l2.a.dx + b2 * l2.a.dy;

  final det = a1 * b2 - a2 * b1;
  if (det.abs() < 1e-6) return null;
  return Offset((b2 * c1 - b1 * c2) / det, (a1 * c2 - a2 * c1) / det);
}
