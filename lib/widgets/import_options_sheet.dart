import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/documents_provider.dart';
import '../scanner/scanner_engine.dart';
import '../services/camscanner_import_service.dart';
import '../services/scan_flow.dart';
import '../services/storage_service.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// Opens the glass import choices sheet (single crop scan vs CamScanner bulk import).
Future<void> showImportOptionsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) {
      final colors = sheetCtx.appColors;
      final textTheme = Theme.of(sheetCtx).textTheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: GlassContainer(
            blur: 18,
            elevated: true,
            borderRadius: AppRadius.xl,
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Import Documents',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                GlassContainer(
                  borderRadius: AppRadius.md,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(ScanFlow.startGalleryImport(context));
                  },
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Row(
                    children: [
                      Icon(Icons.crop_rounded, color: colors.textPrimary),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Scan Photos (Crop & Enhance)',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Select one or multiple photos to crop & enhance',
                              style: textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                GlassContainer(
                  borderRadius: AppRadius.md,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(runBulkImportWithProgress(context));
                  },
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Row(
                    children: [
                      Icon(Icons.folder_copy_rounded, color: colors.textPrimary),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Import CamScanner PDFs / Images (Bulk)',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Preserves file titles, pages, and dates',
                              style: textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surfaceSubtle,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lightbulb_outline_rounded,
                        size: 18,
                        color: colors.textPrimary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'Tip: In CamScanner, long-press → Select All → Share (PDF/JPG) → OpenCamScan-H (or Save to Local and pick files here).',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Runs bulk PDF/image import (from picker or Android Share) with a modal progress indicator.
Future<void> runBulkImportWithProgress(
  BuildContext context, {
  List<ImportCandidate>? preloadedCandidates,
}) async {
  final storage = context.read<StorageService>();
  final engine = context.read<ScannerEngine>();
  final docsProvider = context.read<DocumentsProvider>();
  final messenger = ScaffoldMessenger.of(context);

  final candidates =
      preloadedCandidates ?? await CamScannerImportService.pickBulkFiles();
  if (candidates.isEmpty || !context.mounted) return;

  final progress = ValueNotifier<({int current, int total, String title})>((
    current: 0,
    total: candidates.length,
    title: 'Preparing files...',
  ));

  var dialogOpen = true;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: ValueListenableBuilder<({int current, int total, String title})>(
            valueListenable: progress,
            builder: (ctx, state, _) {
              final ratio = state.total > 0
                  ? (state.current / state.total).clamp(0.0, 1.0)
                  : null;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Importing (${state.current} / ${state.total})...',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  LinearProgressIndicator(value: ratio),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    state.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ).whenComplete(() => dialogOpen = false),
  );

  try {
    final imported = await CamScannerImportService.importCandidates(
      candidates,
      storage: storage,
      engine: engine,
      onProgress: (cur, tot, title) {
        progress.value = (current: cur, total: tot, title: title);
      },
    );
    await docsProvider.addImportedDocuments(imported);
    if (context.mounted && dialogOpen) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          imported.isEmpty
              ? 'No readable pages found in selected files.'
              : 'Imported ${imported.length} document(s).',
        ),
      ),
    );
  } catch (e) {
    if (context.mounted && dialogOpen) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    messenger.showSnackBar(
      SnackBar(content: Text('Import failed: $e')),
    );
  } finally {
    progress.dispose();
  }
}
