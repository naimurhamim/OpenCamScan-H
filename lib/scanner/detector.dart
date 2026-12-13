import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'geometry.dart';

/// Runs multi-candidate edge + region detection with morphological text erasure,
/// gradient edge-support scoring, `approxPolyN` fallback, and bucketed Hough
/// line intersection on a single OpenCV matrix (1-channel gray or 3-channel BGR).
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
  cv.Mat? kernel3;
  cv.Mat? kernel5;
  cv.Mat? kernel7;
  cv.Mat? kernelClose;
  cv.Mat? textErased;
  cv.Mat? textErasedBlur;
  cv.Mat? grayBlur;
  cv.Mat? gradMag;

  final cannyMaps = <cv.Mat>[];
  final regionMaps = <cv.Mat>[];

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

    kernel3 = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
    kernel5 = cv.getStructuringElement(cv.MORPH_RECT, (5, 5));
    kernel7 = cv.getStructuringElement(cv.MORPH_RECT, (7, 7));

    final closeSize = math.min(rw, rh) < 260 ? 7 : 9;
    kernelClose = cv.getStructuringElement(cv.MORPH_RECT, (closeSize, closeSize));

    // Morphological closing erases dark printed text inside bright paper so
    // Canny and Otsu see a clean solid page silhouette.
    textErased = cv.morphologyEx(
      gray,
      cv.MORPH_CLOSE,
      kernelClose,
      iterations: 3,
      borderType: cv.BORDER_REPLICATE,
    );
    textErasedBlur = cv.gaussianBlur(textErased, (5, 5), 0);
    grayBlur = cv.gaussianBlur(gray, (5, 5), 0);

    gradMag = _buildCombinedGradient(textErasedBlur, grayBlur);
    final gradBytes = _extractContinuousGrayBytes(gradMag, rw, rh);

    // 1–3: Canny edge maps at low, mid, and CLAHE-equalized contrast.
    cannyMaps.add(_buildCannyClosed(textErasedBlur, 20.0, 60.0, kernel3, kernel5));
    cannyMaps.add(_buildCannyClosed(textErasedBlur, 45.0, 130.0, kernel3, kernel5));
    final claheCanny = _buildClaheCannyClosed(textErasedBlur, kernel3, kernel5);
    if (claheCanny != null) cannyMaps.add(claheCanny);

    // 4: Bright page vs darker/textured desk via Otsu.
    regionMaps.add(_buildOtsuBrightMap(textErasedBlur, kernel5, kernel7));

    // 5: Direct Canny (preserves dark documents on light desks).
    regionMaps.add(_buildCannyClosed(grayBlur, 30.0, 95.0, kernel3, kernel5));

    // 6: Dark document vs bright background via morphological opening + inv Otsu.
    regionMaps.add(_buildOtsuDarkMap(gray, kernelClose, kernel7));

    // 7: HSV saturation maps for color stills/gallery captures.
    if (resized.channels >= 3) {
      final satMaps = _buildSaturationMaps(resized, kernel3, kernel5, kernel7);
      regionMaps.addAll(satMaps);
    }

    Quad? bestQuad;
    var bestScore = -1.0;

    void evaluateMap(cv.Mat map) {
      final result = _bestContourQuad(
        map,
        rw.toDouble(),
        rh.toDouble(),
        gradBytes,
        rw,
        rh,
      );
      if (result != null && result.score > bestScore) {
        bestScore = result.score;
        bestQuad = result.quad;
      }
    }

    for (final map in cannyMaps) {
      evaluateMap(map);
    }
    for (final map in regionMaps) {
      evaluateMap(map);
    }

    // Fallback: bucketed Hough line intersection across Canny maps.
    if (bestQuad == null) {
      for (final map in cannyMaps) {
        final houghResult = _houghFallbackQuad(map, rw, rh, gradBytes);
        if (houghResult != null && houghResult.score > bestScore) {
          bestScore = houghResult.score;
          bestQuad = houghResult.quad;
        }
      }
    }

    if (bestQuad == null) return null;
    return bestQuad!.toNormalized(rw.toDouble(), rh.toDouble()).clamped();
  } finally {
    for (final m in cannyMaps) {
      m.dispose();
    }
    for (final m in regionMaps) {
      m.dispose();
    }
    gradMag?.dispose();
    grayBlur?.dispose();
    textErasedBlur?.dispose();
    textErased?.dispose();
    kernelClose?.dispose();
    kernel7?.dispose();
    kernel5?.dispose();
    kernel3?.dispose();
    gray?.dispose();
    resized?.dispose();
  }
}

