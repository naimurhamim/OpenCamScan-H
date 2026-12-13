import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/watermark_config.dart';

/// Paints a single or tiled [WatermarkConfig] across [size], scaled proportionally to [size.shortestSide]
/// so on-screen previews and full-resolution exported pages match 1:1.
void paintWatermark(Canvas canvas, Size size, WatermarkConfig config) {
  final label = config.text.trim();
  if (label.isEmpty || size.isEmpty) return;

  final baseScale = size.shortestSide / 420.0;
  final scaledFontSize = (config.fontSize * baseScale).clamp(10.0, 260.0);
  final effectiveAlpha = config.opacity.clamp(0.05, 0.85);
  final paintColor = Color(config.colorValue).withValues(alpha: effectiveAlpha);

  final painter = TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(
        color: paintColor,
        fontSize: scaledFontSize,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.2,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: size.width * 1.8);

  if (painter.width <= 0 || painter.height <= 0) return;

  final angleRad = config.angleDegrees * math.pi / 180.0;
  canvas.save();
  canvas.clipRect(Offset.zero & size);
  canvas.translate(size.width / 2.0, size.height / 2.0);
  canvas.rotate(angleRad);

  if (!config.tiled) {
    painter.paint(canvas, Offset(-painter.width / 2.0, -painter.height / 2.0));
  } else {
    final diag = math.sqrt(size.width * size.width + size.height * size.height);
    final halfSpan = diag * 0.65;
    final stepX = math.max(
      painter.width + scaledFontSize * 2.4,
      size.width * 0.42,
    );
    final stepY = math.max(
      painter.height + scaledFontSize * 3.0,
      size.height * 0.22,
    );

    var row = 0;
    for (var y = -halfSpan; y <= halfSpan; y += stepY) {
      final rowOffset = row.isOdd ? stepX * 0.5 : 0.0;
      for (var x = -halfSpan - rowOffset; x <= halfSpan; x += stepX) {
        painter.paint(
          canvas,
          Offset(x - painter.width / 2.0, y - painter.height / 2.0),
        );
      }
      row++;
    }
  }

  canvas.restore();
}

/// High-resolution page compositing utilities for ID cards, signatures, and watermarks.
abstract final class PageCompositor {
  static const int a4WidthPx = 1654;
  static const int a4HeightPx = 2339;
  static const int _maxCompositeLongSide = 2400;

