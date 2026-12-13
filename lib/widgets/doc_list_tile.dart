import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/scan_document.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// CamScanner-style frosted glass document row with thumbnail, metadata,
/// selection checkbox, and optional quick action buttons for the top item.
class DocListTile extends StatelessWidget {
  const DocListTile({
    super.key,
    required this.document,
    required this.onTap,
    required this.onMore,
    required this.onToggleSelect,
    this.folderName,
    this.selected = false,
    this.showQuickActions = false,
    this.onQuickShare,
    this.onQuickExportPdf,
    this.onQuickView,
  });

  final ScanDocument document;
  final VoidCallback onTap;
  final VoidCallback onMore;
  final VoidCallback onToggleSelect;
  final String? folderName;
  final bool selected;
  final bool showQuickActions;
  final VoidCallback? onQuickShare;
  final VoidCallback? onQuickExportPdf;
  final VoidCallback? onQuickView;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final cover = document.coverThumbPath;
    final hasCover = cover != null && File(cover).existsSync();
    final formattedDate =
        DateFormat('MM/dd/yyyy HH:mm').format(document.updatedAt);

    return GlassContainer(
      elevated: true,
      borderRadius: AppRadius.lg,
      borderColor: selected ? colors.primary : null,
      fillColor: selected ? colors.primarySoft : null,
      onTap: onTap,
      onLongPress: onMore,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 54,
                height: 70,
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: colors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasCover
                    ? Image.file(
                        File(cover),
                        key: ValueKey(
                          '$cover-${document.updatedAt.microsecondsSinceEpoch}',
                        ),
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                      )
                    : Icon(
                        Icons.description_outlined,
                        size: 26,
                        color: colors.textSecondary,
                      ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            formattedDate,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall,
                          ),
                        ),
                        Text(
                          '  |  ',
                          style: textTheme.bodySmall,
                        ),
                        Icon(
                          Icons.description_outlined,
                          size: 13,
                          color: colors.textSecondary,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '${document.pages.length}',
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                    if (folderName != null) ...[
                      const SizedBox(height: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 12,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                folderName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              InkWell(
                onTap: onToggleSelect,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: selected ? colors.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: selected ? colors.primary : colors.border,
                        width: 1.6,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: colors.onPrimary,
                          )
                        : null,
                  ),
                ),
              ),
            ],
          ),
          if (showQuickActions) ...[
            const SizedBox(height: AppSpacing.md),
            const Divider(height: 1),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: _QuickChipButton(
                    icon: Icons.share_outlined,
                    label: 'Share',
                    onTap: onQuickShare ?? onMore,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _QuickChipButton(
                    icon: Icons.picture_as_pdf_outlined,
                    label: 'Export PDF',
                    accentColor: colors.primary,
                    onTap: onQuickExportPdf ?? onMore,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _QuickChipButton(
                    icon: Icons.visibility_outlined,
                    label: 'View',
                    onTap: onQuickView ?? onTap,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickChipButton extends StatelessWidget {
  const _QuickChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.accentColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final fg = accentColor ?? colors.textPrimary;
    return Material(
      color: colors.surfaceSubtle,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