cv.Mat _buildSingleSobelMag(cv.Mat gray) {
  cv.Mat? gx;
  cv.Mat? gy;
  cv.Mat? absX;
  cv.Mat? absY;
  try {
    gx = cv.sobel(gray, cv.MatType.CV_16S, 1, 0, ksize: 3);
    gy = cv.sobel(gray, cv.MatType.CV_16S, 0, 1, ksize: 3);
    absX = cv.convertScaleAbs(gx);
    absY = cv.convertScaleAbs(gy);
    return cv.addWeighted(absX, 0.5, absY, 0.5, 0.0);
  } finally {
    absY?.dispose();
    absX?.dispose();
    gy?.dispose();
    gx?.dispose();
  }
}

cv.Mat _buildCombinedGradient(cv.Mat textErasedBlur, cv.Mat grayBlur) {
  cv.Mat? gradText;
  cv.Mat? gradRaw;
  try {
    gradText = _buildSingleSobelMag(textErasedBlur);
    gradRaw = _buildSingleSobelMag(grayBlur);
    return cv.max(gradText, gradRaw);
  } finally {
    gradRaw?.dispose();
    gradText?.dispose();
  }
}

Uint8List _extractContinuousGrayBytes(cv.Mat mat, int w, int h) {
  final raw = mat.data;
  final total = w * h;
  if (mat.isContinuous && raw.length >= total) {
    return Uint8List.fromList(Uint8List.sublistView(raw, 0, total));
  }
  final out = Uint8List(total);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      out[y * w + x] = mat.atU8(y, i1: x);
    }
  }
  return out;
}

