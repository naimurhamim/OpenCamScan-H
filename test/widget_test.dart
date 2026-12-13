import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/app.dart';
import 'package:opencamscan/models/filter_type.dart';
import 'package:opencamscan/models/scan_document.dart';
import 'package:opencamscan/models/scan_page.dart';
import 'package:opencamscan/scanner/geometry.dart';
import 'package:opencamscan/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpAppLoaded(WidgetTester tester, Widget app) async {
  await tester.pumpWidget(app);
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
}

void main() {
  testWidgets('Home screen renders empty state and search/sort controls', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_home_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    await _pumpAppLoaded(
      tester,
      OpenCamScanApp(skipSplash: true, storageService: storage),
    );

    expect(find.text('OpenCamScan'), findsOneWidget);
    expect(find.text('No documents yet'), findsOneWidget);
    expect(find.text('Scan Document'), findsOneWidget);
    expect(find.text('Import'), findsOneWidget);
  });

  testWidgets('Home screen displays persisted documents and filters by search', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_docs_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime(2026, 12, 13, 12, 0);
    await tester.runAsync(
      () => storage.saveDocuments([
        ScanDocument(
          id: 'doc-1',
          title: 'Tax Receipt',
          createdAt: now,
          updatedAt: now,
          pages: [
            ScanPage(
              id: 'p-1',
              originalPath: '${tmpRoot!.path}/orig.jpg',
              processedPath: '${tmpRoot.path}/proc.jpg',
              thumbPath: '${tmpRoot.path}/thumb.jpg',
              quad: Quad.fullInset(0.05),
              filter: FilterType.magicColor,
            ),
          ],
        ),
        ScanDocument(
          id: 'doc-2',
          title: 'Lecture Notes',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
      ]),
    );

    await _pumpAppLoaded(
      tester,
      OpenCamScanApp(skipSplash: true, storageService: storage),
    );

    expect(find.text('Tax Receipt'), findsOneWidget);
    expect(find.text('Lecture Notes'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Receipt');
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
    expect(find.text('Tax Receipt'), findsOneWidget);
    expect(find.text('Lecture Notes'), findsNothing);
  });
}
