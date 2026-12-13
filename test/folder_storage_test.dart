import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/models/scan_document.dart';
import 'package:opencamscan/models/scan_folder.dart';
import 'package:opencamscan/providers/documents_provider.dart';
import 'package:opencamscan/providers/scan_session_provider.dart';
import 'package:opencamscan/scanner/opencv_engine.dart';
import 'package:opencamscan/scanner/scanner_engine.dart';
import 'package:opencamscan/services/storage_service.dart';

void main() {
  group('ScanFolder & StorageService folders', () {
    test('ScanFolder serializes and copies cleanly', () {
      final created = DateTime(2026, 12, 13, 16, 0);
      final folder = ScanFolder(id: 'f-1', name: 'Receipts', createdAt: created);
      final roundtrip = ScanFolder.fromJson(folder.toJson());
      expect(roundtrip.id, 'f-1');
      expect(roundtrip.name, 'Receipts');
      expect(roundtrip.createdAt, created);
      expect(roundtrip.copyWith(name: 'Tax').name, 'Tax');
    });

    test('StorageService persists and loads folders atomically', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('opencamscan_fld_');
      addTearDown(() async {
        if (tmpRoot.existsSync()) await tmpRoot.delete(recursive: true);
      });

      final storage = StorageService(rootProvider: () async => tmpRoot);
      expect(await storage.loadFolders(), isEmpty);

      final folders = [
        ScanFolder(
          id: 'f-1',
          name: 'Work',
          createdAt: DateTime(2026, 12, 13, 12, 0),
        ),
      ];
      await storage.saveFolders(folders);
      final loaded = await storage.loadFolders();
      expect(loaded, hasLength(1));
      expect(loaded.first.name, 'Work');
    });
  });

  group('DocumentsProvider folders & batch delete', () {
    test('creates, renames, moves docs into/out of folders, and deletes safely', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('opencamscan_dp_');
      addTearDown(() async {
        if (tmpRoot.existsSync()) await tmpRoot.delete(recursive: true);
      });

      final storage = StorageService(rootProvider: () async => tmpRoot);
      final engine = OpenCvDartEngine();
      addTearDown(engine.dispose);

      final now = DateTime(2026, 12, 13, 15, 0);
      await storage.saveDocuments([
        ScanDocument(
          id: 'doc-1',
          title: 'Receipt A',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
        ScanDocument(
          id: 'doc-2',
          title: 'Receipt B',
          createdAt: now,
          updatedAt: now,
          pages: const [],
        ),
      ]);

      final provider = DocumentsProvider(storage: storage, engine: engine);
      await provider.load();

      final folder = await provider.createFolder('  Expenses  ');
      expect(folder, isNotNull);
      expect(folder!.name, 'Expenses');
      expect(await provider.createFolder('   '), isNull);

      await provider.renameFolder(folder.id, 'Bills');
      expect(provider.findFolderById(folder.id)?.name, 'Bills');

      await provider.moveDocumentsToFolder(['doc-1'], folder.id);
      expect(provider.findById('doc-1')?.folderId, folder.id);
      expect(provider.countDocumentsInFolder(folder.id), 1);
      expect(provider.countDocumentsInFolder(null), 2);

      // Deleting folder preserves documents in All with folderId cleared.
      await provider.deleteFolder(folder.id);
      expect(provider.findFolderById(folder.id), isNull);
      expect(provider.findById('doc-1')?.folderId, isNull);
      expect(provider.documents, hasLength(2));

      // Batch delete removes both documents cleanly.
      await provider.deleteDocuments(['doc-1', 'doc-2']);
      expect(provider.documents, isEmpty);
    });

    test('saveSession saves targetFolderId into created document', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('opencamscan_sess_');
      addTearDown(() async {
        if (tmpRoot.existsSync()) await tmpRoot.delete(recursive: true);
      });

      final origFile = File('${tmpRoot.path}/orig.jpg')..writeAsBytesSync([1, 2, 3]);
      final procFile = File('${tmpRoot.path}/proc.jpg')..writeAsBytesSync([4, 5, 6]);
      final thumbFile = File('${tmpRoot.path}/thumb.jpg')..writeAsBytesSync([7, 8, 9]);

      final storage = StorageService(rootProvider: () async => tmpRoot);
      final engine = OpenCvDartEngine();
      addTearDown(engine.dispose);

      final provider = DocumentsProvider(storage: storage, engine: engine);
      await provider.load();
      final folder = await provider.createFolder('Study');

      final session = ScanSessionProvider()
        ..startSession(targetFolderId: folder!.id)
        ..addPage(
          StagedScanPage(
            id: 'p-1',
            originalPath: origFile.path,
            processedPath: procFile.path,
            thumbPath: thumbFile.path,
            quad: Quad.fullInset(0.05),
            filter: FilterType.magicColor,
            rotation: 0,
            brightness: 0.0,
            contrast: 1.0,
          ),
        );

      final saved = await provider.saveSession(session);
      expect(saved.folderId, folder.id);
      expect(ScanDocument.fromJson(saved.toJson()).folderId, folder.id);
    });
  });
}
