import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../providers/documents_provider.dart';
import '../providers/update_provider.dart';
import '../services/camscanner_import_service.dart';
import '../services/scan_flow.dart';
import '../services/update_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_card.dart';
import '../widgets/export_sheet.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';
import 'document_detail_screen.dart';
import 'settings_screen.dart';

enum _DocSortMode { dateDesc, nameAsc }

/// Documents library home screen with search, sort, 2-column glass grid,
/// geometric empty state, and bottom Scan/Import actions.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.onOpenSettings,
    this.onExportDocument,
    this.onShareDocument,
  });

  final VoidCallback? onOpenSettings;
  final Future<void> Function(BuildContext context, ScanDocument doc)?
      onExportDocument;
  final Future<void> Function(BuildContext context, ScanDocument doc)?
      onShareDocument;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  _DocSortMode _sortMode = _DocSortMode.dateDesc;
  bool _importingShares = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initShareReceiver());
    });
  }

  Future<void> _initShareReceiver() async {
    final initial =
        await CamScannerImportService.registerAndConsumeInitialShares(
      (files) {
        if (!mounted || files.isEmpty || _importingShares) return;
        unawaited(_handleSharedFiles(files));
      },
    );
    if (mounted && initial.isNotEmpty) {
      await _handleSharedFiles(initial);
    }
  }

  Future<void> _handleSharedFiles(List<ImportCandidate> files) async {
    if (_importingShares || !mounted) return;
    _importingShares = true;
    try {
      await runBulkImportWithProgress(context, preloadedCandidates: files);
    } finally {
      _importingShares = false;
    }
  }

  @override
  void dispose() {
    CamScannerImportService.clearShareListener();
    _searchController.dispose();
    super.dispose();
  }

  List<ScanDocument> _filteredDocs(List<ScanDocument> source) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<ScanDocument>.from(source)
        : source
            .where((d) => d.title.toLowerCase().contains(q))
            .toList();

    switch (_sortMode) {
      case _DocSortMode.dateDesc:
        filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case _DocSortMode.nameAsc:
        filtered.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
    }
    return filtered;
  }

  Future<void> _showDocMenu(ScanDocument doc) async {
    final colors = context.appColors;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: GlassContainer(
              blur: 18,
              elevated: true,
              borderRadius: AppRadius.xl,
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.edit_rounded),
                    title: const Text('Rename'),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      unawaited(_renameDocument(doc));
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.picture_as_pdf_rounded),
                    title: const Text('Export PDF / JPG'),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      final handler = widget.onExportDocument ?? showExportSheet;
                      unawaited(handler(context, doc));
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.share_rounded),
                    title: const Text('Share'),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      final shareHandler = widget.onShareDocument ??
                          widget.onExportDocument ??
                          showExportSheet;
                      unawaited(shareHandler(context, doc));
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: colors.danger,
                    ),
                    title: Text(
                      'Delete',
                      style: TextStyle(color: colors.danger),
                    ),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      unawaited(_confirmDeleteDocument(doc));
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _renameDocument(ScanDocument doc) async {
    final ctrl = TextEditingController(text: doc.title);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Document'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
          decoration: const InputDecoration(hintText: 'Document name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated != null && mounted) {
      await context.read<DocumentsProvider>().renameDocument(doc.id, updated);
    }
  }

  Future<void> _confirmDeleteDocument(ScanDocument doc) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document?'),
        content: Text(
          'Delete "${doc.title}" and all ${doc.pages.length} pages permanently?',
        ),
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
    if (ok == true && mounted) {
      await context.read<DocumentsProvider>().deleteDocument(doc.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final provider = context.watch<DocumentsProvider>();
    final updateProvider = context.watch<UpdateProvider>();
    final docs = _filteredDocs(provider.documents);

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayout.maxContentWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TopUpdateBanner(updateProvider: updateProvider),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.md,
                      AppSpacing.lg,
                      AppSpacing.sm,
                    ),
                    child: Row(
                      children: [
                        const AppLogoMark(size: 44),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'OpenCamScan',
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              Text(
                                '100% Offline Scanning • Open Source',
                                style: textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            GlassCircleButton(
                              icon: Icons.tune_rounded,
                              tooltip: 'Settings',
                              onTap: widget.onOpenSettings ??
                                  () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => const SettingsScreen(),
                                        ),
                                      ),
                            ),
                            if (updateProvider.hasUpdate)
                              Positioned(
                                top: 2,
                                right: 2,
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: colors.primary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: (v) => setState(() => _query = v),
                            decoration: InputDecoration(
                              hintText: 'Search documents...',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _query = '');
                                      },
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        GlassPillButton(
                          label: _sortMode == _DocSortMode.dateDesc
                              ? 'Date'
                              : 'Name',
                          icon: Icons.sort_rounded,
                          onTap: () {
                            setState(() {
                              _sortMode = _sortMode == _DocSortMode.dateDesc
                                  ? _DocSortMode.nameAsc
                                  : _DocSortMode.dateDesc;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Expanded(
                    child: provider.loading
                        ? const Center(child: CircularProgressIndicator())
                        : docs.isEmpty
                            ? _EmptyLibraryState(
                                hasQuery: _query.trim().isNotEmpty,
                                colors: colors,
                              )
                            : GridView.builder(
                                padding: const EdgeInsets.fromLTRB(
                                  AppSpacing.lg,
                                  AppSpacing.xs,
                                  AppSpacing.lg,
                                  AppLayout.navClearance,
                                ),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  crossAxisSpacing: AppSpacing.md,
                                  mainAxisSpacing: AppSpacing.md,
                                  childAspectRatio: 0.76,
                                ),
                                itemCount: docs.length,
                                itemBuilder: (context, index) {
                                  final doc = docs[index];
                                  return DocCard(
                                    document: doc,
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => DocumentDetailScreen(
                                          documentId: doc.id,
                                          onExportRequested:
                                              widget.onExportDocument ??
                                                  showExportSheet,
                                        ),
                                      ),
                                    ),
                                    onMore: () => unawaited(_showDocMenu(doc)),
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassPillButton(
              label: 'Import',
              icon: Icons.photo_library_rounded,
              onTap: () => unawaited(showImportOptionsSheet(context)),
            ),
            const SizedBox(width: AppSpacing.md),
            NavyPillButton(
              label: 'Scan Document',
              icon: Icons.camera_alt_rounded,
              onPressed: () => unawaited(ScanFlow.startCameraScan(context)),
            ),
          ],
        ),
      ),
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
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          0,
          AppSpacing.xl,
          AppSpacing.xxl,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 300,
              height: 250,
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
                    size: 48,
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
                        : 'Scan papers, receipts, or notes with automatic edge detection.',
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

class _TopUpdateBanner extends StatelessWidget {
  const _TopUpdateBanner({required this.updateProvider});

  final UpdateProvider updateProvider;

  @override
  Widget build(BuildContext context) {
    final info = updateProvider.availableUpdate;
    final show = updateProvider.showTopBanner && info != null;
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                0,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: GlassContainer(
                    borderRadius: AppRadius.pill,
                    blur: 10,
                    elevated: true,
                    borderColor: colors.primary.withValues(alpha: 0.7),
                    onTap: () => unawaited(
                      UpdateService.showUpdateAvailableDialog(context, info),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.system_update_rounded,
                          size: 18,
                          color: colors.primary,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            'Update v${info.latestVersion} available',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        GestureDetector(
                          onTap: () => unawaited(
                            UpdateService.showUpdateAvailableDialog(
                              context,
                              info,
                            ),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(AppRadius.pill),
                            ),
                            child: Text(
                              'View',
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.onPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        InkWell(
                          onTap: updateProvider.dismissTopBanner,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
