import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'geometry.dart';

/// Runs multi-candidate edge + region detection with morphological text erasure,
/// gradient edge-support scoring, inside-vs-outside region contrast filtering,
/// outer-quad enclosure priority, `approxPolyN` fallback, and bucketed Hough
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
    final gradBytes = _extractContinuousBytes(gradMag, rw, rh, 1);
    final grayBytes = _extractContinuousBytes(gray, rw, rh, 1);
    final bgrBytes = resized.channels == 3
        ? _extractContinuousBytes(resized, rw, rh, 3)
        : null;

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

    final candidates = <_CandidateQuad>[];

    for (final map in cannyMaps) {
      _collectContourCandidates(
        map,
        rw.toDouble(),
        rh.toDouble(),
        gradBytes,
        grayBytes,
        bgrBytes,
        rw,
        rh,
        candidates,
      );
    }
    for (final map in regionMaps) {
      _collectContourCandidates(
        map,
        rw.toDouble(),
        rh.toDouble(),
        gradBytes,
        grayBytes,
        bgrBytes,
        rw,
        rh,
        candidates,
      );
    }

    var bestQuad = _selectBestOuterQuad(
      candidates,
      rw.toDouble(),
      rh.toDouble(),
    );

    // Fallback: bucketed Hough line intersection across Canny maps.
    if (bestQuad == null) {
      final houghCandidates = <_CandidateQuad>[];
      for (final map in cannyMaps) {
        final hough = _houghFallbackQuad(
          map,
          rw,
          rh,
          gradBytes,
          grayBytes,
          bgrBytes,
        );
        if (hough != null) houghCandidates.add(hough);
      }
      bestQuad = _selectBestOuterQuad(
        houghCandidates,
        rw.toDouble(),
        rh.toDouble(),
      );
    }

    if (bestQuad == null) return null;
    return bestQuad.toNormalized(rw.toDouble(), rh.toDouble()).clamped();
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

Uint8List _extractContinuousBytes(cv.Mat mat, int w, int h, int channels) {
  final raw = mat.data;
  final total = w * h * channels;
  if (mat.isContinuous && raw.length >= total) {
    return Uint8List.fromList(Uint8List.sublistView(raw, 0, total));
  }
  final out = Uint8List(total);
  if (channels == 1) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        out[y * w + x] = mat.atU8(y, i1: x);
      }
    }
  } else {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = mat.atPixel(y, x);
        final base = (y * w + x) * channels;
        for (var c = 0; c < channels; c++) {
          out[base + c] = px[c].toInt();
        }
      }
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

class _CandidateQuad {
  const _CandidateQuad({
    required this.quad,
    required this.score,
    required this.area,
    required this.regionContrast,
  });

  final Quad quad;
  final double score;
  final double area;
  final double regionContrast;
}

