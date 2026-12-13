import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opencamscan/app.dart';
import 'package:opencamscan/models/filter_type.dart';
import 'package:opencamscan/models/scan_document.dart';
import 'package:opencamscan/models/scan_page.dart';
import 'package:opencamscan/providers/update_provider.dart';
import 'package:opencamscan/scanner/geometry.dart';
import 'package:opencamscan/services/storage_service.dart';
import 'package:opencamscan/services/update_service.dart';
import 'package:opencamscan/widgets/doc_card.dart';
import 'package:opencamscan/widgets/doc_list_tile.dart';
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
  testWidgets('MainShell Home tab renders 4 bottom tabs, quick actions, and empty state', (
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
      OpenCamScanApp(
        skipSplash: true,
        storageService: storage,
        autoCheckUpdates: false,
      ),
    );

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('Tools'), findsOneWidget);
    expect(find.text('Me'), findsOneWidget);

    expect(find.text('Smart Scan'), findsOneWidget);
    expect(find.text('Batch Scan'), findsOneWidget);
    expect(find.text('Import Images'), findsOneWidget);
    expect(find.text('Import Files'), findsOneWidget);
    expect(find.text('ID Cards'), findsOneWidget);
    expect(find.text('Sign'), findsOneWidget);
    expect(find.text('Watermark'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Recents'), findsOneWidget);
    expect(find.text('No documents yet'), findsOneWidget);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('100% Offline'), findsOneWidget);
    expect(find.text('Export JPG'), findsOneWidget);
  });

  testWidgets('Home displays persisted Recents list with quick actions and search filter', (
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
    final newer = DateTime(2026, 12, 13, 14, 0);
    final older = DateTime(2026, 12, 13, 12, 0);
    await tester.runAsync(
      () => storage.saveDocuments([
        ScanDocument(
          id: 'doc-1',
          title: 'Tax Receipt',
          createdAt: newer,
          updatedAt: newer,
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
          createdAt: older,
          updatedAt: older,
          pages: const [],
        ),
      ]),
    );

    await _pumpAppLoaded(
      tester,
      OpenCamScanApp(
        skipSplash: true,
        storageService: storage,
        autoCheckUpdates: false,
      ),
    );

    expect(find.text('Tax Receipt'), findsWidgets);
    expect(find.text('Lecture Notes'), findsWidgets);
    // Quick action buttons appear on the newest item.
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Export PDF'), findsWidgets);
    expect(find.text('View'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Receipt');
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
    expect(find.text('Tax Receipt'), findsOneWidget);
    expect(find.text('Lecture Notes'), findsNothing);
  });

  testWidgets('Files tab creates folders and toggles List/Grid view, Tools shows active features', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_files_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime(2026, 12, 13, 14, 0);
    await tester.runAsync(
      () => storage.saveDocuments([
        ScanDocument(
          id: 'doc-1',
          title: 'Invoice 01',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
      ]),
    );

    await _pumpAppLoaded(
      tester,
      OpenCamScanApp(
        skipSplash: true,
        storageService: storage,
        autoCheckUpdates: false,
      ),
    );

    // Switch to Files tab.
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();

    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('Create Folder'), findsOneWidget);

    // Create a local folder.
    await tester.tap(find.text('Create Folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(AlertDialog).descendantTextField, 'University');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();

    expect(find.text('University'), findsOneWidget);

    // Toggle List -> Grid view.
    expect(find.byType(DocListTile), findsWidgets);
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byType(DocCard), findsOneWidget);

    // Switch to Tools tab and check working tools.
    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    expect(find.text('Export PDF'), findsWidgets);
    expect(find.text('Export JPG'), findsOneWidget);
  });

  testWidgets('Home shows update banner and Me tab displays Google Drive placeholder and Check for Updates', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_upd_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'tag_name': 'v1.4.0',
          'body': '- Auto-edge fix',
          'html_url': UpdateService.releasesUrl,
          'assets': const [],
        }),
        200,
      );
    });
    final updateProvider = UpdateProvider(
      httpClient: client,
      currentVersionOverride: '1.0.0',
      autoCheckOnStart: false,
    );
    await tester.runAsync(() => updateProvider.checkSilently(force: true));

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    await _pumpAppLoaded(
      tester,
      OpenCamScanApp(
        skipSplash: true,
        storageService: storage,
        updateProvider: updateProvider,
      ),
    );

    // Hidden update check automatically prompts dialog with description + Update Now / Later.
    expect(find.text('Update Available'), findsOneWidget);
    expect(find.text('Auto-edge fix'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();

    expect(find.text('Update v1.4.0 available'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);

    // Switch to Me tab.
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();

    expect(find.text('Google Drive Backup'), findsOneWidget);
    expect(find.text('Coming Soon'), findsOneWidget);

    // MeScreen uses ListView; scroll down until Check for Updates and Star card are visible.
    final updateTile = find.text('Check for Updates');
    final meScrollable = find.descendant(
      of: find.byType(IndexedStack),
      matching: find.byType(Scrollable),
    ).last;
    await tester.scrollUntilVisible(
      updateTile,
      300.0,
      scrollable: meScrollable,
    );
    await tester.pumpAndSettle();

    expect(updateTile, findsOneWidget);
    expect(find.text('New version v1.4.0 available'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);

    final starCard = find.text('Star OpenCamScan-H on GitHub');
    await tester.scrollUntilVisible(
      starCard,
      200.0,
      scrollable: meScrollable,
    );
    await tester.pumpAndSettle();
    expect(starCard, findsOneWidget);
    expect(find.text('github.com/naimurhamim/OpenCamScan-H'), findsOneWidget);
  });
}

extension _AlertDialogFinderExt on Finder {
  Finder get descendantTextField =>
      find.descendant(of: this, matching: find.byType(TextField));
}
