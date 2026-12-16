import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/models/scan_document.dart';
import 'package:opencamscan/providers/documents_provider.dart';
import 'package:opencamscan/providers/scan_session_provider.dart';
import 'package:opencamscan/providers/settings_provider.dart';
import 'package:opencamscan/scanner/scanner_engine.dart';
import 'package:opencamscan/screens/review_screen.dart';
import 'package:opencamscan/services/storage_service.dart';
import 'package:opencamscan/theme/app_theme.dart';
import 'package:opencamscan/widgets/scan_line_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Valid 1x1 opaque white PNG so Image.file decodes cleanly in widget tests.
final Uint8List _kTinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==',
);

class _FakeScannerEngine extends ScannerEngine {
  Quad? detectedQuad = const Quad(
    tl: Offset(0.1, 0.1),
    tr: Offset(0.9, 0.1),
    br: Offset(0.9, 0.9),
    bl: Offset(0.1, 0.9),
  );
  Completer<void>? processGate;
  int detectCallCount = 0;
  int detectOrientationCallCount = 0;
  int detectedRotation = 0;
  int processCallCount = 0;
  final List<FilterType> processedFilters = [];
  final List<int> processedRotations = [];
  final List<bool> processedAutoFlatten = [];

  @override
  Future<Quad?> detectGray(Uint8List gray, int w, int h) async => detectedQuad;

  @override
  Future<Quad?> detectImageFile(String path) async {
    detectCallCount++;
    return detectedQuad;
  }

  @override
  Future<int> detectOrientation(String srcPath, Quad quad) async {
    detectOrientationCallCount++;
    return detectedRotation;
  }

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
  }) async {
    processCallCount++;
    processedFilters.add(filter);
    processedRotations.add(rotation);
    processedAutoFlatten.add(autoFlatten);
    if (processGate != null && !processGate!.isCompleted) {
      await processGate!.future;
    }
    final outFile = File(outPath);
    outFile.parent.createSync(recursive: true);
    outFile.writeAsBytesSync(_kTinyPngBytes, flush: true);
    return outPath;
  }

  @override
  Future<void> thumbnail(String src, String out, int maxSide) async {
    final outFile = File(out);
    outFile.parent.createSync(recursive: true);
    outFile.writeAsBytesSync(_kTinyPngBytes, flush: true);
  }
}

