import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:opencamscan/app.dart';
import 'package:opencamscan/models/scan_document.dart';
import 'package:opencamscan/models/scan_page.dart';
import 'package:opencamscan/models/watermark_config.dart';
import 'package:opencamscan/providers/documents_provider.dart';
import 'package:opencamscan/scanner/scanner_engine.dart';
import 'package:opencamscan/screens/signature_pad_screen.dart';
import 'package:opencamscan/screens/tools_screen.dart';
import 'package:opencamscan/screens/watermark_screen.dart';
import 'package:opencamscan/services/page_compositor.dart';
import 'package:opencamscan/services/signature_service.dart';
import 'package:opencamscan/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _writeSampleJpg(String path, int width, int height, int r, int g, int b) {
  final mat = cv.Mat.create(rows: height, cols: width, r: r, g: g, b: b);
  try {
    final (ok, bytes) = cv.imencode('.jpg', mat);
    if (!ok) throw StateError('Sample JPG encoding failed');
    File(path).writeAsBytesSync(bytes, flush: true);
  } finally {
    mat.dispose();
  }
}

void main() {
  test('WatermarkConfig defaults and copyWith preserve configuration', () {
    const base = WatermarkConfig();
    expect(base.text, 'CONFIDENTIAL');
    expect(base.tiled, isTrue);
    expect(WatermarkConfig.presetColors, hasLength(4));

    final custom = base.copyWith(
      text: 'DRAFT ONLY',
      opacity: 0.45,
      tiled: false,
      angleDegrees: -15.0,
    );
    expect(custom.text, 'DRAFT ONLY');
    expect(custom.opacity, 0.45);
    expect(custom.tiled, isFalse);
    expect(custom.angleDegrees, -15.0);
    expect(custom.colorValue, base.colorValue);
  });

  test('SignatureService lists, saves, and deletes PNGs sorted newest first', () async {
    final tmpRoot = await Directory.systemTemp.createTemp('opencamscan_sigs_');
    addTearDown(() async {
      if (tmpRoot.existsSync()) await tmpRoot.delete(recursive: true);
    });

    final service = SignatureService(rootProvider: () async => tmpRoot);
    expect(await service.listSignatures(), isEmpty);

    // Create a 16x16 transparent PNG via OpenCV.
    final mat = cv.Mat.zeros(16, 16, cv.MatType.CV_8UC4);
    final (_, pngBytes) = cv.imencode('.png', mat);
    mat.dispose();

    final first = await service.saveSignaturePngBytes(pngBytes);
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final second = await service.saveSignaturePngBytes(pngBytes);

    final listed = await service.listSignatures();
    expect(listed.map((f) => f.path).toList(), [second.path, first.path]);

    await service.deleteSignature(first.path);
    final remaining = await service.listSignatures();
    expect(remaining.map((f) => f.path).toList(), [second.path]);
  });

  test('PageCompositor.extractSignaturePng produces tight 4-channel transparent PNG', () async {
    final tmpDir = await Directory.systemTemp.createTemp('opencamscan_sig_ext_');
    addTearDown(() async {
      if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
    });

    final paperPath = '${tmpDir.path}${Platform.pathSeparator}paper_sig.jpg';
    final outPngPath = '${tmpDir.path}${Platform.pathSeparator}extracted.png';

    final paper = cv.Mat.create(rows: 160, cols: 280, r: 248, g: 248, b: 248);
    cv.rectangle(
      paper,
      cv.Rect(80, 60, 110, 12),
      cv.Scalar(18, 22, 28, 255),
      thickness: -1,
    );
    final (_, paperJpg) = cv.imencode('.jpg', paper);
    paper.dispose();
    await File(paperPath).writeAsBytes(paperJpg, flush: true);

    await PageCompositor.extractSignaturePng(
      srcImagePath: paperPath,
      outPngPath: outPngPath,
      inkColorValue: 0xFF1D4ED8,
    );

    final extracted = cv.imread(outPngPath, flags: cv.IMREAD_UNCHANGED);
    try {
      expect(extracted.isEmpty, isFalse);
      expect(extracted.channels, 4);
      // Cropped tightly around ink (+12px padding), noticeably smaller than 280x160.
      expect(extracted.cols, lessThan(200));
      expect(extracted.rows, lessThan(100));

      final cornerAlpha = extracted.atPixel(0, 0)[3].toInt();
      final inkPixel = extracted.atPixel(
        extracted.rows ~/ 2,
        extracted.cols ~/ 2,
      );
      expect(cornerAlpha, lessThan(20));
      expect(inkPixel[3].toInt(), greaterThan(180));
      // Blue ink tinted (#1D4ED8 -> B=216, R=29 in BGRA).
      expect(inkPixel[0].toInt(), greaterThan(inkPixel[2].toInt()));
    } finally {
      extracted.dispose();
    }
  });

  testWidgets('PageCompositor composes A4 ID card, watermark, and signature outputs', (
    tester,
  ) async {
    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_comp_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpDir != null && tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });
    });

    final sep = Platform.pathSeparator;
    final frontPath = '${tmpDir!.path}${sep}front.jpg';
    final backPath = '${tmpDir.path}${sep}back.jpg';
    final a4OutPath = '${tmpDir.path}${sep}id_a4.jpg';
    final sigPngPath = '${tmpDir.path}${sep}sig.png';
    final signedOutPath = '${tmpDir.path}${sep}signed.jpg';
    final wmOutPath = '${tmpDir.path}${sep}watermarked.jpg';

    await tester.runAsync(() async {
      _writeSampleJpg(frontPath, 480, 300, 47, 91, 255);
      _writeSampleJpg(backPath, 480, 300, 255, 107, 74);

      await PageCompositor.composeIdCardA4Page(
        frontPath: frontPath,
        backPath: backPath,
        outPath: a4OutPath,
      );

      final a4Mat = cv.imread(a4OutPath, flags: cv.IMREAD_COLOR);
      try {
        expect(a4Mat.cols, PageCompositor.a4WidthPx);
        expect(a4Mat.rows, PageCompositor.a4HeightPx);
        // Top margin stays white background.
        final topPixel = a4Mat.atPixel(20, 20);
        expect(topPixel[0].toInt(), greaterThan(240));
      } finally {
        a4Mat.dispose();
      }

      // Create opaque dark 80x30 PNG signature and composite onto front.jpg.
      final sigMat = cv.Mat.zeros(30, 80, cv.MatType.CV_8UC4);
      sigMat.setTo(cv.Scalar(17, 24, 39, 255));
      final (_, sigPngBytes) = cv.imencode('.png', sigMat);
      sigMat.dispose();
      await File(sigPngPath).writeAsBytes(sigPngBytes, flush: true);

      await PageCompositor.compositeSignatureOnPage(
        basePagePath: frontPath,
        signaturePngPath: sigPngPath,
        normCenterX: 0.5,
        normCenterY: 0.5,
        normWidth: 0.4,
        rotationRadians: 0.0,
        outPath: signedOutPath,
      );

      final signedMat = cv.imread(signedOutPath, flags: cv.IMREAD_COLOR);
      try {
        expect(signedMat.cols, 480);
        expect(signedMat.rows, 300);
        // Center pixel darkened by the placed signature.
        final center = signedMat.atPixel(150, 240);
        expect(center[2].toInt(), lessThan(50));
      } finally {
        signedMat.dispose();
      }

      await PageCompositor.compositeWatermarkOnPage(
        basePagePath: backPath,
        config: const WatermarkConfig(
          text: 'APPROVED',
          tiled: true,
          opacity: 0.4,
        ),
        outPath: wmOutPath,
      );
      expect(File(wmOutPath).existsSync(), isTrue);
      expect(File(wmOutPath).lengthSync(), greaterThan(1000));
    });
  });

  testWidgets('ToolsScreen shows ID Cards, Sign, and Watermark actions cleanly', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_tools_v102_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    await tester.pumpWidget(
      OpenCamScanApp(
        skipSplash: true,
        storageService: storage,
        autoCheckUpdates: false,
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );

    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();

    expect(find.text('ID Cards'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Sign'), findsOneWidget);
    expect(find.text('Watermark'), findsOneWidget);

    final roadmapFinder = find.textContaining('Offline OCR Text, Google Drive Backup');
    final toolsScrollable = find.descendant(
      of: find.byType(ToolsScreen),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      roadmapFinder,
      250.0,
      scrollable: toolsScrollable,
    );
    await tester.pumpAndSettle();
    expect(roadmapFinder, findsOneWidget);
  });

  testWidgets('SignaturePadScreen and WatermarkScreen render controls without overflow', (
    tester,
  ) async {
    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_ui_v102_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpDir != null && tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });
    });

    final sep = Platform.pathSeparator;
    final samplePath = '${tmpDir!.path}${sep}page.jpg';
    await tester.runAsync(
      () async => _writeSampleJpg(samplePath, 300, 400, 240, 244, 250),
    );

    final sigService = SignatureService(rootProvider: () async => tmpDir);
    await tester.pumpWidget(
      MaterialApp(
        home: SignaturePadScreen(signatureService: sigService),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('New Signature'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Scan Paper Signature'), findsOneWidget);

    final storage = StorageService(rootProvider: () async => tmpDir);
    final engine = _NoopScannerEngine();
    final docsProvider = DocumentsProvider(storage: storage, engine: engine);
    final now = DateTime(2026, 12, 13, 18, 0);
    final doc = ScanDocument(
      id: 'doc-wm',
      title: 'Contract',
      createdAt: now,
      updatedAt: now,
      pages: [
        ScanPage(
          id: 'p1',
          originalPath: samplePath,
          processedPath: samplePath,
          thumbPath: samplePath,
          quad: Quad.fullInset(0.0),
          filter: FilterType.original,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => WatermarkScreen(document: doc),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add Watermark'), findsOneWidget);
    expect(find.text('Tiled'), findsOneWidget);
    expect(find.text('Single'), findsOneWidget);
    expect(find.text('Apply'), findsOneWidget);
    expect(find.text('CONFIDENTIAL'), findsOneWidget);

    docsProvider.dispose();
  });

  test('DocumentsProvider.replacePageProcessedImage updates output while preserving originalPath', () async {
    final tmpRoot = await Directory.systemTemp.createTemp('opencamscan_replace_');
    addTearDown(() async {
      if (tmpRoot.existsSync()) await tmpRoot.delete(recursive: true);
    });

    final sep = Platform.pathSeparator;
    final origPath = '${tmpRoot.path}${sep}orig.jpg';
    final procPath = '${tmpRoot.path}${sep}proc.jpg';
    final thumbPath = '${tmpRoot.path}${sep}thumb.jpg';
    final editedTempPath = '${tmpRoot.path}${sep}edited.jpg';

    _writeSampleJpg(origPath, 200, 300, 250, 250, 250);
    _writeSampleJpg(procPath, 200, 300, 220, 220, 220);
    _writeSampleJpg(thumbPath, 100, 150, 220, 220, 220);
    _writeSampleJpg(editedTempPath, 200, 300, 10, 20, 200);

    final storage = StorageService(rootProvider: () async => tmpRoot);
    final oldTime = DateTime(2026, 12, 13, 10, 0);
    await storage.saveDocuments([
      ScanDocument(
        id: 'doc-1',
        title: 'Agreement',
        createdAt: oldTime,
        updatedAt: oldTime,
        pages: [
          ScanPage(
            id: 'p-1',
            originalPath: origPath,
            processedPath: procPath,
            thumbPath: thumbPath,
            quad: Quad.fullInset(0.0),
            filter: FilterType.original,
          ),
        ],
      ),
    ]);

    final provider = DocumentsProvider(
      storage: storage,
      engine: _NoopScannerEngine(),
    );
    await provider.load();
    await provider.replacePageProcessedImage('doc-1', 'p-1', editedTempPath);

    final updated = provider.findById('doc-1')!;
    expect(updated.updatedAt.isAfter(oldTime), isTrue);
    expect(updated.pages.single.originalPath, origPath);
    expect(File(procPath).readAsBytesSync(), File(editedTempPath).readAsBytesSync());
    expect(File(thumbPath).existsSync(), isTrue);
    provider.dispose();
  });
}

class _NoopScannerEngine extends ScannerEngine {
  @override
  Future<Quad?> detectGray(Uint8List gray, int w, int h) async => null;

  @override
  Future<Quad?> detectImageFile(String path) async => null;

  @override
  Future<String> process(
    String srcPath,
    Quad quad,
    int rotation,
    FilterType filter,
    double brightness,
    double contrast,
    String outPath, {
    bool autoFlatten = false,
  }) async =>
      outPath;

  @override
  Future<void> thumbnail(String src, String out, int maxSide) async {
    if (File(src).existsSync()) {
      await File(src).copy(out);
    }
  }

  @override
  Future<void> dispose() async {}
}
