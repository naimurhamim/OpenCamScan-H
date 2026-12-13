import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_document.dart';
import '../providers/documents_provider.dart';
import '../providers/scan_session_provider.dart';
import '../scanner/scanner_engine.dart';
import '../screens/camera_screen.dart';
import '../screens/crop_screen.dart';
import '../screens/document_detail_screen.dart';
import '../screens/filter_screen.dart';

/// Shared navigation orchestrator for camera scan, gallery import, and multi-page session saving.
abstract final class ScanFlow {
  static final ImagePicker _picker = ImagePicker();
  static const Uuid _uuid = Uuid();

  /// Optional export handler wired once ExportSheet is available (M6).
  static Future<void> Function(BuildContext context, ScanDocument doc)?
      onExportRequested;

  static Future<void> startCameraScan(
    BuildContext context, {
    String? targetDocumentId,
    bool preserveSession = false,
  }) async {
    final session = context.read<ScanSessionProvider>();
    if (!preserveSession) {
      session.startSession(targetDocumentId: targetDocumentId);
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (camCtx) => CameraScreen(
          onImageCaptured: (imagePath, initialQuad) => _handleCapturedImage(
            camCtx,
            imagePath,
            initialQuad,
          ),
          onDoneSession: () => _finishCameraSession(camCtx),
        ),
      ),
    );
  }

  static Future<void> startGalleryImport(
    BuildContext context, {
    String? targetDocumentId,
  }) async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !context.mounted) return;

    final engine = context.read<ScannerEngine>();
    final session = context.read<ScanSessionProvider>();
    session.startSession(targetDocumentId: targetDocumentId);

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
  ) async {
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
    await engine.thumbnail(result.processedTempPath, thumbPath, 360);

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
            onExportRequested: onExportRequested,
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
            onExportRequested: onExportRequested,
          ),
        ),
      );
    }
  }
}
