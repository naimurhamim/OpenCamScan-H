import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:opencamscan/models/pdf_options.dart';
import 'package:opencamscan/services/pdf_service.dart';

void main() {
  test('PdfService generates valid PDF bytes for all page size presets', () async {
    final tmpDir = await Directory.systemTemp.createTemp('opencamscan_pdf_');
    addTearDown(() async {
      if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
    });

    final samplePath = '${tmpDir.path}${Platform.pathSeparator}page.jpg';
    final mat = cv.Mat.create(rows: 800, cols: 600, r: 245, g: 245, b: 245);
    final (_, encoded) = cv.imencode('.jpg', mat);
    mat.dispose();
    await File(samplePath).writeAsBytes(encoded, flush: true);

    for (final size in PdfPageSize.values) {
      final pdfBytes = await PdfService.generatePdfBytes(
        pagePaths: [samplePath],
        pageSize: size,
        quality: PdfQuality.small,
        title: 'Test Doc',
      );
      expect(pdfBytes.length, greaterThan(200));
      // Standard PDF header starts with %PDF-
      expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
    }

    final jpgs = await PdfService.encodeJpgPages(
      pagePaths: [samplePath],
      quality: PdfQuality.small,
    );
    expect(jpgs, hasLength(1));
    expect(jpgs.first.length, greaterThan(100));
  });
}
