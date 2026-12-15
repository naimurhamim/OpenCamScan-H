import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:opencamscan/models/filter_type.dart';
import 'package:opencamscan/scanner/detector.dart';
import 'package:opencamscan/scanner/enhancer.dart';
import 'package:opencamscan/scanner/geometry.dart';
import 'package:opencamscan/scanner/opencv_engine.dart';
import 'package:opencamscan/scanner/quad_tracker.dart';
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

void _drawHollowBox(
  cv.Mat canvas,
  int x,
  int y,
  int width,
  int height,
  cv.Scalar strokeColor, {
  int stroke = 4,
}) {
  final rois = [
    cv.Rect(x, y, width, stroke),
    cv.Rect(x, y + height - stroke, width, stroke),
    cv.Rect(x, y, stroke, height),
    cv.Rect(x + width - stroke, y, stroke, height),
  ];
  for (final r in rois) {
    final strip = cv.Mat.fromMat(canvas, roi: r);
    strip.setTo(strokeColor);
    strip.dispose();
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

    test('detects printed document with text lines and uneven shadow on light textured desk', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final desk = cv.Mat.create(rows: h, cols: w, r: 162, g: 148, b: 132);
      final noise = cv.Mat.randn(
        h,
        w,
        cv.MatType.CV_8UC3,
        mean: cv.Scalar.all(0),
        std: cv.Scalar.all(6),
      );
      final scene = cv.add(desk, noise);
      const truthPx = Quad(
        tl: Offset(130, 65),
        tr: Offset(505, 85),
        br: Offset(525, 420),
        bl: Offset(110, 395),
      );
      _drawQuadDocument(scene, truthPx, cv.Scalar(240, 240, 238, 255));

      // Draw realistic dark printed text rows strictly inside the page.
      for (var row = 0; row < 11; row++) {
        final y = 115 + row * 24;
        final lineW = row.isOdd ? 290 : 320;
        final roi = cv.Rect(160, y, lineW, 4);
        final lineMat = cv.Mat.fromMat(scene, roi: roi);
        lineMat.setTo(cv.Scalar(38, 38, 42, 255));
        lineMat.dispose();
      }

      // Apply diagonal lighting gradient / shadow across the entire scene.
      final data = scene.data;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final shade = 0.60 + 0.25 * (x / w) + 0.15 * (y / h);
          final idx = (y * w + x) * 3;
          data[idx] = (data[idx] * shade).round().clamp(0, 255);
          data[idx + 1] = (data[idx + 1] * shade).round().clamp(0, 255);
          data[idx + 2] = (data[idx + 2] * shade).round().clamp(0, 255);
        }
      }

      try {
        final detected = detectQuadInMat(scene);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        final maxErr = detPx.maxCornerDistance(truthPx);
        expect(maxErr, lessThanOrEqualTo(0.03 * diag));
      } finally {
        scene.dispose();
        noise.dispose();
        desk.dispose();
      }
    });

    test('detects smaller tilted document (~14% area) on bright light-gray desk', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final img = cv.Mat.create(rows: h, cols: w, r: 202, g: 204, b: 208);
      const truthPx = Quad(
        tl: Offset(210, 120),
        tr: Offset(425, 134),
        br: Offset(410, 345),
        bl: Offset(196, 330),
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

    test('detects 5-vertex chamfered corner document via approxPolyN fallback', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final img = cv.Mat.create(rows: h, cols: w, r: 44, g: 48, b: 56);
      const expectedTruth = Quad(
        tl: Offset(140, 70),
        tr: Offset(502, 80),
        br: Offset(510, 410),
        bl: Offset(130, 400),
      );
      final pts = cv.VecVecPoint.fromList([
        [
          cv.Point(140, 70),
          cv.Point(456, 78),
          cv.Point(503, 122),
          cv.Point(510, 410),
          cv.Point(130, 400),
        ],
      ]);
      cv.fillPoly(img, pts, cv.Scalar(242, 244, 246, 255));
      pts.dispose();

      try {
        final detected = detectQuadInMat(img);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        final maxErr = detPx.maxCornerDistance(expectedTruth);
        expect(maxErr, lessThanOrEqualTo(0.04 * diag));
      } finally {
        img.dispose();
      }
    });

    test('returns null on blank lightly noisy scene with no document', () {
      const w = 640;
      const h = 480;
      final base = cv.Mat.create(rows: h, cols: w, r: 185, g: 188, b: 192);
      final noise = cv.Mat.randn(
        h,
        w,
        cv.MatType.CV_8UC3,
        mean: cv.Scalar.all(0),
        std: cv.Scalar.all(4),
      );
      final blank = cv.add(base, noise);

      try {
        expect(detectQuadInMat(blank), isNull);
      } finally {
        blank.dispose();
        noise.dispose();
        base.dispose();
      }
    });

    test('OpenCvDartEngine.detectGray locates quad from subsampled strided Y plane', () async {
      const w = 1280;
      const h = 960;
      const stride = 1344;
      final truthNorm = const Quad(
        tl: Offset(0.20, 0.14),
        tr: Offset(0.80, 0.18),
        br: Offset(0.84, 0.86),
        bl: Offset(0.16, 0.82),
      );
      final truthPx = truthNorm.toPixels(w.toDouble(), h.toDouble());

      final mat = cv.Mat.zeros(h, w, cv.MatType.CV_8UC1);
      mat.setTo(cv.Scalar.all(42));
      _drawQuadDocument(mat, truthPx, cv.Scalar.all(240));

      final strided = Uint8List(stride * h);
      final raw = mat.data;
      for (var y = 0; y < h; y++) {
        strided.setRange(y * stride, y * stride + w, raw, y * w);
      }
      mat.dispose();

      final engine = OpenCvDartEngine();
      try {
        final sub = extractSubsampledYPlane(strided, w, h, stride, maxLongSide: 512);
        final detected = await engine.detectGray(sub.bytes, sub.width, sub.height);
        expect(detected, isNotNull);
        expect(
          detected!.maxCornerDistance(truthNorm),
          lessThanOrEqualTo(0.03 * math.sqrt(2.0)),
        );
      } finally {
        await engine.dispose();
      }
    });

    test('prefers outer notebook page over drawn hollow box inside', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final img = cv.Mat.create(rows: h, cols: w, r: 148, g: 138, b: 124);
      const outerTruth = Quad(
        tl: Offset(95, 50),
        tr: Offset(535, 62),
        br: Offset(550, 430),
        bl: Offset(80, 415),
      );
      _drawQuadDocument(img, outerTruth, cv.Scalar(244, 244, 240, 255));
      _drawHollowBox(img, 200, 140, 240, 190, cv.Scalar(24, 24, 28, 255));

      try {
        final detected = detectQuadInMat(img);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        expect(detPx.maxCornerDistance(outerTruth), lessThanOrEqualTo(0.03 * diag));
      } finally {
        img.dispose();
      }
    });

    test('prefers outer notebook page over solid dark filled diagram box inside', () {
      const w = 640;
      const h = 480;
      final diag = math.sqrt(w * w + h * h);

      final img = cv.Mat.create(rows: h, cols: w, r: 148, g: 138, b: 124);
      const outerTruth = Quad(
        tl: Offset(95, 50),
        tr: Offset(535, 62),
        br: Offset(550, 430),
        bl: Offset(80, 415),
      );
      _drawQuadDocument(img, outerTruth, cv.Scalar(244, 244, 240, 255));
      final innerBox = cv.Mat.fromMat(img, roi: cv.Rect(210, 145, 220, 175));
      innerBox.setTo(cv.Scalar(28, 30, 34, 255));
      innerBox.dispose();

      try {
        final detected = detectQuadInMat(img);
        expect(detected, isNotNull);
        final detPx = detected!.toPixels(w.toDouble(), h.toDouble());
        expect(detPx.maxCornerDistance(outerTruth), lessThanOrEqualTo(0.03 * diag));
      } finally {
        img.dispose();
      }
    });

    test('returns null on close-up white page containing only a drawn hollow rectangle', () {
      const w = 640;
      const h = 480;
      final page = cv.Mat.create(rows: h, cols: w, r: 244, g: 244, b: 242);
      _drawHollowBox(page, 150, 100, 340, 280, cv.Scalar(22, 22, 24, 255));

      try {
        expect(detectQuadInMat(page), isNull);
      } finally {
        page.dispose();
      }
    });
  });

  group('warpDocument and enhanceDocument', () {
    test('preserves crisp strokes on high-resolution 2400x3200 page filters', () {
      const w = 2400;
      const h = 3200;
      final page = cv.Mat.create(rows: h, cols: w, r: 232, g: 234, b: 236);
      final textRoi = cv.Rect(300, 600, 1400, 12);
      final bar = cv.Mat.fromMat(page, roi: textRoi);
      bar.setTo(cv.Scalar(28, 28, 32, 255));
      bar.dispose();

      try {
        for (final filter in const [
          FilterType.magicColor,
          FilterType.bw,
          FilterType.grayscale,
        ]) {
          final out = enhanceDocument(page, filter: filter);
          expect(out.isEmpty, isFalse);
          expect(out.cols, w);
          expect(out.rows, h);
          // Verify both dark ink and bright paper survive enhancement crisply.
          final inkPixel = out.atPixel(606, 800).first;
          final paperPixel = out.atPixel(200, 200).first;
          expect(inkPixel, lessThan(90));
          expect(paperPixel, greaterThan(200));
          out.dispose();
        }
      } finally {
        page.dispose();
      }
    });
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

    test(
      'blackens border-connected dark background wedges around folded paper while keeping paper shadow white',
      () {
        const w = 600;
        const h = 800;
        final page = cv.Mat.create(rows: h, cols: w, r: 232, g: 228, b: 225);
        final data = page.data;

        for (var y = 0; y < h; y++) {
          final dyFold = (y - 380).abs();
          final foldFactor = dyFold < 60 ? 0.5 * (1.0 + math.cos(math.pi * dyFold / 60.0)) : 0.0;
          final leftWedgeW = y < 240 ? (70.0 * (1.0 - y / 240.0)).round() : 0;
          final rightWedgeW = y < 180 ? (80.0 * (1.0 - y / 180.0)).round() : 0;

          for (var x = 0; x < w; x++) {
            final idx = (y * w + x) * 3;
            if (x < leftWedgeW || x >= w - rightWedgeW) {
              data[idx] = 35;
              data[idx + 1] = 38;
              data[idx + 2] = 42;
            } else if (foldFactor > 0) {
              data[idx] = (225 - 70 * foldFactor).round();
              data[idx + 1] = (228 - 70 * foldFactor).round();
              data[idx + 2] = (232 - 70 * foldFactor).round();
            }
          }
        }

        // Interior dark printed text bars.
        for (final yBar in const [200, 520]) {
          final bar = cv.Mat.fromMat(page, roi: cv.Rect(120, yBar, 360, 10));
          bar.setTo(cv.Scalar(28, 28, 32, 255));
          bar.dispose();
        }

        try {
          for (final filter in const [
            FilterType.magicColor,
            FilterType.grayscale,
            FilterType.bw,
          ]) {
            final out = enhanceDocument(page, filter: filter);
            try {
              for (final ch in out.atPixel(20, 10)) {
                expect(ch, lessThan(15), reason: '$filter left BG wedge should be black');
              }
              for (final ch in out.atPixel(20, w - 10)) {
                expect(ch, lessThan(15), reason: '$filter top-right BG wedge should be black');
              }
              for (final ch in out.atPixel(120, 300)) {
                expect(ch, greaterThan(195), reason: '$filter paper should stay white');
              }
              final shadowMin = filter == FilterType.grayscale ? 185 : 195;
              for (final ch in out.atPixel(380, 300)) {
                expect(ch, greaterThan(shadowMin), reason: '$filter center fold shadow should be white');
              }
              for (final ch in out.atPixel(380, 20)) {
                expect(ch, greaterThan(shadowMin), reason: '$filter edge fold shadow should stay white');
              }
              expect(out.atPixel(205, 300).first, lessThan(90));
            } finally {
              out.dispose();
            }
          }

          final originalOut = enhanceDocument(page, filter: FilterType.original);
          try {
            final origBg = originalOut.atPixel(20, 10);
            expect(origBg[0], inInclusiveRange(25, 60));
            expect(origBg[1], inInclusiveRange(25, 60));
            expect(origBg[2], inInclusiveRange(25, 60));
          } finally {
            originalOut.dispose();
          }

          final lightenOut = enhanceDocument(page, filter: FilterType.lighten);
          try {
            expect(lightenOut.atPixel(20, 10).first, greaterThan(45));
          } finally {
            lightenOut.dispose();
          }
        } finally {
          page.dispose();
        }
      },
    );

    test(
      'blackens colored wooden desk background while preserving interior blue stamp',
      () {
        const w = 600;
        const h = 800;
        final page = cv.Mat.create(rows: h, cols: w, r: 234, g: 230, b: 228);
        final data = page.data;

        for (var y = 0; y < h; y++) {
          final blWedgeW = y >= 560 ? (90.0 * (y - 560) / 240.0).round() : 0;
          final rightBowW = (y >= 140 && y <= 500)
              ? (48.0 * math.sin(math.pi * (y - 140) / 360.0)).round()
              : 0;
          for (var x = 0; x < w; x++) {
            if (x < blWedgeW || x >= w - rightBowW) {
              final idx = (y * w + x) * 3;
              data[idx] = 80;
              data[idx + 1] = 125;
              data[idx + 2] = 168;
            }
          }
        }

        // Hollow interior blue stamp outline so local paper estimate preserves stroke hue.
        for (final rect in [
          cv.Rect(240, 350, 120, 8),
          cv.Rect(240, 412, 120, 8),
          cv.Rect(240, 350, 8, 70),
          cv.Rect(352, 350, 8, 70),
        ]) {
          final stroke = cv.Mat.fromMat(page, roi: rect);
          stroke.setTo(cv.Scalar(210, 90, 40, 255));
          stroke.dispose();
        }

        try {
          final out = enhanceDocument(page, filter: FilterType.magicColor);
          try {
            for (final ch in out.atPixel(780, 15)) {
              expect(ch, lessThan(15));
            }
            for (final ch in out.atPixel(320, w - 10)) {
              expect(ch, lessThan(15));
            }
            for (final ch in out.atPixel(200, 300)) {
              expect(ch, greaterThan(195));
            }
            final stampPx = out.atPixel(354, 300);
            expect(stampPx[0], greaterThan(120));
            expect(stampPx[0] - stampPx[2], greaterThan(60));
          } finally {
            out.dispose();
          }
        } finally {
          page.dispose();
        }
      },
    );

    test(
      'does not falsely blacken flat shaded white paper with no exterior background',
      () {
        const w = 600;
        const h = 800;
        final page = cv.Mat.zeros(h, w, cv.MatType.CV_8UC3);
        final data = page.data;

        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final t = 0.5 * (x / (w - 1) + y / (h - 1));
            final v = (135 + 100 * t).round().clamp(0, 255);
            final idx = (y * w + x) * 3;
            data[idx] = v;
            data[idx + 1] = (v + 1).clamp(0, 255);
            data[idx + 2] = (v + 3).clamp(0, 255);
          }
        }

        final bar = cv.Mat.fromMat(page, roi: cv.Rect(140, 400, 320, 8));
        bar.setTo(cv.Scalar(28, 28, 32, 255));
        bar.dispose();

        try {
          final out = enhanceDocument(page, filter: FilterType.magicColor);
          try {
            for (final pt in [
              const (12, 12),
              (12, w - 12),
              (h - 12, 12),
              (h - 12, w - 12),
            ]) {
              for (final ch in out.atPixel(pt.$1, pt.$2)) {
                expect(ch, greaterThan(190), reason: 'corner $pt should stay white');
              }
            }
            for (final ch in out.atPixel(250, 300)) {
              expect(ch, greaterThan(195));
            }
            expect(out.atPixel(404, 300).first, lessThan(90));
          } finally {
            out.dispose();
          }
        } finally {
          page.dispose();
        }
      },
    );
  });
}
