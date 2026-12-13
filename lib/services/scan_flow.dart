import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../providers/scan_session_provider.dart';
import '../providers/settings_provider.dart';
import '../scanner/scanner_engine.dart';
import '../screens/camera_screen.dart';
import '../screens/document_detail_screen.dart';
import '../screens/review_screen.dart';
import '../widgets/export_sheet.dart';
import '../widgets/import_options_sheet.dart';

/// Shared navigation orchestrator for camera scan, gallery import, and Review carousel flow.
abstract final class ScanFlow {
  static final ImagePicker _picker = ImagePicker();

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
          onImageCaptured: (imagePath, liveQuad, mode) =>
              _handleCapturedImage(
            camCtx,
            imagePath,
            liveQuad,
            mode,
          ),
          onOpenReview: () => _openReviewCarousel(camCtx, initialIndex: 0),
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
    final defaultFilter = context.read<SettingsProvider>().defaultFilter;
    final session = context.read<ScanSessionProvider>();
    session.startSession(
      targetDocumentId: targetDocumentId,
      targetFolderId: targetFolderId,
    );

    session.stageAndProcessCapture(
      originalPath: picked.path,
      engine: engine,
      defaultFilter: defaultFilter,
    );

    final isNewDoc = targetDocumentId == null;
    final saved = await Navigator.of(context).push<ScanDocument>(
      MaterialPageRoute<ScanDocument>(
        builder: (_) => const ReviewScreen(initialIndex: 0),
      ),
    );
    if (!context.mounted) return;

    if (saved == null) {
      session.clear();
      return;
    }

    if (isNewDoc) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => DocumentDetailScreen(
            documentId: saved.id,
            onExportRequested: showExportSheet,
          ),
        ),
      );
    }
  }

  static Future<void> _handleCapturedImage(
    BuildContext camContext,
    String imagePath,
    Quad? liveQuad,
    CameraScanMode mode,
  ) async {
    final engine = camContext.read<ScannerEngine>();
    final defaultFilter = camContext.read<SettingsProvider>().defaultFilter;
    final session = camContext.read<ScanSessionProvider>();

    session.stageAndProcessCapture(
      originalPath: imagePath,
      engine: engine,
      defaultFilter: defaultFilter,
      liveQuad: liveQuad,
    );

    if (mode == CameraScanMode.batch) {
      // Stay in camera and let user shoot continuously into bottom-right stack.
      return;
    }

    // Single mode goes straight to the Review & Edit Carousel for that page.
    await _openReviewCarousel(
      camContext,
      initialIndex: session.pages.length - 1,
    );
  }

  static Future<void> _openReviewCarousel(
    BuildContext camContext, {
    required int initialIndex,
  }) async {
    final session = camContext.read<ScanSessionProvider>();
    if (session.pages.isEmpty) return;

    final isNewDoc = session.targetDocumentId == null;
    final saved = await Navigator.of(camContext).push<ScanDocument>(
      MaterialPageRoute<ScanDocument>(
        builder: (_) => ReviewScreen(initialIndex: initialIndex),
      ),
    );
    if (!camContext.mounted || saved == null) {
      // User tapped back arrow to keep scanning in camera.
      return;
    }

    if (isNewDoc) {
      await Navigator.of(camContext).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => DocumentDetailScreen(
            documentId: saved.id,
            onExportRequested: showExportSheet,
          ),
        ),
      );
    } else {
      Navigator.of(camContext).pop();
    }
  }
}