void main() {
  group('SettingsProvider shutterSound & antiShake', () {
    test('defaults to true and persists updates', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = SettingsProvider();
      await provider.load();

      expect(provider.shutterSound, isTrue);
      expect(provider.antiShake, isTrue);
      expect(provider.autoCapture, isFalse);
      expect(provider.autoFlatten, isTrue);
      expect(provider.autoRotate, isTrue);

      await provider.setShutterSound(false);
      await provider.setAntiShake(false);
      await provider.setAutoFlatten(false);
      await provider.setAutoRotate(false);

      final reloaded = SettingsProvider();
      await reloaded.load();
      expect(reloaded.shutterSound, isFalse);
      expect(reloaded.antiShake, isFalse);
      expect(reloaded.autoFlatten, isFalse);
      expect(reloaded.autoRotate, isFalse);
    });
  });

  group('ScanSessionProvider async pipeline & documentTitle', () {
    test('stageAndProcessCapture transitions from processing to processed', () async {
      final tmp = await Directory.systemTemp.createTemp('opencamscan_async_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final orig = File('${tmp.path}/raw_1.jpg')
        ..writeAsBytesSync(_kTinyPngBytes);
      final engine = _FakeScannerEngine()..processGate = Completer<void>();
      final session = ScanSessionProvider(tempDirProvider: () async => tmp)
        ..startSession();

      expect(session.documentTitle, startsWith('OpenCamScan '));

      final staged = session.stageAndProcessCapture(
        originalPath: orig.path,
        engine: engine,
        defaultFilter: FilterType.magicColor,
      );

      expect(session.pages, hasLength(1));
      expect(staged.isProcessing, isTrue);
      expect(session.hasProcessingPages, isTrue);
      expect(session.pages.first.displayImagePath, orig.path);

      engine.processGate!.complete();
      await session.waitForAllProcessed();

      final done = session.pages.first;
      expect(done.isProcessing, isFalse);
      expect(session.hasProcessingPages, isFalse);
      expect(done.processedPath, isNotEmpty);
      expect(done.thumbPath, isNotEmpty);
      expect(done.quad, engine.detectedQuad);
      expect(File(done.processedPath).existsSync(), isTrue);
    });

    test('removeLastPage drops in-flight job without re-adding or crashing', () async {
      final tmp = await Directory.systemTemp.createTemp('opencamscan_undo_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final orig = File('${tmp.path}/raw_undo.jpg')
        ..writeAsBytesSync(_kTinyPngBytes);
      final engine = _FakeScannerEngine()..processGate = Completer<void>();
      final session = ScanSessionProvider(tempDirProvider: () async => tmp)
        ..startSession();

      session.stageAndProcessCapture(
        originalPath: orig.path,
        engine: engine,
        defaultFilter: FilterType.magicColor,
      );
      expect(session.pages, hasLength(1));

      final removed = session.removeLastPage();
      expect(removed, isNotNull);
      expect(session.pages, isEmpty);

      engine.processGate!.complete();
      await session.waitForAllProcessed();

      expect(session.pages, isEmpty);
      expect(session.hasProcessingPages, isFalse);
    });

    test('retakePageAt and applyFilterToAll update versions and DocumentsProvider saves title', () async {
      final tmp = await Directory.systemTemp.createTemp('opencamscan_retake_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final orig1 = File('${tmp.path}/raw1.jpg')..writeAsBytesSync(_kTinyPngBytes);
      final orig2 = File('${tmp.path}/raw2.jpg')..writeAsBytesSync(_kTinyPngBytes);
      final retakeFile = File('${tmp.path}/retake1.jpg')
        ..writeAsBytesSync(_kTinyPngBytes);

      final engine = _FakeScannerEngine();
      final storage = StorageService(rootProvider: () async => tmp);
      final docsProvider = DocumentsProvider(storage: storage, engine: engine);
      await docsProvider.load();

      final session = ScanSessionProvider(tempDirProvider: () async => tmp)
        ..startSession();
      session.setDocumentTitle('Physics Assignment 3');

      session.stageAndProcessCapture(
        originalPath: orig1.path,
        engine: engine,
        defaultFilter: FilterType.magicColor,
      );
      session.stageAndProcessCapture(
        originalPath: orig2.path,
        engine: engine,
        defaultFilter: FilterType.magicColor,
      );
      await session.waitForAllProcessed();

      await session.retakePageAt(
        index: 0,
        newOriginalPath: retakeFile.path,
        engine: engine,
        defaultFilter: FilterType.magicColor,
      );
      await session.waitForAllProcessed();
      expect(session.pages.first.originalPath, retakeFile.path);

      await session.applyFilterToAll(
        engine: engine,
        filter: FilterType.bw,
        brightness: 0.1,
        contrast: 1.25,
      );
      expect(session.pages[0].filter, FilterType.bw);
      expect(session.pages[1].filter, FilterType.bw);
      expect(session.pages[0].brightness, 0.1);
      expect(session.pages[1].contrast, 1.25);

      final savedDoc = await docsProvider.saveSession(session);
      expect(savedDoc.title, 'Physics Assignment 3');
      expect(savedDoc.pages, hasLength(2));
      expect(session.pages, isEmpty);
    });

    test('applies autoRotate and autoFlatten on capture without overriding manual rotation', () async {
      final tmp = await Directory.systemTemp.createTemp('opencamscan_autoorient_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final orig = File('${tmp.path}/raw_sideways.jpg')
        ..writeAsBytesSync(_kTinyPngBytes);
      final engine = _FakeScannerEngine()..detectedRotation = 1;
      final session = ScanSessionProvider(tempDirProvider: () async => tmp)
        ..startSession();

      final staged = session.stageAndProcessCapture(
        originalPath: orig.path,
        engine: engine,
        defaultFilter: FilterType.magicColor,
        autoFlatten: true,
        autoRotate: true,
      );
      await session.waitForAllProcessed();

      final processed = session.findPageById(staged.id)!;
      expect(processed.rotation, 1);
      expect(processed.autoFlatten, isTrue);
      expect(engine.detectOrientationCallCount, 1);
      expect(engine.processedRotations, [1]);
      expect(engine.processedAutoFlatten, [true]);

      // Manual rotation must NOT re-trigger auto-orientation or get overwritten.
      await session.reprocessPage(
        pageId: staged.id,
        engine: engine,
        rotation: 2,
      );
      expect(session.findPageById(staged.id)!.rotation, 2);
      expect(engine.detectOrientationCallCount, 1);
      expect(engine.processedRotations, [1, 2]);
      expect(engine.processedAutoFlatten, [true, true]);
    });
  });

  group('ReviewScreen widget flow', () {
    testWidgets('supports title edit, paging, rotation, filter panel, processing overlay, and save', (
      tester,
    ) async {
      final tmp = await tester.runAsync(
        () => Directory.systemTemp.createTemp('opencamscan_rev_'),
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          if (tmp != null && tmp.existsSync()) {
            await tmp.delete(recursive: true);
          }
        });
      });

      final img1 = File('${tmp!.path}/p1.jpg')..writeAsBytesSync(_kTinyPngBytes);
      final img2 = File('${tmp.path}/p2.jpg')..writeAsBytesSync(_kTinyPngBytes);

      final engine = _FakeScannerEngine();
      final storage = StorageService(rootProvider: () async => tmp);
      final docsProvider = DocumentsProvider(storage: storage, engine: engine);
      await tester.runAsync(() => docsProvider.load());

      final session = ScanSessionProvider(tempDirProvider: () async => tmp)
        ..startSession(initialTitle: 'CamScanner 12-13-2026 16.54')
        ..addPage(
          StagedScanPage(
            id: 'page-1',
            originalPath: img1.path,
            processedPath: img1.path,
            thumbPath: img1.path,
            quad: Quad.fullInset(0.05),
            filter: FilterType.magicColor,
            rotation: 0,
            brightness: 0.0,
            contrast: 1.0,
          ),
        )
        ..addPage(
          StagedScanPage(
            id: 'page-2',
            originalPath: img2.path,
            processedPath: img2.path,
            thumbPath: img2.path,
            quad: Quad.fullInset(0.05),
            filter: FilterType.magicColor,
            rotation: 0,
            brightness: 0.0,
            contrast: 1.0,
            isProcessing: true,
          ),
        );

      ScanDocument? poppedDoc;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ScannerEngine>.value(value: engine),
            ChangeNotifierProvider<DocumentsProvider>.value(value: docsProvider),
            ChangeNotifierProvider<ScanSessionProvider>.value(value: session),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      poppedDoc = await Navigator.of(ctx).push<ScanDocument>(
                        MaterialPageRoute(
                          builder: (_) => const ReviewScreen(initialIndex: 0),
                        ),
                      );
                    },
                    child: const Text('Open Review'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Review'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('CamScanner 12-13-2026 16.54'), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);
      expect(find.text('Retake'), findsOneWidget);
      expect(find.text('Left'), findsOneWidget);
      expect(find.text('Filter'), findsOneWidget);
      expect(find.text('Crop'), findsOneWidget);
      expect(find.text('Compare'), findsOneWidget);

      // Navigate to page 2 (which is in processing state -> shows ScanLineOverlay).
      await tester.tap(find.byTooltip('Next page'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('2/2'), findsOneWidget);
      expect(find.byType(ScanLineOverlay), findsOneWidget);

      // Go back to page 1.
      await tester.tap(find.byTooltip('Previous page'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1/2'), findsOneWidget);

      // Rotate left -> rotation changes from 0 to 3.
      await tester.tap(find.text('Left'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(session.pages.first.rotation, 3);

      // Open inline Filter panel and switch page 1 to B&W.
      await tester.tap(find.text('Filter'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Apply to all'), findsOneWidget);

      await tester.tap(find.text('B&W'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(session.pages.first.filter, FilterType.bw);

      // Test Compare toggle on page 1 -> shows 'Original' badge, then toggles off.
      await tester.tap(find.text('Compare'));
      final compareBadge = find.byKey(const ValueKey('compare_original_badge'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
        if (compareBadge.evaluate().isNotEmpty) break;
      }
      expect(compareBadge, findsOneWidget);
      await tester.tap(find.text('Compare'));
      await tester.pump();
      expect(compareBadge, findsNothing);

      // Clear page 2's simulated processing flag before deleting/saving.
      session.updatePage('page-2', (p) => p.copyWith(isProcessing: false));
      await tester.pump();

      // Edit inline title.
      await tester.tap(find.text('CamScanner 12-13-2026 16.54'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Statistics Notes',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Statistics Notes'), findsOneWidget);

      // Delete active page 1 via confirmation dialog -> leaves 1/1.
      await tester.tap(find.byTooltip('Delete page'));
      await tester.pumpAndSettle();
      expect(find.text('Delete Page?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('1/1'), findsOneWidget);

      // Save document using checkmark button.
      await tester.tap(find.bySemanticsLabel('Save document'));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (poppedDoc != null) break;
      }
      await tester.pumpAndSettle();

      expect(poppedDoc, isNotNull);
      expect(poppedDoc!.title, 'Statistics Notes');
      expect(poppedDoc!.pages, hasLength(1));
      expect(docsProvider.documents, hasLength(1));
    });
  });
}
