import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Minimal monochrome rounded-square icon tile shared by Home and Tools.
class QuickToolTile extends StatelessWidget {
  const QuickToolTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tintColor,
    this.circleSize = 48,
  });

  final IconData icon;
  final String label;
  final Color? tintColor;
  final VoidCallback onTap;
  final double circleSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final boxFill = dark ? const Color(0xFF141820) : const Color(0xFFF5F7FA);
    final boxBorder = dark ? const Color(0x24FFFFFF) : const Color(0xFFDCE3EC);
    final iconColor = tintColor ?? colors.textPrimary;

    return Semantics(
      label: label,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: circleSize,
                height: circleSize,
                decoration: BoxDecoration(
                  color: boxFill,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: boxBorder, width: 1),
                ),
                child: Icon(icon, size: 22, color: iconColor),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
