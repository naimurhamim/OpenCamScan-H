import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../providers/documents_provider.dart';
import '../services/scan_flow.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_actions.dart';
import '../widgets/doc_list_tile.dart';
import '../widgets/export_sheet.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';
import '../widgets/quick_action_button.dart';
import 'camera_screen.dart';

/// CamScanner-style Home tab with search, quick actions, and Recents list.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.onViewAllFiles,
    this.onOpenTools,
    this.onExportDocument,
  });

  final VoidCallback? onViewAllFiles;
  final VoidCallback? onOpenTools;
  final Future<void> Function(BuildContext context, ScanDocument doc)?
      onExportDocument;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  final Set<String> _selectedIds = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ScanDocument> _recentDocs(List<ScanDocument> source) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<ScanDocument>.from(source)
        : source
            .where((d) => d.title.toLowerCase().contains(q))
            .toList();
    filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return filtered;
  }

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _exportDoc(ScanDocument doc, ExportFormat format) async {
    final custom = widget.onExportDocument;
    if (custom != null) {
      await custom(context, doc);
      return;
    }
    await showExportSheet(context, doc, initialFormat: format);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final provider = context.watch<DocumentsProvider>();
    final docs = _recentDocs(provider.documents);

    final validIds = docs.map((d) => d.id).toSet();
    _selectedIds.removeWhere((id) => !validIds.contains(id));
    final selecting = _selectedIds.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              const AppLogoMark(size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'Search documents...',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: 10,
                    ),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: GlassContainer(
            elevated: true,
            borderRadius: AppRadius.lg,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.sm,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.document_scanner_rounded,
                        label: 'Smart Scan',
                        tintColor: colors.primary,
                        circleSize: 44,
                        onTap: () => unawaited(
                          ScanFlow.startCameraScan(
                            context,
                            initialMode: CameraScanMode.single,
                            onOpenTools: widget.onOpenTools,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.burst_mode_rounded,
                        label: 'Batch Scan',
                        tintColor: colors.coral,
                        circleSize: 44,
                        onTap: () => unawaited(
                          ScanFlow.startCameraScan(
                            context,
                            initialMode: CameraScanMode.batch,
                            onOpenTools: widget.onOpenTools,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.photo_library_rounded,
                        label: 'Import Images',
                        tintColor: colors.success,
                        circleSize: 44,
                        onTap: () =>
                            unawaited(ScanFlow.startGalleryImport(context)),
                      ),
                    ),
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.drive_folder_upload_rounded,
                        label: 'Import Files',
                        tintColor: colors.warning,
                        circleSize: 44,
                        onTap: () =>
                            unawaited(runBulkImportWithProgress(context)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.badge_rounded,
                        label: 'ID Cards',
                        tintColor: colors.sunny,
                        circleSize: 44,
                        onTap: () =>
                            unawaited(ScanFlow.startIdCardScan(context)),
                      ),
                    ),
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.draw_rounded,
                        label: 'Sign',
                        tintColor: colors.primary,
                        circleSize: 44,
                        onTap: () => unawaited(launchSignTool(context)),
                      ),
                    ),
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.branding_watermark_rounded,
                        label: 'Watermark',
                        tintColor: colors.coral,
                        circleSize: 44,
                        onTap: () => unawaited(launchWatermarkTool(context)),
                      ),
                    ),
                    Expanded(
                      child: QuickToolTile(
                        icon: Icons.grid_view_rounded,
                        label: 'All',
                        tintColor: colors.success,
                        circleSize: 44,
                        onTap: () => widget.onOpenTools?.call(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xs,
          ),
          child: selecting
              ? _HomeSelectionHeader(
                  count: _selectedIds.length,
                  onMove: () => unawaited(
                    showMoveToFolderSheet(context, _selectedIds),
                  ),
                  onDelete: () async {
                    final selectedDocs = docs
                        .where((d) => _selectedIds.contains(d.id))
                        .toList(growable: false);
                    await showConfirmDeleteDocsDialog(context, selectedDocs);
                    if (mounted) setState(() => _selectedIds.clear());
                  },
                  onDone: () => setState(() => _selectedIds.clear()),
                )
              : Row(
                  children: [
                    Text(
                      'Recents',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    if (widget.onViewAllFiles != null)
                      TextButton(
                        onPressed: widget.onViewAllFiles,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'View All',
                              style: textTheme.labelLarge?.copyWith(
                                color: colors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: colors.textSecondary,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        Expanded(
          child: provider.loading
              ? const Center(child: CircularProgressIndicator())
              : docs.isEmpty
                  ? _EmptyLibraryState(
                      hasQuery: _query.trim().isNotEmpty,
                      colors: colors,
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.xs,
                        AppSpacing.lg,
                        AppLayout.navClearance,
                      ),
                      itemCount: docs.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.sm),
                      itemBuilder: (context, index) {
                        final doc = docs[index];
                        final isSelected = _selectedIds.contains(doc.id);
                        final folder = provider.findFolderById(doc.folderId);
                        return DocListTile(
                          document: doc,
                          folderName: folder?.name,
                          selected: isSelected,
                          showQuickActions: index == 0 && !selecting,
                          onTap: selecting
                              ? () => _toggleSelection(doc.id)
                              : () => unawaited(openDocumentDetail(context, doc)),
                          onToggleSelect: () => _toggleSelection(doc.id),
                          onMore: () =>
                              unawaited(showDocumentMenuSheet(context, doc)),
                          onQuickShare: () =>
                              unawaited(_exportDoc(doc, ExportFormat.pdf)),
                          onQuickExportPdf: () =>
                              unawaited(_exportDoc(doc, ExportFormat.pdf)),
                          onQuickView: () =>
                              unawaited(openDocumentDetail(context, doc)),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _HomeSelectionHeader extends StatelessWidget {
  const _HomeSelectionHeader({
    required this.count,
    required this.onMove,
    required this.onDelete,
    required this.onDone,
  });

  final int count;
  final VoidCallback onMove;
  final VoidCallback onDelete;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Row(
      children: [
        Text(
          '$count selected',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.primary,
              ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlassPillButton(
                    label: 'Move',
                    icon: Icons.drive_file_move_outlined,
                    onTap: onMove,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  GlassPillButton(
                    label: 'Delete',
                    icon: Icons.delete_outline_rounded,
                    iconColor: colors.danger,
                    onTap: onDelete,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  GlassPillButton(
                    label: 'Done',
                    onTap: onDone,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyLibraryState extends StatelessWidget {
  const _EmptyLibraryState({
    required this.hasQuery,
    required this.colors,
  });

  final bool hasQuery;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          AppSpacing.md,
          AppSpacing.xl,
          AppLayout.navClearance,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 280,
              height: 220,
              child: CustomPaint(
                painter: _GeometricDecorPainter(
                  primary: colors.primary,
                  coral: colors.coral,
                  sunny: colors.sunny,
                ),
              ),
            ),
            GlassContainer(
              elevated: true,
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hasQuery
                        ? Icons.search_off_rounded
                        : Icons.document_scanner_rounded,
                    size: 46,
                    color: colors.primary,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    hasQuery ? 'No matching documents' : 'No documents yet',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    hasQuery
                        ? 'Try a different search term.'
                        : 'Tap Smart Scan or the camera button below to scan offline.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GeometricDecorPainter extends CustomPainter {
  const _GeometricDecorPainter({
    required this.primary,
    required this.coral,
    required this.sunny,
  });

  final Color primary;
  final Color coral;
  final Color sunny;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    canvas.drawCircle(
      Offset(w * 0.16, h * 0.22),
      26,
      Paint()..color = sunny.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      Offset(w * 0.84, h * 0.76),
      30,
      Paint()..color = coral.withValues(alpha: 0.18),
    );
    canvas.drawCircle(
      Offset(w * 0.82, h * 0.20),
      12,
      Paint()..color = primary.withValues(alpha: 0.18),
    );

    void drawTriangle(Offset center, double r, double angle, Color color) {
      final path = Path();
      for (var i = 0; i < 3; i++) {
        final a = angle + i * (2 * math.pi / 3);
        final pt = Offset(
          center.dx + r * math.cos(a),
          center.dy + r * math.sin(a),
        );
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      path.close();
      canvas.drawPath(path, Paint()..color = color);
    }

    drawTriangle(
      Offset(w * 0.18, h * 0.78),
      18,
      -0.3,
      primary.withValues(alpha: 0.16),
    );
    drawTriangle(
      Offset(w * 0.50, h * 0.10),
      14,
      0.5,
      coral.withValues(alpha: 0.18),
    );
  }

  @override
  bool shouldRepaint(covariant _GeometricDecorPainter oldDelegate) =>
      oldDelegate.primary != primary ||
      oldDelegate.coral != coral ||
      oldDelegate.sunny != sunny;
}
