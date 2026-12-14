import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../models/scan_page.dart';
import '../providers/documents_provider.dart';
import '../services/scan_flow.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_actions.dart';
import '../widgets/export_sheet.dart';
import '../widgets/glass_surface.dart';
import 'crop_screen.dart';
import 'filter_screen.dart';
import 'page_sign_screen.dart';
import 'watermark_screen.dart';

/// Multi-page document viewer & editor with drag reordering, re-crop, filter,
/// rotation, page deletion, adding pages, and export.
class DocumentDetailScreen extends StatelessWidget {
  const DocumentDetailScreen({
    super.key,
    required this.documentId,
    this.onExportRequested,
  });

  final String documentId;
  final Future<void> Function(BuildContext context, ScanDocument doc)?
      onExportRequested;

  Future<void> _reCropPage(
    BuildContext context,
    ScanDocument doc,
    ScanPage page,
  ) async {
    final result = await Navigator.of(context).push<CropResult>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: page.originalPath,
          initialQuad: page.quad,
          initialRotation: page.rotation,
          editMode: true,
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    await context.read<DocumentsProvider>().updatePage(
          doc.id,
          page.id,
          quad: result.sourceQuad,
          rotation: result.rotation,
        );
  }

  Future<void> _reFilterPage(
    BuildContext context,
    ScanDocument doc,
    ScanPage page,
  ) async {
    final result = await Navigator.of(context).push<FilterActionResult>(
      MaterialPageRoute(
        builder: (_) => FilterScreen(
          imagePath: page.originalPath,
          quad: page.quad,
          rotation: page.rotation,
          initialFilter: page.filter,
          initialBrightness: page.brightness,
          initialContrast: page.contrast,
          editMode: true,
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    await context.read<DocumentsProvider>().updatePage(
          doc.id,
          page.id,
          filter: result.filter,
          rotation: result.rotation,
          brightness: result.brightness,
          contrast: result.contrast,
        );
  }

  Future<void> _confirmDeletePage(
    BuildContext context,
    ScanDocument doc,
    ScanPage page,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Page?'),
        content: const Text('This removes the scanned page from this document.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await context.read<DocumentsProvider>().deletePage(doc.id, page.id);
    }
  }

  Future<void> _signPage(
    BuildContext context,
    ScanDocument doc,
    ScanPage page,
  ) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PageSignScreen(document: doc, page: page),
      ),
    );
  }

