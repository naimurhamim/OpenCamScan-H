import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_document.dart';
import '../providers/scan_session_provider.dart';
import '../providers/settings_provider.dart';
import '../scanner/scanner_engine.dart';
import '../screens/camera_screen.dart';
import '../screens/document_detail_screen.dart';
import '../screens/review_screen.dart';
import '../theme/app_tokens.dart';
import '../widgets/export_sheet.dart';
import '../widgets/import_options_sheet.dart';
import 'page_compositor.dart';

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
    final picked = await _picker.pickMultiImage();
    if (picked.isEmpty || !context.mounted) return;

    final engine = context.read<ScannerEngine>();
    final settings = context.read<SettingsProvider>();
    final session = context.read<ScanSessionProvider>();
    session.startSession(
      targetDocumentId: targetDocumentId,
      targetFolderId: targetFolderId,
    );

    for (final file in picked) {
      session.stageAndProcessCapture(
        originalPath: file.path,
        engine: engine,
        defaultFilter: settings.defaultFilter,
        autoFlatten: settings.autoFlatten,
        autoRotate: settings.autoRotate,
      );
    }

    await _openReviewFromSession(
      context,
      session: session,
      isNewDoc: targetDocumentId == null,
    );
  }

  /// Captures Front + Back sides of an ID card using guided frames, straightens
  /// both sides offline, composes them onto one print-ready A4 page, and opens Review.
  static Future<void> startIdCardScan(
    BuildContext context, {
    String? targetDocumentId,
    String? targetFolderId,
  }) async {
    final frontPath = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const CameraScreen(
          retakeMode: true,
          idCardGuide: true,
          guideLabel: 'Step 1/2 • Front Side',
        ),
      ),
    );
    if (frontPath == null || !context.mounted) return;

    final backPath = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const CameraScreen(
          retakeMode: true,
          idCardGuide: true,
          guideLabel: 'Step 2/2 • Back Side',
        ),
      ),
    );
    if (backPath == null || !context.mounted) return;

    final engine = context.read<ScannerEngine>();
    final session = context.read<ScanSessionProvider>();

    var dialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: ctx.appColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            side: BorderSide(color: ctx.appColors.glassBorder),
          ),
          content: const Row(
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              SizedBox(width: 16),
              Expanded(child: Text('Composing ID Card A4 layout...')),
            ],
          ),
        ),
      ),
    );

    String? warpedFrontPath;
    String? warpedBackPath;
    try {
      final tmpDir = await session.resolveTempDir();
      final sep = Platform.pathSeparator;
      final prefix = 'idcard_${DateTime.now().microsecondsSinceEpoch}';
      warpedFrontPath = '${tmpDir.path}$sep${prefix}_front.jpg';
      warpedBackPath = '${tmpDir.path}$sep${prefix}_back.jpg';
      final composedA4Path = '${tmpDir.path}$sep${prefix}_a4.jpg';
      final thumbPath = '${tmpDir.path}$sep${prefix}_thumb.jpg';

      final frontQuad =
          await engine.detectImageFile(frontPath) ?? Quad.fullInset(0.08);
      await engine.process(
        frontPath,
        frontQuad,
        0,
        FilterType.original,
        0.0,
        1.0,
        warpedFrontPath,
      );

      final backQuad =
          await engine.detectImageFile(backPath) ?? Quad.fullInset(0.08);
      await engine.process(
        backPath,
        backQuad,
        0,
        FilterType.original,
        0.0,
        1.0,
        warpedBackPath,
      );

      await PageCompositor.composeIdCardA4Page(
        frontPath: warpedFrontPath,
        backPath: warpedBackPath,
        outPath: composedA4Path,
      );
      await engine.thumbnail(composedA4Path, thumbPath, 720);

      if (context.mounted && dialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
      }
      if (!context.mounted) return;

      final stamp = DateFormat('MM-dd-yyyy HH.mm').format(DateTime.now());
      session.startSession(
        targetDocumentId: targetDocumentId,
        targetFolderId: targetFolderId,
        initialTitle: 'ID Card $stamp',
      );
      session.addPage(
        StagedScanPage(
          id: const Uuid().v4(),
          originalPath: composedA4Path,
          processedPath: composedA4Path,
          thumbPath: thumbPath,
          quad: Quad.fullInset(0.0),
          filter: FilterType.original,
          rotation: 0,
          brightness: 0.0,
          contrast: 1.0,
          isProcessing: false,
        ),
      );

      await _openReviewFromSession(
        context,
        session: session,
        isNewDoc: targetDocumentId == null,
      );
    } catch (e) {
      if (context.mounted && dialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create ID Card layout: $e')),
        );
      }
    } finally {
      for (final intermediate in [warpedFrontPath, warpedBackPath]) {
        if (intermediate != null) {
          try {
            final f = File(intermediate);
            if (f.existsSync()) await f.delete();
          } catch (_) {}
        }
      }
    }
  }

  static Future<void> _openReviewFromSession(
    BuildContext context, {
    required ScanSessionProvider session,
    required bool isNewDoc,
  }) async {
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
    final settings = camContext.read<SettingsProvider>();
    final session = camContext.read<ScanSessionProvider>();

    session.stageAndProcessCapture(
      originalPath: imagePath,
      engine: engine,
      defaultFilter: settings.defaultFilter,
      liveQuad: liveQuad,
      autoFlatten: settings.autoFlatten,
      autoRotate: settings.autoRotate,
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
