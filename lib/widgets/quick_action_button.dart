import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Circular soft-tinted icon button with centered label below, shared by Home and Tools.
class QuickToolTile extends StatelessWidget {
  const QuickToolTile({
    super.key,
    required this.icon,
    required this.label,
    required this.tintColor,
    required this.onTap,
    this.circleSize = 48,
  });

  final IconData icon;
  final String label;
  final Color tintColor;
  final VoidCallback onTap;
  final double circleSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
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
                  shape: BoxShape.circle,
                  color: tintColor.withValues(alpha: 0.14),
                  border: Border.all(
                    color: tintColor.withValues(alpha: 0.25),
                  ),
                ),
                child: Icon(icon, size: 22, color: tintColor),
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