  Future<void> _watermarkPage(
    BuildContext context,
    ScanDocument doc,
    int pageIndex,
  ) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WatermarkScreen(
          document: doc,
          initialPageIndex: pageIndex,
        ),
      ),
    );
  }

  void _openFullPreview(
    BuildContext context,
    ScanPage page,
    int pageNumber,
    int cacheEpoch,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text('Page $pageNumber'),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 1.0,
              maxScale: 5.0,
              child: Image.file(
                File(page.processedPath),
                key: ValueKey('${page.processedPath}-$cacheEpoch'),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final provider = context.watch<DocumentsProvider>();
    final doc = provider.findById(documentId);

    if (doc == null) {
      return Scaffold(
        body: GlassBackdrop(
          child: SafeArea(
            child: Center(
              child: NavyPillButton(
                label: 'Back to Home',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    GlassCircleButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => unawaited(
                          showRenameDocumentDialog(context, doc),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    doc.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.edit_rounded,
                                  size: 15,
                                  color: colors.textSecondary,
                                ),
                              ],
                            ),
                            Text(
                              '${doc.pages.length} ${doc.pages.length == 1 ? 'page' : 'pages'}',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    GlassPillButton(
                      label: 'Export',
                      icon: Icons.ios_share_rounded,
                      onTap: doc.pages.isEmpty
                          ? () {}
                          : () {
                              final handler =
                                  onExportRequested ?? showExportSheet;
                              unawaited(handler(context, doc));
                            },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: doc.pages.isEmpty
                    ? Center(
                        child: GlassContainer(
                          elevated: true,
                          padding: const EdgeInsets.all(AppSpacing.xl),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.note_add_outlined,
                                size: 44,
                                color: colors.textPrimary,
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              const Text('No pages in this document yet'),
                            ],
                          ),
                        ),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.sm,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        ),
                        buildDefaultDragHandles: false,
                        itemCount: doc.pages.length,
                        onReorder: (oldIndex, newIndex) => unawaited(
                          context
                              .read<DocumentsProvider>()
                              .reorderPages(doc.id, oldIndex, newIndex),
                        ),
                        itemBuilder: (context, index) {
                          final page = doc.pages[index];
                          final cacheEpoch =
                              doc.updatedAt.microsecondsSinceEpoch;
                          return Padding(
                            key: ValueKey(page.id),
                            padding: const EdgeInsets.only(bottom: AppSpacing.md),
                            child: _PageTile(
                              page: page,
                              index: index,
                              cacheEpoch: cacheEpoch,
                              onTapPreview: () => _openFullPreview(
                                context,
                                page,
                                index + 1,
                                cacheEpoch,
                              ),
                              onReCrop: () =>
                                  unawaited(_reCropPage(context, doc, page)),
                              onFilter: () =>
                                  unawaited(_reFilterPage(context, doc, page)),
                              onRotate: () => unawaited(
                                context
                                    .read<DocumentsProvider>()
                                    .rotatePage(doc.id, page.id),
                              ),
                              onSign: () =>
                                  unawaited(_signPage(context, doc, page)),
                              onWatermark: () =>
                                  unawaited(_watermarkPage(context, doc, index)),
                              onDelete: () => unawaited(
                                _confirmDeletePage(context, doc, page),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(
                          ScanFlow.startGalleryImport(
                            context,
                            targetDocumentId: doc.id,
                          ),
                        ),
                        icon: const Icon(Icons.photo_library_rounded, size: 18),
                        label: const Text('Import'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: NavyPillButton(
                        label: 'Add Pages',
                        icon: Icons.add_a_photo_rounded,
                        onPressed: () => unawaited(
                          ScanFlow.startCameraScan(
                            context,
                            targetDocumentId: doc.id,
                          ),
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
  }
}

class _PageTile extends StatelessWidget {
  const _PageTile({
    required this.page,
    required this.index,
    required this.cacheEpoch,
    required this.onTapPreview,
    required this.onReCrop,
    required this.onFilter,
    required this.onRotate,
    required this.onSign,
    required this.onWatermark,
    required this.onDelete,
  });

  final ScanPage page;
  final int index;
  final int cacheEpoch;
  final VoidCallback onTapPreview;
  final VoidCallback onReCrop;
  final VoidCallback onFilter;
  final VoidCallback onRotate;
  final VoidCallback onSign;
  final VoidCallback onWatermark;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final hasImg = File(page.thumbPath).existsSync();

    return GlassContainer(
      elevated: true,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          GestureDetector(
            onTap: onTapPreview,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: hasImg
                  ? Image.file(
                      File(page.thumbPath),
                      key: ValueKey('${page.thumbPath}-$cacheEpoch'),
                      width: 68,
                      height: 92,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    )
                  : Container(
                      width: 68,
                      height: 92,
                      color: colors.surfaceSubtle,
                      child: const Icon(Icons.image_not_supported_outlined),
                    ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Page ${index + 1}',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                Text(
                  page.filter.label,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    _MiniAction(
                      icon: Icons.crop_rounded,
                      tooltip: 'Re-crop',
                      onTap: onReCrop,
                    ),
                    _MiniAction(
                      icon: Icons.auto_fix_high_rounded,
                      tooltip: 'Filter',
                      onTap: onFilter,
                    ),
                    _MiniAction(
                      icon: Icons.rotate_right_rounded,
                      tooltip: 'Rotate',
                      onTap: onRotate,
                    ),
                    _MiniAction(
                      icon: Icons.draw_rounded,
                      tooltip: 'Sign',
                      onTap: onSign,
                    ),
                    _MiniAction(
                      icon: Icons.branding_watermark_outlined,
                      tooltip: 'Watermark',
                      onTap: onWatermark,
                    ),
                    _MiniAction(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Delete',
                      iconColor: colors.danger,
                      onTap: onDelete,
                    ),
                  ],
                ),
              ],
            ),
          ),
          ReorderableDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xs),
              child: Icon(
                Icons.drag_handle_rounded,
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: colors.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Icon(
            icon,
            size: 18,
            color: iconColor ?? colors.textPrimary,
          ),
        ),
      ),
    );
  }
}
