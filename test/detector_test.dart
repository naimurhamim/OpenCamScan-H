import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:opencamscan/models/filter_type.dart';
import 'package:opencamscan/scanner/detector.dart';
import 'package:opencamscan/scanner/enhancer.dart';
import 'package:opencamscan/scanner/geometry.dart';
import 'package:opencamscan/scanner/warper.dart';

void _drawQuadDocument(
  cv.Mat canvas,
  Quad truthPx,
  cv.Scalar fillColor,
) {
  final pts = cv.VecVecPoint.fromList([
    [
      cv.Point(truthPx.tl.dx.round(), truthPx.tl.dy.round()),
      cv.Point(truthPx.tr.dx.round(), truthPx.tr.dy.round()),
      cv.Point(truthPx.br.dx.round(), truthPx.br.dy.round()),
      cv.Point(truthPx.bl.dx.round(), truthPx.bl.dy.round()),
    ],
  ]);
  try {
    cv.fillPoly(canvas, pts, fillColor);
  } finally {
    pts.dispose();
  }
}

void main() {
  group('detectQuadInMat synthetic scenes', () {
    test('detects white perspective quad on dark textured noisy background', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      // Dark textured background with deterministic grid + Gaussian noise.
      final bg = cv.Mat.create(rows: h, cols: w, r: 34, g: 38, b: 46);
      final noise = cv.Mat.randn(h, w, cv.MatType.CV_8UC3,
          mean: cv.Scalar.all(0), std: cv.Scalar.all(10));
      final noisyBg = cv.add(bg, noise);
      const truthPx = Quad(
        tl: Offset(150, 75),
        tr: Offset(500, 105),
        br: Offset(530, 415),
        bl: Offset(115, 390),
      );
      _drawQuadDocument(noisyBg, truthPx, cv.Scalar(242, 244, 248, 255));

      try {
        final detected = detectQuadInMat(noisyBg);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        final maxErr = detPx.maxCornerDistance(truthPx);
        expect(maxErr, lessThanOrEqualTo(0.03 * diag));
      } finally {
        noisyBg.dispose();
        noise.dispose();
        bg.dispose();
      }
    });

    test('detects off-white paper on low-contrast light-gray background', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final img = cv.Mat.create(rows: h, cols: w, r: 205, g: 207, b: 210);
      const truthPx = Quad(
        tl: Offset(140, 65),
        tr: Offset(510, 80),
        br: Offset(525, 420),
        bl: Offset(120, 405),
      );
      _drawQuadDocument(img, truthPx, cv.Scalar(248, 248, 246, 255));

      try {
        final detected = detectQuadInMat(img);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        final maxErr = detPx.maxCornerDistance(truthPx);
        expect(maxErr, lessThanOrEqualTo(0.03 * diag));
      } finally {
        img.dispose();
      }
    });

    test('detects quad partially touching frame border', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final img = cv.Mat.create(rows: h, cols: w, r: 42, g: 45, b: 52);
      const truthPx = Quad(
        tl: Offset(0, 70),
        tr: Offset(470, 55),
        br: Offset(510, 420),
        bl: Offset(0, 405),
      );
      _drawQuadDocument(img, truthPx, cv.Scalar(245, 245, 245, 255));

      try {
        final detected = detectQuadInMat(img);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        final maxErr = detPx.maxCornerDistance(truthPx);
        expect(maxErr, lessThanOrEqualTo(0.03 * diag));
      } finally {
        img.dispose();
      }
    });
  });

  group('warpDocument and enhanceDocument', () {
    test('warps tilted checkerboard quad with expected aspect ratio', () {
      const srcW = 400;
      const srcH = 560;
      final board = cv.Mat.create(rows: srcH, cols: srcW, r: 245, g: 245, b: 245);
      // Draw dark checkerboard blocks so content is rich.
      for (var y = 0; y < srcH; y += 40) {
        for (var x = 0; x < srcW; x += 40) {
          if (((x ~/ 40) + (y ~/ 40)).isEven) {
            final roi = cv.Rect(x, y, 40, 40);
            final blk = cv.Mat.fromMat(board, roi: roi);
            blk.setTo(cv.Scalar(30, 30, 30, 255));
            blk.dispose();
          }
        }
      }

      const canvasW = 800;
      const canvasH = 800;
      const dstTruth = Quad(
        tl: Offset(190, 90),
        tr: Offset(560, 120),
        br: Offset(610, 680),
        bl: Offset(140, 650),
      );

      final srcPts = cv.VecPoint2f.fromList([
        cv.Point2f(0, 0),
        cv.Point2f(srcW - 1.0, 0),
        cv.Point2f(srcW - 1.0, srcH - 1.0),
        cv.Point2f(0, srcH - 1.0),
      ]);
      final dstPts = cv.VecPoint2f.fromList([
        cv.Point2f(dstTruth.tl.dx, dstTruth.tl.dy),
        cv.Point2f(dstTruth.tr.dx, dstTruth.tr.dy),
        cv.Point2f(dstTruth.br.dx, dstTruth.br.dy),
        cv.Point2f(dstTruth.bl.dx, dstTruth.bl.dy),
      ]);

      final transform = cv.getPerspectiveTransform2f(srcPts, dstPts);
      final scene = cv.warpPerspective(board, transform, (canvasW, canvasH));
      final warped = warpDocument(
        scene,
        dstTruth.toNormalized(canvasW.toDouble(), canvasH.toDouble()),
      );

      try {
        final expectedWidth = math.max(
          (dstTruth.tr - dstTruth.tl).distance,
          (dstTruth.br - dstTruth.bl).distance,
        );
        final expectedHeight = math.max(
          (dstTruth.bl - dstTruth.tl).distance,
          (dstTruth.br - dstTruth.tr).distance,
        );
        final expectedRatio = expectedWidth / expectedHeight;
        final actualRatio = warped.cols / warped.rows;
        expect(
          (actualRatio - expectedRatio).abs() / expectedRatio,
          lessThanOrEqualTo(0.05),
        );

        for (final filter in FilterType.values) {
          final enhanced = enhanceDocument(
            warped,
            filter: filter,
            brightness: 0.05,
            contrast: 1.1,
            rotation: 1,
          );
          expect(enhanced.isEmpty, isFalse);
          expect(enhanced.cols, warped.rows);
          expect(enhanced.rows, warped.cols);
          enhanced.dispose();
        }
      } finally {
        warped.dispose();
        scene.dispose();
        transform.dispose();
        dstPts.dispose();
        srcPts.dispose();
        board.dispose();
      }
    });
  });
}
