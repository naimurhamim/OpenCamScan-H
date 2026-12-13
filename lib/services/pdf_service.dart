import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/pdf_options.dart';

/// Generates compressed PDF documents and re-encoded JPG pages off the UI thread.
abstract final class PdfService {
  static Future<Uint8List> generatePdfBytes({
    required List<String> pagePaths,
    required PdfPageSize pageSize,
    required PdfQuality quality,
    String title = 'OpenCamScan Document',
  }) {
    final pathsCopy = List<String>.from(pagePaths);
    return Isolate.run(
      () => _buildPdfInIsolate(
        pagePaths: pathsCopy,
        pageSize: pageSize,
        quality: quality,
        title: title,
      ),
    );
  }

  static Future<List<Uint8List>> encodeJpgPages({
    required List<String> pagePaths,
    required PdfQuality quality,
  }) {
    final pathsCopy = List<String>.from(pagePaths);
    return Isolate.run(() {
      return [
        for (final path in pathsCopy) _reencodeJpg(path, quality).bytes,
      ];
    });
  }

  static Future<Uint8List> _buildPdfInIsolate({
    required List<String> pagePaths,
    required PdfPageSize pageSize,
    required PdfQuality quality,
    required String title,
  }) async {
    final doc = pw.Document(title: title, creator: 'OpenCamScan-H');

    for (final path in pagePaths) {
      final encoded = _reencodeJpg(path, quality);
      final memImage = pw.MemoryImage(encoded.bytes);

      final PdfPageFormat format;
      switch (pageSize) {
        case PdfPageSize.a4:
          format = PdfPageFormat.a4;
        case PdfPageSize.letter:
          format = PdfPageFormat.letter;
        case PdfPageSize.fitImage:
          final baseWidth = PdfPageFormat.a4.width;
          final aspectHeight =
              encoded.width > 0 ? baseWidth * encoded.height / encoded.width : PdfPageFormat.a4.height;
          format = PdfPageFormat(baseWidth, aspectHeight, marginAll: 0);
      }

      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(
            child: pw.Image(memImage, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }

    return doc.save();
  }

  static _EncodedJpg _reencodeJpg(String path, PdfQuality quality) {
    final rawBytes = File(path).readAsBytesSync();
    final src = cv.imdecode(rawBytes, cv.IMREAD_COLOR);
    cv.Mat? scaled;
    cv.VecI32? encParams;
    try {
      if (src.isEmpty) {
        throw StateError('Unable to decode image at $path');
      }
      final maxSide = quality.maxSide;
      final longSide = math.max(src.cols, src.rows);
      final cv.Mat target;
      if (maxSide > 0 && longSide > maxSide) {
        final s = maxSide / longSide;
        final nw = math.max(1, (src.cols * s).round());
        final nh = math.max(1, (src.rows * s).round());
        scaled = cv.resize(src, (nw, nh), interpolation: cv.INTER_AREA);
        target = scaled;
      } else {
        target = src;
      }

      encParams = cv.VecI32.fromList([
        cv.IMWRITE_JPEG_QUALITY,
        quality.jpegQuality,
      ]);
      final (ok, outBytes) = cv.imencode('.jpg', target, params: encParams);
      if (!ok) {
        throw StateError('Failed to encode JPEG for $path');
      }
      return _EncodedJpg(
        bytes: outBytes,
        width: target.cols,
        height: target.rows,
      );
    } finally {
      encParams?.dispose();
      scaled?.dispose();
      src.dispose();
    }
  }
}

class _EncodedJpg {
  const _EncodedJpg({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}