  /// Places [frontPath] and [backPath] cleanly onto a single print-ready white A4 JPEG at [outPath].
  static Future<void> composeIdCardA4Page({
    required String frontPath,
    required String backPath,
    required String outPath,
  }) async {
    ui.Image? frontImg;
    ui.Image? backImg;
    ui.Image? composed;
    ui.Picture? picture;

    try {
      frontImg = await _decodeUiImage(frontPath);
      backImg = await _decodeUiImage(backPath);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const canvasSize = Size(1654.0, 2339.0);

      canvas.drawRect(
        Offset.zero & canvasSize,
        Paint()..color = const Color(0xFFFFFFFF),
      );

      final imgPaint = Paint()..filterQuality = FilterQuality.high;
      final borderPaint = Paint()
        ..color = const Color(0xFFD8DFE8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;

      const upperSlot = Rect.fromLTWH(160.0, 210.0, 1334.0, 845.0);
      const lowerSlot = Rect.fromLTWH(160.0, 1284.0, 1334.0, 845.0);

      _drawFittedCard(canvas, frontImg, upperSlot, imgPaint, borderPaint);
      _drawFittedCard(canvas, backImg, lowerSlot, imgPaint, borderPaint);

      picture = recorder.endRecording();
      composed = await picture.toImage(a4WidthPx, a4HeightPx);
      await _encodeUiImageToJpgFile(composed, outPath, quality: 92);
    } finally {
      composed?.dispose();
      picture?.dispose();
      backImg?.dispose();
      frontImg?.dispose();
    }
  }

  static void _drawFittedCard(
    Canvas canvas,
    ui.Image card,
    Rect slot,
    Paint imgPaint,
    Paint borderPaint,
  ) {
    final srcRect = Rect.fromLTWH(
      0,
      0,
      card.width.toDouble(),
      card.height.toDouble(),
    );
    final fitted = applyBoxFit(BoxFit.contain, srcRect.size, slot.size);
    final dstRect = Alignment.center.inscribe(fitted.destination, slot);
    canvas.drawImageRect(card, srcRect, dstRect, imgPaint);
    canvas.drawRect(dstRect, borderPaint);
  }

  /// Extracts dark signature ink from a cropped paper photo into a tight transparent PNG at [outPngPath].
  static Future<void> extractSignaturePng({
    required String srcImagePath,
    required String outPngPath,
    int inkColorValue = 0xFF111827,
  }) {
    return Isolate.run(
      () => _extractSignaturePngSync(
        srcImagePath: srcImagePath,
        outPngPath: outPngPath,
        inkColorValue: inkColorValue,
      ),
    );
  }

  /// Composites a transparent PNG signature [signaturePngPath] onto [basePagePath] at normalized coordinates.
  static Future<void> compositeSignatureOnPage({
    required String basePagePath,
    required String signaturePngPath,
    required double normCenterX,
    required double normCenterY,
    required double normWidth,
    required double rotationRadians,
    required String outPath,
  }) async {
    ui.Image? baseImg;
    ui.Image? sigImg;
    ui.Image? composed;
    ui.Picture? picture;

    try {
      baseImg = await _decodeUiImage(basePagePath);
      sigImg = await _decodeUiImage(signaturePngPath);

      final outSize = _cappedSize(baseImg.width, baseImg.height);
      final w = outSize.$1.toDouble();
      final h = outSize.$2.toDouble();

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..filterQuality = FilterQuality.high;

      canvas.drawImageRect(
        baseImg,
        Rect.fromLTWH(0, 0, baseImg.width.toDouble(), baseImg.height.toDouble()),
        Rect.fromLTWH(0, 0, w, h),
        paint,
      );

      final sigW = (normWidth * w).clamp(24.0, w * 0.95);
      final aspect = sigImg.height / math.max(1, sigImg.width);
      final sigH = sigW * aspect;

      canvas.save();
      canvas.translate(
        normCenterX.clamp(0.02, 0.98) * w,
        normCenterY.clamp(0.02, 0.98) * h,
      );
      canvas.rotate(rotationRadians);
      canvas.drawImageRect(
        sigImg,
        Rect.fromLTWH(0, 0, sigImg.width.toDouble(), sigImg.height.toDouble()),
        Rect.fromCenter(center: Offset.zero, width: sigW, height: sigH),
        paint,
      );
      canvas.restore();

      picture = recorder.endRecording();
      composed = await picture.toImage(outSize.$1, outSize.$2);
      await _encodeUiImageToJpgFile(composed, outPath, quality: 92);
    } finally {
      composed?.dispose();
      picture?.dispose();
      sigImg?.dispose();
      baseImg?.dispose();
    }
  }

  /// Renders [config] onto [basePagePath] at full resolution and writes a JPEG to [outPath].
  static Future<void> compositeWatermarkOnPage({
    required String basePagePath,
    required WatermarkConfig config,
    required String outPath,
  }) async {
    ui.Image? baseImg;
    ui.Image? composed;
    ui.Picture? picture;

    try {
      baseImg = await _decodeUiImage(basePagePath);
      final outSize = _cappedSize(baseImg.width, baseImg.height);
      final w = outSize.$1.toDouble();
      final h = outSize.$2.toDouble();

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        baseImg,
        Rect.fromLTWH(0, 0, baseImg.width.toDouble(), baseImg.height.toDouble()),
        Rect.fromLTWH(0, 0, w, h),
        Paint()..filterQuality = FilterQuality.high,
      );

      paintWatermark(canvas, Size(w, h), config);

      picture = recorder.endRecording();
      composed = await picture.toImage(outSize.$1, outSize.$2);
      await _encodeUiImageToJpgFile(composed, outPath, quality: 92);
    } finally {
      composed?.dispose();
      picture?.dispose();
      baseImg?.dispose();
    }
  }

  static Future<ui.Image> _decodeUiImage(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  static (int, int) _cappedSize(int width, int height) {
    final longSide = math.max(width, height);
    if (longSide <= _maxCompositeLongSide || longSide <= 0) {
      return (math.max(1, width), math.max(1, height));
    }
    final scale = _maxCompositeLongSide / longSide;
    return (
      math.max(1, (width * scale).round()),
      math.max(1, (height * scale).round()),
    );
  }

  static Future<void> _encodeUiImageToJpgFile(
    ui.Image image,
    String outPath, {
    int quality = 92,
  }) async {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Failed to extract pixels from composed image');
    }
    final pngBytes = byteData.buffer.asUint8List();

    final jpgBytes = await Isolate.run(() {
      final decoded = cv.imdecode(pngBytes, cv.IMREAD_COLOR);
      cv.VecI32? encParams;
      try {
        if (decoded.isEmpty) {
          throw StateError('Unable to decode intermediate PNG bytes');
        }
        encParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, quality]);
        final (ok, out) = cv.imencode('.jpg', decoded, params: encParams);
        if (!ok) {
          throw StateError('JPEG encoding failed for $outPath');
        }
        return out;
      } finally {
        encParams?.dispose();
        decoded.dispose();
      }
    });

    final outFile = File(outPath);
    await outFile.parent.create(recursive: true);
    final tmpFile = File('$outPath.tmp');
    await tmpFile.writeAsBytes(jpgBytes, flush: true);
    await tmpFile.rename(outFile.path);
  }
}

