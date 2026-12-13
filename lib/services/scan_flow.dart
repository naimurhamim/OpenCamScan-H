import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../providers/documents_provider.dart';
import '../providers/scan_session_provider.dart';
import '../providers/settings_provider.dart';
import '../scanner/scanner_engine.dart';
import '../screens/camera_screen.dart';
import '../screens/crop_screen.dart';
import '../screens/document_detail_screen.dart';
import '../screens/filter_screen.dart';
import '../widgets/export_sheet.dart';
import '../widgets/import_options_sheet.dart';

/// Shared navigation orchestrator for camera scan, gallery import, and multi-page session saving.
abstract final class ScanFlow {
  static final ImagePicker _picker = ImagePicker();
  static const Uuid _uuid = Uuid();

  static Future<void> startCameraScan(
    BuildContext context, {
    String? targetDocumentId,
    String? targetFolderId,
    CameraScanMode initialMode = CameraScanMode.single,
    bool preserveSession = false,
    VoidCallback? onOpenTools,
  }) async {
    final session = context.read<ScanSessionProvider>();
    if (!preserveSession) {
      session.startSession(
        targetDocumentId: targetDocumentId,
        targetFolderId: targetFolderId,
      );
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (camCtx) => CameraScreen(
          initialMode: initialMode,
          onImageCaptured: (imagePath, initialQuad, mode) =>
              _handleCapturedImage(
            camCtx,
            imagePath,
            initialQuad,
            mode,
          ),
          onDoneSession: () => _finishCameraSession(camCtx),
          onImportFiles: () => unawaited(runBulkImportWithProgress(context)),
          onOpenTools: onOpenTools,
        ),
      ),
    );
  }

  static Future<void> startGalleryImport(
    BuildContext context, {
    String? targetDocumentId,
    String? targetFolderId,
  }) async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !context.mounted) return;

    final engine = context.read<ScannerEngine>();
    final session = context.read<ScanSessionProvider>();
    session.startSession(
      targetDocumentId: targetDocumentId,
      targetFolderId: targetFolderId,
    );

    final detected = await engine.detectImageFile(picked.path);
    if (!context.mounted) return;

    final result = await Navigator.of(context).push<FilterActionResult>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: picked.path,
          initialQuad: detected ?? Quad.fullInset(0.05),
        ),
      ),
    );
    if (result == null || !context.mounted) {
      session.clear();
      return;
    }

    await _stageResult(context, result);
    if (!context.mounted) return;

    if (result.addMore) {
      await startCameraScan(
        context,
        targetDocumentId: targetDocumentId,
        targetFolderId: targetFolderId,
        preserveSession: true,
      );
    } else {
      await _saveAndOpenIfNew(context);
    }
  }

  static Future<void> _handleCapturedImage(
    BuildContext camContext,
    String imagePath,
    Quad initialQuad,
    CameraScanMode mode,
  ) async {
    if (mode == CameraScanMode.batch) {
      await _stageBatchCapture(camContext, imagePath, initialQuad);
      return;
    }

    final result = await Navigator.of(camContext).push<FilterActionResult>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: imagePath,
          initialQuad: initialQuad,
        ),
      ),
    );
    if (result == null || !camContext.mounted) return;

    await _stageResult(camContext, result);
    if (!camContext.mounted) return;

    if (!result.addMore) {
      await _finishCameraSession(camContext);
    }
  }

  static Future<void> _stageBatchCapture(
    BuildContext camContext,
    String imagePath,
    Quad initialQuad,
  ) async {
    final engine = camContext.read<ScannerEngine>();
    final defaultFilter = camContext.read<SettingsProvider>().defaultFilter;
    final session = camContext.read<ScanSessionProvider>();
    final pageId = _uuid.v4();
    final tmpDir = await getTemporaryDirectory();
    final sep = Platform.pathSeparator;
    final procPath = '${tmpDir.path}${sep}batch_proc_$pageId.jpg';
    final thumbPath = '${tmpDir.path}${sep}batch_thumb_$pageId.jpg';

    await engine.process(
      imagePath,
      initialQuad,
      0,
      defaultFilter,
      0.0,
      1.0,
      procPath,
    );
    await engine.thumbnail(procPath, thumbPath, 720);

    session.addPage(
      StagedScanPage(
        id: pageId,
        originalPath: imagePath,
        processedPath: procPath,
        thumbPath: thumbPath,
        quad: initialQuad,
        filter: defaultFilter,
        rotation: 0,
        brightness: 0.0,
        contrast: 1.0,
      ),
    );
  }

  static Future<void> _stageResult(
    BuildContext context,
    FilterActionResult result,
  ) async {
    final engine = context.read<ScannerEngine>();
    final session = context.read<ScanSessionProvider>();
    final pageId = _uuid.v4();
    final tmpDir = await getTemporaryDirectory();
    final thumbPath =
        '${tmpDir.path}${Platform.pathSeparator}thumb_$pageId.jpg';
    await engine.thumbnail(result.processedTempPath, thumbPath, 720);

    session.addPage(
      StagedScanPage(
        id: pageId,
        originalPath: result.sourcePath,
        processedPath: result.processedTempPath,
        thumbPath: thumbPath,
        quad: result.quad,
        filter: result.filter,
        rotation: result.rotation,
        brightness: result.brightness,
        contrast: result.contrast,
      ),
    );
  }

  static Future<void> _finishCameraSession(BuildContext camContext) async {
    final session = camContext.read<ScanSessionProvider>();
    if (session.pages.isEmpty) {
      Navigator.of(camContext).pop();
      return;
    }
    final isNewDoc = session.targetDocumentId == null;
    final doc = await camContext.read<DocumentsProvider>().saveSession(session);
    if (!camContext.mounted) return;

    if (isNewDoc) {
      await Navigator.of(camContext).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => DocumentDetailScreen(
            documentId: doc.id,
            onExportRequested: showExportSheet,
          ),
        ),
      );
    } else {
      Navigator.of(camContext).pop();
    }
  }

  static Future<void> _saveAndOpenIfNew(BuildContext context) async {
    final session = context.read<ScanSessionProvider>();
    if (session.pages.isEmpty) return;
    final isNewDoc = session.targetDocumentId == null;
    final doc = await context.read<DocumentsProvider>().saveSession(session);
    if (!context.mounted) return;
    if (isNewDoc) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DocumentDetailScreen(
            documentId: doc.id,
            onExportRequested: showExportSheet,
          ),
        ),
      );
    }
  }
}
