import 'dart:math' as math;

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'geometry.dart';

/// Perspective-warps the region defined by [normalizedQuad] into an upright rectangle.
cv.Mat warpDocument(cv.Mat src, Quad normalizedQuad) =>
    _warpPerspectiveQuad(src, normalizedQuad);

/// Perspective-warps the region defined by [normalizedQuad] while retaining
/// [marginFraction] extra surrounding context on each side using edge
/// replication so downstream 3D dewarping sees real page-border pixels.
cv.Mat warpDocumentWithMargin(
  cv.Mat src,
  Quad normalizedQuad, {
  double marginFraction = 0.14,
}) =>
    _warpPerspectiveQuad(
      src,
      normalizedQuad,
      marginFraction: marginFraction,
      borderMode: cv.BORDER_REPLICATE,
    );

cv.Mat _warpPerspectiveQuad(
  cv.Mat src,
  Quad normalizedQuad, {
  double marginFraction = 0.0,
  int borderMode = cv.BORDER_CONSTANT,
}) {
  final w = src.cols.toDouble();
  final h = src.rows.toDouble();
  final px = normalizedQuad.toPixels(w, h);

  final widthTop = (px.tr - px.tl).distance;
  final widthBottom = (px.br - px.bl).distance;
  var outW = math.max(widthTop, widthBottom).round().clamp(1, 10000);

  final heightLeft = (px.bl - px.tl).distance;
  final heightRight = (px.br - px.tr).distance;
  var outH = math.max(heightLeft, heightRight).round().clamp(1, 10000);

  final clampedMargin = marginFraction.clamp(0.0, 0.35);
  var padX = (outW * clampedMargin).round();
  var padY = (outH * clampedMargin).round();
  var totalW = outW + 2 * padX;
  var totalH = outH + 2 * padY;

  // Preserve full sharpness up to 3200px (>300 DPI for A4) while preventing
  // excessive memory use on 48MP/50MP sensors.
  const maxOutputSide = 3200;
  final longSide = math.max(totalW, totalH);
  if (longSide > maxOutputSide) {
    final scale = maxOutputSide / longSide;
    outW = math.max(1, (outW * scale).round());
    outH = math.max(1, (outH * scale).round());
    padX = (outW * clampedMargin).round();
    padY = (outH * clampedMargin).round();
    totalW = outW + 2 * padX;
    totalH = outH + 2 * padY;
  }

  final srcPts = cv.VecPoint2f.fromList([
    cv.Point2f(px.tl.dx, px.tl.dy),
    cv.Point2f(px.tr.dx, px.tr.dy),
    cv.Point2f(px.br.dx, px.br.dy),
    cv.Point2f(px.bl.dx, px.bl.dy),
  ]);
  final dstPts = cv.VecPoint2f.fromList([
    cv.Point2f(padX.toDouble(), padY.toDouble()),
    cv.Point2f(padX + outW - 1.0, padY.toDouble()),
    cv.Point2f(padX + outW - 1.0, padY + outH - 1.0),
    cv.Point2f(padX.toDouble(), padY + outH - 1.0),
  ]);

  cv.Mat? transform;
  try {
    transform = cv.getPerspectiveTransform2f(srcPts, dstPts);
    return cv.warpPerspective(
      src,
      transform,
      (totalW, totalH),
      flags: cv.INTER_CUBIC,
      borderMode: borderMode,
    );
  } finally {
    transform?.dispose();
    dstPts.dispose();
    srcPts.dispose();
  }
}
