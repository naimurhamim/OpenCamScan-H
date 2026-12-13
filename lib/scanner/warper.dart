import 'dart:math' as math;

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'geometry.dart';

/// Perspective-warps the region defined by [normalizedQuad] into an upright rectangle.
cv.Mat warpDocument(cv.Mat src, Quad normalizedQuad) {
  final w = src.cols.toDouble();
  final h = src.rows.toDouble();
  final px = normalizedQuad.toPixels(w, h);

  final widthTop = (px.tr - px.tl).distance;
  final widthBottom = (px.br - px.bl).distance;
  var outW = math.max(widthTop, widthBottom).round().clamp(1, 10000);

  final heightLeft = (px.bl - px.tl).distance;
  final heightRight = (px.br - px.tr).distance;
  var outH = math.max(heightLeft, heightRight).round().clamp(1, 10000);

  // Preserve full sharpness up to 3200px (>300 DPI for A4) while preventing
  // excessive memory use on 48MP/50MP sensors.
  const maxOutputSide = 3200;
  final longSide = math.max(outW, outH);
  if (longSide > maxOutputSide) {
    final scale = maxOutputSide / longSide;
    outW = math.max(1, (outW * scale).round());
    outH = math.max(1, (outH * scale).round());
  }

  final srcPts = cv.VecPoint2f.fromList([
    cv.Point2f(px.tl.dx, px.tl.dy),
    cv.Point2f(px.tr.dx, px.tr.dy),
    cv.Point2f(px.br.dx, px.br.dy),
    cv.Point2f(px.bl.dx, px.bl.dy),
  ]);
  final dstPts = cv.VecPoint2f.fromList([
    cv.Point2f(0, 0),
    cv.Point2f(outW - 1.0, 0),
    cv.Point2f(outW - 1.0, outH - 1.0),
    cv.Point2f(0, outH - 1.0),
  ]);

  cv.Mat? transform;
  try {
    transform = cv.getPerspectiveTransform2f(srcPts, dstPts);
    return cv.warpPerspective(
      src,
      transform,
      (outW, outH),
      flags: cv.INTER_CUBIC,
    );
  } finally {
    transform?.dispose();
    dstPts.dispose();
    srcPts.dispose();
  }
}
