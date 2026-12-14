import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/scan_document.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// Frosted glass card representing a multi-page scanned document on the home grid.
class DocCard extends StatelessWidget {
  const DocCard({
    super.key,
    required this.document,
    required this.onTap,
    required this.onMore,
    this.selected = false,
    this.showSelectionCheckbox = false,
  });

  final ScanDocument document;
  final VoidCallback onTap;
  final VoidCallback onMore;
  final bool selected;
  final bool showSelectionCheckbox;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final checkFill = dark ? const Color(0xFFF4F6FA) : const Color(0xFF14171F);
    final checkFg = dark ? const Color(0xFF090C11) : Colors.white;
    final textTheme = Theme.of(context).textTheme;
    final cover = document.coverThumbPath;
    final hasCover = cover != null && File(cover).existsSync();
    final dateText = DateFormat('MMM d, yyyy').format(document.updatedAt);

    return GlassContainer(
      elevated: true,
      borderRadius: AppRadius.lg,
      borderColor: selected ? colors.textPrimary : null,
      fillColor: selected ? colors.surfaceSubtle : null,
      onTap: onTap,
      onLongPress: onMore,
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasCover)
                    Image.file(
                      File(cover),
                      key: ValueKey(
                        '$cover-${document.updatedAt.microsecondsSinceEpoch}',
                      ),
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    )
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(color: colors.surfaceSubtle),
                      child: Icon(
                        Icons.description_outlined,
                        size: 40,
                        color: colors.textSecondary,
                      ),
                    ),
                  if (showSelectionCheckbox || selected)
                    Positioned(
                      top: AppSpacing.xs,
                      left: AppSpacing.xs,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: selected
                              ? checkFill
                              : const Color(0x73000000),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected ? checkFill : Colors.white,
                            width: 1.6,
                          ),
                        ),
                        child: selected
                            ? Icon(
                                Icons.check_rounded,
                                size: 15,
                                color: checkFg,
                              )
                            : null,
                      ),
                    ),
                  Positioned(
                    top: AppSpacing.xs,
                    right: AppSpacing.xs,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colors.navy.withValues(alpha: 0.82),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        '${document.pages.length} p',
                        style: textTheme.labelSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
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
                    Text(
                      dateText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 32,
                height: 32,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  tooltip: 'More options',
                  onPressed: onMore,
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