void _collectContourCandidates(
  cv.Mat map,
  double w,
  double h,
  Uint8List gradData,
  Uint8List grayBytes,
  Uint8List? bgrBytes,
  int gradW,
  int gradH,
  List<_CandidateQuad> out,
) {
  final (contours, hierarchy) = cv.findContours(
    map,
    cv.RETR_LIST,
    cv.CHAIN_APPROX_SIMPLE,
  );
  try {
    if (contours.isEmpty) return;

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
    if (indexed.isEmpty) return;
    indexed.sort((a, b) => b.area.compareTo(a.area));

    final topCount = math.min(8, indexed.length);

    void tryEvaluatePoints(cv.VecPoint approx, double hullArea) {
      if (approx.length != 4) return;
      final pts = <Offset>[
        for (var k = 0; k < 4; k++)
          Offset(approx[k].x.toDouble(), approx[k].y.toDouble()),
      ];
      final quad = sortCorners(pts);
      final candidate = _scoreCandidate(
        quad,
        w,
        h,
        gradData,
        grayBytes,
        bgrBytes,
        gradW,
        gradH,
        hullArea: hullArea,
      );
      if (candidate != null) {
        out.add(candidate);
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
  } finally {
    hierarchy.dispose();
    contours.dispose();
  }
}

_CandidateQuad? _scoreCandidate(
  Quad quad,
  double w,
  double h,
  Uint8List gradData,
  Uint8List grayBytes,
  Uint8List? bgrBytes,
  int gradW,
  int gradH, {
  double? hullArea,
  double minEdgeSupport = 0.35,
}) {
  final geoScore = scoreQuad(quad, w, h);
  if (geoScore < 0) return null;

  final area = quad.area;
  var solidityScore = 1.0;
  if (hullArea != null) {
    final areaRatioToHull = area / hullArea;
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

  // Reject hollow boxes/tables drawn on paper (where inside & outside share the
  // same paper tone and have negligible region contrast).
  final regionMetrics =
      _computeRegionContrast(quad, grayBytes, bgrBytes, gradW, gradH);
  if (regionMetrics.meanContrast < 0.30 ||
      regionMetrics.contrastedInteriorEdges < 2) {
    return null;
  }

  final score = 0.35 * geoScore +
      0.25 * edgeMetrics.interiorSupport +
      0.30 * regionMetrics.meanContrast +
      0.10 * solidityScore;

  return _CandidateQuad(
    quad: quad,
    score: score,
    area: area,
    regionContrast: regionMetrics.meanContrast,
  );
}

/// Suppresses inner rectangles (e.g. solid figures/boxes drawn inside a notebook)
/// whenever a substantially larger valid document quad encloses them.
Quad? _selectBestOuterQuad(
  List<_CandidateQuad> candidates,
  double w,
  double h,
) {
  if (candidates.isEmpty) return null;
  final marginPx = 0.02 * math.max(w, h);

  _CandidateQuad? best;
  for (var i = 0; i < candidates.length; i++) {
    final inner = candidates[i];
    var enclosed = false;

    for (var j = 0; j < candidates.length; j++) {
      if (i == j) continue;
      final outer = candidates[j];
      if (outer.area < 1.30 * inner.area || outer.regionContrast < 0.40) {
        continue;
      }
      if (_isQuadEnclosedBy(inner.quad, outer.quad, marginPx: marginPx)) {
        enclosed = true;
        break;
      }
    }

    if (enclosed) continue;
    if (best == null || inner.score > best.score) {
      best = inner;
    }
  }

  if (best != null) return best.quad;

  // Fallback to highest score if mutual containment edge case occurs.
  var fallback = candidates.first;
  for (var i = 1; i < candidates.length; i++) {
    if (candidates[i].score > fallback.score) {
      fallback = candidates[i];
    }
  }
  return fallback.quad;
}

bool _isQuadEnclosedBy(Quad inner, Quad outer, {required double marginPx}) {
  final iPts = inner.points;
  final center = Offset(
    (iPts[0].dx + iPts[1].dx + iPts[2].dx + iPts[3].dx) * 0.25,
    (iPts[0].dy + iPts[1].dy + iPts[2].dy + iPts[3].dy) * 0.25,
  );
  if (!_isPointInQuad(center, outer, marginPx: marginPx)) {
    return false;
  }
  var cornersInside = 0;
  for (final pt in iPts) {
    if (_isPointInQuad(pt, outer, marginPx: marginPx)) {
      cornersInside++;
    }
  }
  return cornersInside >= 3;
}

bool _isPointInQuad(Offset p, Quad q, {required double marginPx}) {
  final pts = q.points;
  final cx = (pts[0].dx + pts[1].dx + pts[2].dx + pts[3].dx) * 0.25;
  final cy = (pts[0].dy + pts[1].dy + pts[2].dy + pts[3].dy) * 0.25;

  for (var e = 0; e < 4; e++) {
    final a = pts[e];
    final b = pts[(e + 1) % 4];
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-6) return false;

    var nx = -dy / len;
    var ny = dx / len;
    final midX = (a.dx + b.dx) * 0.5;
    final midY = (a.dy + b.dy) * 0.5;
    if (nx * (cx - midX) + ny * (cy - midY) < 0) {
      nx = -nx;
      ny = -ny;
    }

    final signedDist = (p.dx - a.dx) * nx + (p.dy - a.dy) * ny;
    if (signedDist < -marginPx) return false;
  }
  return true;
}

({
  double meanContrast,
  int contrastedInteriorEdges,
}) _computeRegionContrast(
  Quad quad,
  Uint8List grayBytes,
  Uint8List? bgrBytes,
  int w,
  int h,
) {
  if (grayBytes.length < w * h || w <= 8 || h <= 8) {
    return (meanContrast: 0.0, contrastedInteriorEdges: 0);
  }

  const samplesPerEdge = 16;
  const diffThreshold = 14;
  final pts = quad.points;
  final cx = (pts[0].dx + pts[1].dx + pts[2].dx + pts[3].dx) * 0.25;
  final cy = (pts[0].dy + pts[1].dy + pts[2].dy + pts[3].dy) * 0.25;
  final minDim = math.min(w, h);
  final offsets = minDim < 80 ? const [3.0, 5.0, 7.0] : const [5.0, 9.0, 13.0];

  final hasBgr = bgrBytes != null && bgrBytes.length >= w * h * 3;
  var totalInteriorSamples = 0;
  var totalHits = 0;
  var contrastedEdges = 0;

  for (var e = 0; e < 4; e++) {
    final a = pts[e];
    final b = pts[(e + 1) % 4];
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 4.0) continue;

    var nx = -dy / len;
    var ny = dx / len;
    final midX = (a.dx + b.dx) * 0.5;
    final midY = (a.dy + b.dy) * 0.5;
    if (nx * (cx - midX) + ny * (cy - midY) < 0) {
      nx = -nx;
      ny = -ny;
    }

    var edgeInterior = 0;
    var edgeHits = 0;

    for (var s = 1; s <= samplesPerEdge; s++) {
      final t = s / (samplesPerEdge + 1);
      final px = a.dx + dx * t;
      final py = a.dy + dy * t;
      final rx = px.round();
      final ry = py.round();

      if (rx <= 2 || rx >= w - 3 || ry <= 2 || ry >= h - 3) {
        continue;
      }

      edgeInterior++;
      totalInteriorSamples++;

      final ix0 = (px + offsets[0] * nx).round().clamp(0, w - 1);
      final iy0 = (py + offsets[0] * ny).round().clamp(0, h - 1);
      final ix1 = (px + offsets[1] * nx).round().clamp(0, w - 1);
      final iy1 = (py + offsets[1] * ny).round().clamp(0, h - 1);
      final ix2 = (px + offsets[2] * nx).round().clamp(0, w - 1);
      final iy2 = (py + offsets[2] * ny).round().clamp(0, h - 1);

      final ox0 = (px - offsets[0] * nx).round().clamp(0, w - 1);
      final oy0 = (py - offsets[0] * ny).round().clamp(0, h - 1);
      final ox1 = (px - offsets[1] * nx).round().clamp(0, w - 1);
      final oy1 = (py - offsets[1] * ny).round().clamp(0, h - 1);
      final ox2 = (px - offsets[2] * nx).round().clamp(0, w - 1);
      final oy2 = (py - offsets[2] * ny).round().clamp(0, h - 1);

      final int diff;
      if (hasBgr) {
        final iIdx0 = (iy0 * w + ix0) * 3;
        final iIdx1 = (iy1 * w + ix1) * 3;
        final iIdx2 = (iy2 * w + ix2) * 3;
        final oIdx0 = (oy0 * w + ox0) * 3;
        final oIdx1 = (oy1 * w + ox1) * 3;
        final oIdx2 = (oy2 * w + ox2) * 3;

        final db = (_median3(bgrBytes[iIdx0], bgrBytes[iIdx1], bgrBytes[iIdx2]) -
                _median3(bgrBytes[oIdx0], bgrBytes[oIdx1], bgrBytes[oIdx2]))
            .abs();
        final dg = (_median3(
                  bgrBytes[iIdx0 + 1],
                  bgrBytes[iIdx1 + 1],
                  bgrBytes[iIdx2 + 1],
                ) -
                _median3(
                  bgrBytes[oIdx0 + 1],
                  bgrBytes[oIdx1 + 1],
                  bgrBytes[oIdx2 + 1],
                ))
            .abs();
        final dr = (_median3(
                  bgrBytes[iIdx0 + 2],
                  bgrBytes[iIdx1 + 2],
                  bgrBytes[iIdx2 + 2],
                ) -
                _median3(
                  bgrBytes[oIdx0 + 2],
                  bgrBytes[oIdx1 + 2],
                  bgrBytes[oIdx2 + 2],
                ))
            .abs();
        diff = math.max(db, math.max(dg, dr));
      } else {
        final inMed = _median3(
          grayBytes[iy0 * w + ix0],
          grayBytes[iy1 * w + ix1],
          grayBytes[iy2 * w + ix2],
        );
        final outMed = _median3(
          grayBytes[oy0 * w + ox0],
          grayBytes[oy1 * w + ox1],
          grayBytes[oy2 * w + ox2],
        );
        diff = (inMed - outMed).abs();
      }

      if (diff >= diffThreshold) {
        edgeHits++;
        totalHits++;
      }
    }

    if (edgeInterior >= samplesPerEdge ~/ 3 &&
        edgeHits / edgeInterior >= 0.35) {
      contrastedEdges++;
    }
  }

  return (
    meanContrast: totalInteriorSamples > 0
        ? totalHits / totalInteriorSamples
        : 0.0,
    contrastedInteriorEdges: contrastedEdges,
  );
}

int _median3(int a, int b, int c) {
  if (a <= b) {
    if (b <= c) return b;
    return a <= c ? c : a;
  } else {
    if (a <= c) return a;
    return b <= c ? c : b;
  }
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

_CandidateQuad? _houghFallbackQuad(
  cv.Mat edges,
  int w,
  int h,
  Uint8List gradData,
  Uint8List grayBytes,
  Uint8List? bgrBytes,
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

    _CandidateQuad? best;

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
            final candidate = _scoreCandidate(
              quad,
              w.toDouble(),
              h.toDouble(),
              gradData,
              grayBytes,
              bgrBytes,
              w,
              h,
              minEdgeSupport: 0.40,
            );
            if (candidate != null &&
                (best == null || candidate.score > best.score)) {
              best = candidate;
            }
          }
        }
      }
    }

    return best;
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
