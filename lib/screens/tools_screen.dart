import 'dart:async';

import 'package:flutter/material.dart';

import '../services/scan_flow.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_actions.dart';
import '../widgets/export_sheet.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';
import '../widgets/quick_action_button.dart';
import 'camera_screen.dart';

/// CamScanner-style Tools tab exposing currently working scan, import, and export workflows.
class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppLayout.navClearance,
      ),
      children: [
        Row(
          children: [
            Text(
              'Tools',
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: colors.primarySoft,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Text(
                '100% Offline',
                style: textTheme.labelSmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        _ToolCategoryCard(
          title: 'Scan',
          items: [
            QuickToolTile(
              icon: Icons.document_scanner_rounded,
              label: 'Smart Scan',
              tintColor: colors.primary,
              onTap: () => unawaited(
                ScanFlow.startCameraScan(
                  context,
                  initialMode: CameraScanMode.single,
                ),
              ),
            ),
            QuickToolTile(
              icon: Icons.burst_mode_rounded,
              label: 'Batch Scan',
              tintColor: colors.coral,
              onTap: () => unawaited(
                ScanFlow.startCameraScan(
                  context,
                  initialMode: CameraScanMode.batch,
                ),
              ),
            ),
            QuickToolTile(
              icon: Icons.badge_rounded,
              label: 'ID Cards',
              tintColor: colors.sunny,
              onTap: () => unawaited(ScanFlow.startIdCardScan(context)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        _ToolCategoryCard(
          title: 'Import',
          items: [
            QuickToolTile(
              icon: Icons.photo_library_rounded,
              label: 'Import Images',
              tintColor: colors.success,
              onTap: () => unawaited(ScanFlow.startGalleryImport(context)),
            ),
            QuickToolTile(
              icon: Icons.drive_folder_upload_rounded,
              label: 'Import Files',
              tintColor: colors.warning,
              onTap: () => unawaited(runBulkImportWithProgress(context)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        _ToolCategoryCard(
          title: 'Edit',
          items: [
            QuickToolTile(
              icon: Icons.draw_rounded,
              label: 'Sign',
              tintColor: colors.primary,
              onTap: () => unawaited(launchSignTool(context)),
            ),
            QuickToolTile(
              icon: Icons.branding_watermark_rounded,
              label: 'Watermark',
              tintColor: colors.coral,
              onTap: () => unawaited(launchWatermarkTool(context)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        _ToolCategoryCard(
          title: 'Export',
          items: [
            QuickToolTile(
              icon: Icons.picture_as_pdf_rounded,
              label: 'Export PDF',
              tintColor: colors.coral,
              onTap: () => unawaited(
                showDocumentPickerForExport(
                  context,
                  format: ExportFormat.pdf,
                ),
              ),
            ),
            QuickToolTile(
              icon: Icons.image_rounded,
              label: 'Export JPG',
              tintColor: colors.primary,
              onTap: () => unawaited(
                showDocumentPickerForExport(
                  context,
                  format: ExportFormat.jpg,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        GlassContainer(
          borderRadius: AppRadius.lg,
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                color: colors.primary,
                size: 20,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'More tools (Offline OCR Text, Google Drive Backup) will be added in future updates.',
                  style: textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ToolCategoryCard extends StatelessWidget {
  const _ToolCategoryCard({
    required this.title,
    required this.items,
  });

  final String title;
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    const cols = 4;
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += cols) {
      final slice = items.skip(i).take(cols).toList(growable: false);
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in slice) Expanded(child: item),
            for (var pad = slice.length; pad < cols; pad++)
              const Expanded(child: SizedBox.shrink()),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: AppSpacing.xs, bottom: AppSpacing.sm),
          child: Text(
            title,
            style: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: context.appColors.textSecondary,
            ),
          ),
        ),
        GlassContainer(
          elevated: true,
          borderRadius: AppRadius.lg,
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var r = 0; r < rows.length; r++) ...[
                if (r > 0) const SizedBox(height: AppSpacing.sm),
                rows[r],
              ],
            ],
          ),
        ),
      ],
    );
  }
}