void _extractSignaturePngSync({
  required String srcImagePath,
  required String outPngPath,
  required int inkColorValue,
}) {
  final raw = File(srcImagePath).readAsBytesSync();
  final src = cv.imdecode(raw, cv.IMREAD_COLOR);
  cv.Mat? resized;
  cv.Mat? gray;
  cv.Mat? small;
  cv.Mat? kernel;
  cv.Mat? dilated;
  cv.Mat? med;
  cv.Mat? bg;
  cv.Mat? bgraMat;

  try {
    if (src.isEmpty) {
      throw StateError('Unable to read signature source image at $srcImagePath');
    }

    final longSide = math.max(src.cols, src.rows);
    final cv.Mat workColor;
    if (longSide > 1200) {
      final scale = 1200.0 / longSide;
      resized = cv.resize(
        src,
        (math.max(1, (src.cols * scale).round()), math.max(1, (src.rows * scale).round())),
        interpolation: cv.INTER_AREA,
      );
      workColor = resized;
    } else {
      workColor = src;
    }

    gray = cv.cvtColor(workColor, cv.COLOR_BGR2GRAY);
    final w = gray.cols;
    final h = gray.rows;

    // Estimate uneven paper lighting with morphological close on a coarse grid.
    final bgScale = math.max(w, h) > 360 ? 360.0 / math.max(w, h) : 1.0;
    final sw = math.max(8, (w * bgScale).round());
    final sh = math.max(8, (h * bgScale).round());
    small = (sw == w && sh == h)
        ? gray.clone()
        : cv.resize(gray, (sw, sh), interpolation: cv.INTER_AREA);

    final smallMin = math.min(sw, sh);
    final dilateK = smallMin < 48 ? 5 : 15;
    final medK = smallMin < 48 ? 5 : 21;
    kernel = cv.getStructuringElement(cv.MORPH_RECT, (dilateK, dilateK));
    dilated = cv.dilate(small, kernel);
    med = cv.medianBlur(dilated, medK);
    bg = (sw == w && sh == h)
        ? med.clone()
        : cv.resize(med, (w, h), interpolation: cv.INTER_LINEAR);

    final grayBytes = _readGrayContinuous(gray, w, h);
    final bgBytes = _readGrayContinuous(bg, w, h);

    final alphas = Uint8List(w * h);
    var minX = w;
    var minY = h;
    var maxX = -1;
    var maxY = -1;

    for (var y = 0; y < h; y++) {
      final rowOffset = y * w;
      for (var x = 0; x < w; x++) {
        final idx = rowOffset + x;
        final paperLuma = math.max(1, bgBytes[idx]);
        final ratio = grayBytes[idx] / paperLuma;
        // Ink strokes are noticeably darker than the local paper surface.
        final alpha = ratio >= 0.84
            ? 0
            : (((0.86 - ratio) / 0.34).clamp(0.0, 1.0) * 255.0).round();
        alphas[idx] = alpha;
        if (alpha >= 24) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }

    if (maxX < minX || maxY < minY) {
      minX = 0;
      minY = 0;
      maxX = w - 1;
      maxY = h - 1;
    } else {
      const pad = 12;
      minX = math.max(0, minX - pad);
      minY = math.max(0, minY - pad);
      maxX = math.min(w - 1, maxX + pad);
      maxY = math.min(h - 1, maxY + pad);
    }

    final cropW = maxX - minX + 1;
    final cropH = maxY - minY + 1;
    final inkR = (inkColorValue >> 16) & 0xFF;
    final inkG = (inkColorValue >> 8) & 0xFF;
    final inkB = inkColorValue & 0xFF;

    final bgra = Uint8List(cropW * cropH * 4);
    for (var cy = 0; cy < cropH; cy++) {
      final srcRow = (minY + cy) * w + minX;
      final dstRow = cy * cropW * 4;
      for (var cx = 0; cx < cropW; cx++) {
        final a = alphas[srcRow + cx];
        final dstIdx = dstRow + cx * 4;
        bgra[dstIdx] = inkB;
        bgra[dstIdx + 1] = inkG;
        bgra[dstIdx + 2] = inkR;
        bgra[dstIdx + 3] = a;
      }
    }

    bgraMat = cv.Mat.fromList(cropH, cropW, cv.MatType.CV_8UC4, bgra);
    final (ok, pngBytes) = cv.imencode('.png', bgraMat);
    if (!ok) {
      throw StateError('Failed to encode transparent signature PNG');
    }

    final outFile = File(outPngPath);
    outFile.parent.createSync(recursive: true);
    outFile.writeAsBytesSync(pngBytes, flush: true);
  } finally {
    bgraMat?.dispose();
    bg?.dispose();
    med?.dispose();
    dilated?.dispose();
    kernel?.dispose();
    small?.dispose();
    gray?.dispose();
    resized?.dispose();
    src.dispose();
  }
}

Uint8List _readGrayContinuous(cv.Mat mat, int w, int h) {
  final raw = mat.data;
  final total = w * h;
  if (mat.isContinuous && raw.length >= total) {
    return Uint8List.sublistView(raw, 0, total);
  }
  final out = Uint8List(total);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      out[y * w + x] = mat.atU8(y, i1: x);
    }
  }
  return out;
}
