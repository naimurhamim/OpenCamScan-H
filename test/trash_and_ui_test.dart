import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/app.dart';
import 'package:opencamscan/models/scan_document.dart';
import 'package:opencamscan/models/scan_folder.dart';
import 'package:opencamscan/providers/documents_provider.dart';
import 'package:opencamscan/scanner/opencv_engine.dart';
import 'package:opencamscan/screens/trash_screen.dart';
import 'package:opencamscan/services/storage_service.dart';
import 'package:opencamscan/theme/app_theme.dart';
import 'package:opencamscan/theme/app_tokens.dart';
import 'package:opencamscan/widgets/doc_actions.dart';
import 'package:opencamscan/widgets/doc_card.dart';
import 'package:opencamscan/widgets/quick_action_button.dart';
import 'package:opencamscan/widgets/simple_button_group.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ScanDocument 30-day Trash retention', () {
    test('serializes deletedAt cleanly and stays backward compatible', () {
      final created = DateTime(2026, 12, 1, 9, 0);
      final deleted = DateTime(2026, 12, 10, 14, 30);

      final legacyJson = {
        'id': 'legacy-1',
        'title': 'Legacy Scan',
        'createdAt': created.toIso8601String(),
        'updatedAt': created.toIso8601String(),
        'pages': const <dynamic>[],
      };
      final legacyDoc = ScanDocument.fromJson(legacyJson);
      expect(legacyDoc.isTrashed, isFalse);
      expect(legacyDoc.deletedAt, isNull);
      expect(legacyDoc.toJson().containsKey('deletedAt'), isFalse);

      final trashed = legacyDoc.copyWith(deletedAt: deleted);
      expect(trashed.isTrashed, isTrue);
      final roundtrip = ScanDocument.fromJson(trashed.toJson());
      expect(roundtrip.deletedAt, deleted);

      final restored = trashed.copyWith(clearDeletedAt: true);
      expect(restored.isTrashed, isFalse);
      expect(restored.deletedAt, isNull);
    });

    test('daysLeftInTrash and isExpiredInTrash enforce exact 30-day boundary', () {
      final deleted = DateTime(2026, 12, 1, 10, 0);
      final doc = ScanDocument(
        id: 'd-1',
        title: 'Receipt',
        createdAt: deleted,
        updatedAt: deleted,
        pages: const [],
        deletedAt: deleted,
      );

      expect(doc.daysLeftInTrash(now: deleted), 30);
      expect(doc.isExpiredInTrash(now: deleted), isFalse);

      final day29 = deleted.add(const Duration(days: 29));
      expect(doc.daysLeftInTrash(now: day29), 1);
      expect(doc.isExpiredInTrash(now: day29), isFalse);

      final almostDay30 =
          deleted.add(const Duration(days: 30)).subtract(const Duration(minutes: 5));
      expect(doc.daysLeftInTrash(now: almostDay30), 1);
      expect(doc.isExpiredInTrash(now: almostDay30), isFalse);

      final exactDay30 = deleted.add(const Duration(days: 30));
      expect(doc.daysLeftInTrash(now: exactDay30), 0);
      expect(doc.isExpiredInTrash(now: exactDay30), isTrue);
    });
  });

  group('DocumentsProvider 30-day Trash lifecycle', () {
    test('soft deletes, restores, purges >=30d items on load, and permanently deletes', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('opencamscan_trash_');
      addTearDown(() async {
        if (tmpRoot.existsSync()) await tmpRoot.delete(recursive: true);
      });

      final storage = StorageService(rootProvider: () async => tmpRoot);
      final engine = OpenCvDartEngine();
      addTearDown(engine.dispose);

      final now = DateTime.now();
      final doc1Dir = Directory(
        '${tmpRoot.path}${Platform.pathSeparator}opencamscan'
        '${Platform.pathSeparator}docs${Platform.pathSeparator}doc-1',
      )..createSync(recursive: true);
      final docExpiredDir = Directory(
        '${tmpRoot.path}${Platform.pathSeparator}opencamscan'
        '${Platform.pathSeparator}docs${Platform.pathSeparator}doc-expired',
      )..createSync(recursive: true);

      await storage.saveDocuments([
        ScanDocument(
          id: 'doc-1',
          title: 'Active Invoice',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
        ScanDocument(
          id: 'doc-recent-trash',
          title: 'Recent Trash',
          createdAt: now,
          updatedAt: now,
          pages: const [],
          deletedAt: now.subtract(const Duration(days: 5)),
        ),
        ScanDocument(
          id: 'doc-expired',
          title: 'Old Trash',
          createdAt: now.subtract(const Duration(days: 40)),
          updatedAt: now.subtract(const Duration(days: 40)),
          pages: const [],
          deletedAt: now.subtract(const Duration(days: 31)),
        ),
      ]);

      final provider = DocumentsProvider(storage: storage, engine: engine);
      await provider.load();

      // Expired doc is auto-purged from index and disk on startup.
      expect(docExpiredDir.existsSync(), isFalse);
      expect(provider.documents.map((d) => d.id), ['doc-1']);
      expect(provider.trashedDocuments.map((d) => d.id), ['doc-recent-trash']);

      final folder = await provider.createFolder('Bills');
      await provider.moveDocumentsToFolder(['doc-1'], folder!.id);
      expect(provider.countDocumentsInFolder(folder.id), 1);

      // Soft delete moves to Trash and keeps files intact on disk.
      await provider.deleteDocuments(['doc-1']);
      expect(provider.documents, isEmpty);
      expect(provider.trashedCount, 2);
      expect(provider.countDocumentsInFolder(folder.id), 0);
      expect(doc1Dir.existsSync(), isTrue);

      // Delete parent folder while doc-1 is in Trash, then restore -> folderId cleared safely.
      await provider.deleteFolder(folder.id);
      await provider.restoreDocument('doc-1');
      expect(provider.findById('doc-1')?.folderId, isNull);
      expect(provider.findById('doc-1')?.isTrashed, isFalse);
      expect(provider.trashedCount, 1);

      // Permanent delete and emptyTrash remove disk files cleanly.
      await provider.deleteDocuments(['doc-1']);
      await provider.emptyTrash();
      expect(provider.trashedDocuments, isEmpty);
      expect(doc1Dir.existsSync(), isFalse);
    });
  });

  test('AppColors.dark matches Option B pure AMOLED black tokens', () {
    expect(AppColors.dark.bg, const Color(0xFF000000));
    expect(AppColors.dark.bgGradientBottom, const Color(0xFF000000));
    expect(AppColors.dark.surface, const Color(0xFF0D1016));
    expect(AppColors.dark.primary, const Color(0xFF4D74FF));
  });

  testWidgets('SimpleButtonGroup handles selection, disabled state, and badges', (
    tester,
  ) async {
    var selected = 'System';
    var disabledTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SimpleButtonGroup(
                      contrastActive: true,
                      items: [
                        SimpleButtonItem(
                          label: 'System',
                          selected: selected == 'System',
                          onTap: () => setState(() => selected = 'System'),
                        ),
                        SimpleButtonItem(
                          label: 'Dark',
                          badgeCount: 3,
                          selected: selected == 'Dark',
                          onTap: () => setState(() => selected = 'Dark'),
                        ),
                        SimpleButtonItem(
                          label: 'Delete',
                          destructive: true,
                          enabled: false,
                          onTap: () => disabledTapped = true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );

    expect(find.text('System'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pump();
    expect(selected, 'Dark');

    await tester.tap(find.text('Delete'));
    await tester.pump();
    expect(disabledTapped, isFalse);
  });

  testWidgets('TrashScreen displays days left, restores, and permanently deletes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_trash_ui_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime.now();
    await tester.runAsync(
      () => storage.saveDocuments([
        ScanDocument(
          id: 't-1',
          title: 'Tax Form',
          createdAt: now,
          updatedAt: now,
          pages: const [],
          deletedAt: now.subtract(const Duration(days: 2)),
        ),
        ScanDocument(
          id: 't-2',
          title: 'Warranty Card',
          createdAt: now,
          updatedAt: now,
          pages: const [],
          deletedAt: now.subtract(const Duration(days: 1)),
        ),
      ]),
    );

    final engine = OpenCvDartEngine();
    addTearDown(engine.dispose);
    final provider = DocumentsProvider(storage: storage, engine: engine);
    await tester.runAsync(() => provider.load());

    await tester.pumpWidget(
      ChangeNotifierProvider<DocumentsProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TrashScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('Tax Form'), findsOneWidget);
    expect(find.text('Warranty Card'), findsOneWidget);
    expect(find.textContaining('days left'), findsWidgets);

    // Restore Warranty Card (sorted first because deleted most recently).
    await tester.tap(find.text('Restore').first);
    await tester.pumpAndSettle();
    expect(find.text('Warranty Card'), findsNothing);
    expect(provider.documents.map((d) => d.id), ['t-2']);

    // Permanently delete remaining Tax Form via confirmation dialog.
    await tester.tap(find.text('Delete Forever').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete Forever'));
    await tester.pumpAndSettle();

    expect(provider.trashedDocuments, isEmpty);
    expect(find.text('Trash is empty'), findsOneWidget);
  });

  testWidgets('FilesScreen shows Trash badge button and clean segmented toolbar', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_files_trash_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime.now();
    await tester.runAsync(
      () => storage.saveDocuments([
        ScanDocument(
          id: 'trashed-99',
          title: 'Old Note',
          createdAt: now,
          updatedAt: now,
          pages: const [],
          deletedAt: now,
        ),
      ]),
    );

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
    await tester.pumpAndSettle();

    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();

    expect(find.text('All (0)'), findsOneWidget);
    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('Trash'));
    await tester.pumpAndSettle();
    expect(find.text('Old Note'), findsOneWidget);
  });

  testWidgets('showConfirmDeleteDocsDialog requires confirmation before moving to Trash', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_del_confirm_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime.now();
    final doc = ScanDocument(
      id: 'd-confirm-1',
      title: 'Important Contract',
      createdAt: now,
      updatedAt: now,
      pages: const [],
    );
    await tester.runAsync(() => storage.saveDocuments([doc]));

    final engine = OpenCvDartEngine();
    addTearDown(engine.dispose);
    final provider = DocumentsProvider(storage: storage, engine: engine);
    await tester.runAsync(() => provider.load());

    await tester.pumpWidget(
      ChangeNotifierProvider<DocumentsProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () => showConfirmDeleteDocsDialog(context, [doc]),
                  child: const Text('Trigger Delete'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Cancel leaves document active.
    await tester.tap(find.text('Trigger Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Move to Trash?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(provider.documents, hasLength(1));
    expect(provider.trashedCount, 0);

    // Confirm moves document into Trash.
    await tester.tap(find.text('Trigger Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Move to Trash'));
    await tester.pumpAndSettle();
    expect(provider.documents, isEmpty);
    expect(provider.trashedCount, 1);
  });

  testWidgets('QuickToolTile uses monochrome rounded-square frame by default', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: QuickToolTile(
            icon: Icons.document_scanner_rounded,
            label: 'Smart Scan',
            onTap: () {},
          ),
        ),
      ),
    );

    final iconWidget = tester.widget<Icon>(
      find.byIcon(Icons.document_scanner_rounded),
    );
    expect(iconWidget.color, AppColors.dark.textPrimary);

    final frame = tester.widget<Container>(find.byType(Container).first);
    final decoration = frame.decoration! as BoxDecoration;
    expect(decoration.shape, BoxShape.rectangle);
    expect(decoration.borderRadius, BorderRadius.circular(12));
  });

  testWidgets('FilesScreen Move auto-clears selection, Cancel preserves it, and GridView shows checkbox', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_move_sel_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime.now();
    await tester.runAsync(() async {
      await storage.saveFolders([
        ScanFolder(id: 'fld-1', name: 'Receipts', createdAt: now),
      ]);
      await storage.saveDocuments([
        ScanDocument(
          id: 'doc-mv-1',
          title: 'Gas Bill',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
      ]);
    });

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
    await tester.pumpAndSettle();

    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();

    // Enter multi-select and select the document.
    await tester.tap(find.byTooltip('Select multiple'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    // Move to 'Receipts' folder -> selection auto-clears cleanly and shows SnackBar.
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Receipts'),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('1 selected').evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    expect(find.text('1 selected'), findsNothing);
    expect(find.text('0 selected'), findsNothing);
    expect(find.text('Moved 1 document to "Receipts"'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Re-enter selection, tap Delete -> Cancel preserves selection.
    await tester.tap(find.byTooltip('Select multiple'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    // Switch to Grid view while selecting -> DocCard displays selection checkmark.
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(DocCard),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Move to Folder and Select Folder sheets scroll smoothly with 18 folders', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmpRoot = await tester.runAsync(
      () => Directory.systemTemp.createTemp('opencamscan_many_folders_'),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpRoot != null && tmpRoot.existsSync()) {
          await tmpRoot.delete(recursive: true);
        }
      });
    });

    final storage = StorageService(rootProvider: () async => tmpRoot!);
    final now = DateTime.now();
    await tester.runAsync(() async {
      await storage.saveFolders([
        for (var i = 1; i <= 18; i++)
          ScanFolder(
            id: 'fld-$i',
            name: 'Folder ${i.toString().padLeft(2, '0')}',
            createdAt: now,
          ),
      ]);
      await storage.saveDocuments([
        ScanDocument(
          id: 'doc-long-1',
          title: 'Long List Doc',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
      ]);
    });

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
    await tester.pumpAndSettle();

    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Select multiple'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();

    expect(find.text('Create New Folder'), findsOneWidget);
    final moveScrollable = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final folder18InMove = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('Folder 18'),
    );
    await tester.scrollUntilVisible(
      folder18InMove,
      200.0,
      scrollable: moveScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Create New Folder'), findsOneWidget);

    await tester.tap(folder18InMove);
    await tester.pumpAndSettle();
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('1 selected').evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
    expect(find.text('Moved 1 document to "Folder 18"'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Open Select Folder sheet and scroll to the 18th folder while Trash stays pinned.
    await tester.tap(find.text('All (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Trash (0)'), findsOneWidget);

    final pickerScrollable = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final folder18Picker = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('Folder 18 (1)'),
    );
    await tester.scrollUntilVisible(
      folder18Picker,
      200.0,
      scrollable: pickerScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Trash (0)'), findsOneWidget);

    await tester.tap(folder18Picker);
    await tester.pumpAndSettle();
    expect(find.text('Folder 18 (1)'), findsOneWidget);
    expect(find.text('Long List Doc'), findsOneWidget);
  });
}