cv.Mat _buildCannyClosed(
  cv.Mat blurred,
  double lo,
  double hi,
  cv.Mat kernel3,
  cv.Mat kernel5,
) {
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

cv.Mat? _buildClaheCannyClosed(
  cv.Mat blurred,
  cv.Mat kernel3,
  cv.Mat kernel5,
) {
  cv.CLAHE? clahe;
  cv.Mat? eq;
  try {
    clahe = cv.createCLAHE(clipLimit: 2.5, tileGridSize: (8, 8));
    eq = clahe.apply(blurred);
    return _buildCannyClosed(eq, 35.0, 105.0, kernel3, kernel5);
  } finally {
    eq?.dispose();
    clahe?.dispose();
  }
}

cv.Mat _buildOtsuBrightMap(
  cv.Mat textErasedBlur,
  cv.Mat kernel5,
  cv.Mat kernel7,
) {
  cv.Mat? bin;
  cv.Mat? opened;
  try {
    (_, bin) = cv.threshold(
      textErasedBlur,
      0,
      255,
      cv.THRESH_BINARY | cv.THRESH_OTSU,
    );
    opened = cv.morphologyEx(
      bin,
      cv.MORPH_OPEN,
      kernel5,
      borderType: cv.BORDER_REPLICATE,
    );
    return cv.morphologyEx(
      opened,
      cv.MORPH_CLOSE,
      kernel7,
      borderType: cv.BORDER_REPLICATE,
    );
  } finally {
    opened?.dispose();
    bin?.dispose();
  }
}

cv.Mat _buildOtsuDarkMap(
  cv.Mat gray,
  cv.Mat kernelClose,
  cv.Mat kernel7,
) {
  cv.Mat? opened;
  cv.Mat? blurred;
  cv.Mat? bin;
  try {
    opened = cv.morphologyEx(
      gray,
      cv.MORPH_OPEN,
      kernelClose,
      iterations: 2,
      borderType: cv.BORDER_REPLICATE,
    );
    blurred = cv.gaussianBlur(opened, (5, 5), 0);
    (_, bin) = cv.threshold(
      blurred,
      0,
      255,
      cv.THRESH_BINARY_INV | cv.THRESH_OTSU,
    );
    return cv.morphologyEx(
      bin,
      cv.MORPH_CLOSE,
      kernel7,
      borderType: cv.BORDER_REPLICATE,
    );
  } finally {
    bin?.dispose();
    blurred?.dispose();
    opened?.dispose();
  }
}

List<cv.Mat> _buildSaturationMaps(
  cv.Mat bgr,
  cv.Mat kernel3,
  cv.Mat kernel5,
  cv.Mat kernel7,
) {
  cv.Mat? hsv;
  cv.VecMat? channels;
  cv.Mat? satBlur;
  cv.Mat? bin;
  cv.Mat? opened;
  final out = <cv.Mat>[];

  try {
    hsv = cv.cvtColor(bgr, cv.COLOR_BGR2HSV);
    channels = cv.split(hsv);
    if (channels.length < 2) return out;
    final sat = channels[1];
    satBlur = cv.gaussianBlur(sat, (7, 7), 0);

    out.add(_buildCannyClosed(satBlur, 25.0, 75.0, kernel3, kernel5));

    (_, bin) = cv.threshold(
      satBlur,
      0,
      255,
      cv.THRESH_BINARY_INV | cv.THRESH_OTSU,
    );
    opened = cv.morphologyEx(
      bin,
      cv.MORPH_OPEN,
      kernel5,
      borderType: cv.BORDER_REPLICATE,
    );
    out.add(
      cv.morphologyEx(
        opened,
        cv.MORPH_CLOSE,
        kernel7,
        borderType: cv.BORDER_REPLICATE,
      ),
    );
    return out;
  } finally {
    opened?.dispose();
    bin?.dispose();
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

class _ScoredQuad {
  const _ScoredQuad(this.quad, this.score);
  final Quad quad;
  final double score;
}

_ScoredQuad? _bestContourQuad(
  cv.Mat map,
  double w,
  double h,
  Uint8List gradData,
  int gradW,
  int gradH,
) {
  final (contours, hierarchy) = cv.findContours(
    map,
    cv.RETR_LIST,
    cv.CHAIN_APPROX_SIMPLE,
  );
  try {
    if (contours.isEmpty) return null;

    final frameArea = w * h;
    final minArea = 0.07 * frameArea;
    final maxArea = 0.94 * frameArea;

    final indexed = <({int idx, double area})>[];
    for (var i = 0; i < contours.length; i++) {
      final area = cv.contourArea(contours[i]);
      if (area >= minArea && area <= maxArea) {
        indexed.add((idx: i, area: area));
      }
    }
    if (indexed.isEmpty) return null;
    indexed.sort((a, b) => b.area.compareTo(a.area));

    final topCount = math.min(8, indexed.length);
    Quad? bestQuad;
    var bestScore = -1.0;

    void tryEvaluatePoints(cv.VecPoint approx, double hullArea) {
      if (approx.length != 4) return;
      final pts = <Offset>[
        for (var k = 0; k < 4; k++)
          Offset(approx[k].x.toDouble(), approx[k].y.toDouble()),
      ];
      final quad = sortCorners(pts);
      final totalScore = _scoreCandidateWithGradient(
        quad,
        w,
        h,
        gradData,
        gradW,
        gradH,
        hullArea: hullArea,
      );
      if (totalScore != null && totalScore > bestScore) {
        bestScore = totalScore;
        bestQuad = quad;
      }
    }

    for (var i = 0; i < topCount; i++) {
      final contour = contours[indexed[i].idx];
      cv.Mat? hullMat;
      cv.VecPoint? hull;
      try {
        hullMat = cv.convexHull(contour);
        hull = cv.VecPoint.fromMat(hullMat);
        final hullArea = cv.contourArea(hull);
        if (hullArea <= 1.0) continue;
        final peri = cv.arcLength(hull, true);
        if (peri <= 1e-3) continue;

        for (final epsRatio in const [0.015, 0.025, 0.04, 0.06, 0.08]) {
          final approx = cv.approxPolyDP(hull, epsRatio * peri, true);
          try {
            if (approx.length == 4) {
              tryEvaluatePoints(approx, hullArea);
            }
          } finally {
            approx.dispose();
          }
        }

        // Always evaluate OpenCV's boundary-preserving 4-vertex polygon fit so
        // slightly rounded, shadowed, or chamfered corners don't get truncated.
        cv.VecPoint? poly4;
        try {
          poly4 = cv.approxPolyN(
            hull,
            4,
            epsilon_percentage: -1.0,
            ensure_convex: true,
          );
          tryEvaluatePoints(poly4, hullArea);
        } catch (_) {
          // Degenerate hulls can cause approxPolyN to reject; ignore.
        } finally {
          poly4?.dispose();
        }
      } finally {
        hull?.dispose();
        hullMat?.dispose();
      }
    }

    if (bestQuad == null || bestScore < 0) return null;
    return _ScoredQuad(bestQuad!, bestScore);
  } finally {
    hierarchy.dispose();
    contours.dispose();
  }
}

double? _scoreCandidateWithGradient(
  Quad quad,
  double w,
  double h,
  Uint8List gradData,
  int gradW,
  int gradH, {
  double? hullArea,
  double minEdgeSupport = 0.35,
}) {
  final geoScore = scoreQuad(quad, w, h);
  if (geoScore < 0) return null;

  var solidityScore = 1.0;
  if (hullArea != null) {
    final areaRatioToHull = quad.area / hullArea;
    if (areaRatioToHull < 0.72 || areaRatioToHull > 1.30) return null;
    solidityScore = (1.0 - (1.0 - areaRatioToHull).abs()).clamp(0.0, 1.0);
  }

  final edgeMetrics = _computeEdgeSupport(quad, gradData, gradW, gradH);
  if (edgeMetrics.borderEdges > 2 ||
      edgeMetrics.interiorEdgesSupported < 2 ||
      edgeMetrics.interiorSupport < minEdgeSupport ||
      edgeMetrics.meanSupport < minEdgeSupport ||
      edgeMetrics.edgesSupported < 3) {
    return null;
  }

  return 0.45 * geoScore +
      0.40 * edgeMetrics.interiorSupport +
      0.15 * solidityScore;
}

({
  double meanSupport,
  int edgesSupported,
  double interiorSupport,
  int interiorEdgesSupported,
  int borderEdges,
}) _computeEdgeSupport(
  Quad quad,
  Uint8List gradData,
  int w,
  int h,
) {
  if (gradData.length < w * h || w <= 4 || h <= 4) {
    return (
      meanSupport: 0.0,
      edgesSupported: 0,
      interiorSupport: 0.0,
      interiorEdgesSupported: 0,
      borderEdges: 0,
    );
  }
  const samplesPerEdge = 24;
  const gradThreshold = 16;
  final pts = quad.points;
  var totalSupport = 0.0;
  var supportedEdges = 0;
  var totalInteriorSamples = 0;
  var totalInteriorHits = 0;
  var interiorEdgesSupported = 0;
  var borderEdges = 0;

  for (var e = 0; e < 4; e++) {
    final a = pts[e];
    final b = pts[(e + 1) % 4];
    var edgeAcc = 0.0;
    var edgeInteriorSamples = 0;
    var edgeInteriorHits = 0;
    var edgeBorderSamples = 0;

    for (var s = 1; s <= samplesPerEdge; s++) {
      final t = s / (samplesPerEdge + 1);
      final px = (a.dx + (b.dx - a.dx) * t).round().clamp(0, w - 1);
      final py = (a.dy + (b.dy - a.dy) * t).round().clamp(0, h - 1);

      if (px <= 2 || px >= w - 3 || py <= 2 || py >= h - 3) {
        edgeBorderSamples++;
        edgeAcc += 0.5;
        continue;
      }

      edgeInteriorSamples++;
      totalInteriorSamples++;

      var maxGrad = 0;
      for (var dy = -2; dy <= 2; dy++) {
        final rowBase = (py + dy) * w;
        for (var dx = -2; dx <= 2; dx++) {
          final v = gradData[rowBase + px + dx];
          if (v > maxGrad) maxGrad = v;
        }
      }
      if (maxGrad >= gradThreshold) {
        edgeInteriorHits++;
        totalInteriorHits++;
        edgeAcc += 1.0;
      }
    }

    if (edgeBorderSamples > samplesPerEdge ~/ 2) {
      borderEdges++;
    }
    if (edgeInteriorSamples >= samplesPerEdge ~/ 3 &&
        edgeInteriorHits / edgeInteriorSamples >= 0.40) {
      interiorEdgesSupported++;
    }

    final edgeSupport = edgeAcc / samplesPerEdge;
    if (edgeSupport >= 0.25) supportedEdges++;
    totalSupport += edgeSupport;
  }

  return (
    meanSupport: totalSupport * 0.25,
    edgesSupported: supportedEdges,
    interiorSupport:
        totalInteriorSamples > 0 ? totalInteriorHits / totalInteriorSamples : 0.0,
    interiorEdgesSupported: interiorEdgesSupported,
    borderEdges: borderEdges,
  );
}

_ScoredQuad? _houghFallbackQuad(
  cv.Mat edges,
  int w,
  int h,
  Uint8List gradData,
) {
  final minDim = math.min(w, h).toDouble();
  final lines = cv.HoughLinesP(
    edges,
    1.0,
    math.pi / 180.0,
    50,
    minLineLength: 0.22 * minDim,
    maxLineGap: 24.0,
  );
  try {
    if (lines.isEmpty || lines.rows < 4) return null;

    final topSegs = <_LineSeg>[];
    final bottomSegs = <_LineSeg>[];
    final leftSegs = <_LineSeg>[];
    final rightSegs = <_LineSeg>[];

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
        if (seg.midY < h * 0.5) {
          topSegs.add(seg);
        } else {
          bottomSegs.add(seg);
        }
      } else if (angleDeg > 60.0) {
        if (seg.midX < w * 0.5) {
          leftSegs.add(seg);
        } else {
          rightSegs.add(seg);
        }
      }
    }

    if (topSegs.isEmpty ||
        bottomSegs.isEmpty ||
        leftSegs.isEmpty ||
        rightSegs.isEmpty) {
      return null;
    }

    int byLengthDesc(_LineSeg a, _LineSeg b) => b.length.compareTo(a.length);
    topSegs.sort(byLengthDesc);
    bottomSegs.sort(byLengthDesc);
    leftSegs.sort(byLengthDesc);
    rightSegs.sort(byLengthDesc);

    final tops = topSegs.take(3).toList(growable: false);
    final bottoms = bottomSegs.take(3).toList(growable: false);
    final lefts = leftSegs.take(3).toList(growable: false);
    final rights = rightSegs.take(3).toList(growable: false);

    Quad? bestQuad;
    var bestScore = -1.0;

    for (final top in tops) {
      for (final bottom in bottoms) {
        for (final left in lefts) {
          final pTL = _intersect(top, left);
          final pBL = _intersect(bottom, left);
          if (pTL == null || pBL == null) continue;
          if (!_inBounds(pTL, w, h) || !_inBounds(pBL, w, h)) continue;

          for (final right in rights) {
            final pTR = _intersect(top, right);
            final pBR = _intersect(bottom, right);
            if (pTR == null || pBR == null) continue;
            if (!_inBounds(pTR, w, h) || !_inBounds(pBR, w, h)) continue;

            final quad = sortCorners([pTL, pTR, pBR, pBL]);
            final score = _scoreCandidateWithGradient(
              quad,
              w.toDouble(),
              h.toDouble(),
              gradData,
              w,
              h,
              minEdgeSupport: 0.40,
            );
            if (score != null && score > bestScore) {
              bestScore = score;
              bestQuad = quad;
            }
          }
        }
      }
    }

    if (bestQuad == null || bestScore < 0) return null;
    return _ScoredQuad(bestQuad, bestScore);
  } finally {
    lines.dispose();
  }
}

bool _inBounds(Offset p, int w, int h) =>
    p.dx >= -0.08 * w &&
    p.dx <= 1.08 * w &&
    p.dy >= -0.08 * h &&
    p.dy <= 1.08 * h;

class _LineSeg {
  const _LineSeg(this.a, this.b);
  final Offset a;
  final Offset b;

  double get midX => (a.dx + b.dx) * 0.5;
  double get midY => (a.dy + b.dy) * 0.5;
  double get length => (b - a).distance;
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
