import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Descriptor for a single segment inside [SimpleButtonGroup].
class SimpleButtonItem {
  const SimpleButtonItem({
    this.label,
    this.icon,
    this.tooltip,
    this.badgeCount,
    this.selected = false,
    this.destructive = false,
    this.enabled = true,
    this.onTap,
  });

  final String? label;
  final IconData? icon;
  final String? tooltip;
  final int? badgeCount;
  final bool selected;
  final bool destructive;
  final bool enabled;
  final VoidCallback? onTap;
}

class _SimplePalette {
  const _SimplePalette({
    required this.dark,
    required this.baseFill,
    required this.activeFill,
    required this.disabledFill,
    required this.border,
    required this.contrastFill,
    required this.contrastForeground,
    required this.primaryText,
    required this.secondaryText,
    required this.danger,
    required this.badgeFill,
    required this.badgeText,
  });

  factory _SimplePalette.of(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return _SimplePalette(
      dark: dark,
      baseFill: dark ? const Color(0xFF0D1016) : Colors.white,
      activeFill: dark ? const Color(0xFF1C222E) : const Color(0xFFF1F5F9),
      disabledFill: dark ? const Color(0xFF141820) : const Color(0xFFF3F5F8),
      border: dark ? const Color(0x26FFFFFF) : const Color(0xFFDCE3EC),
      contrastFill: const Color(0xFFF4F6FA),
      contrastForeground: const Color(0xFF090C11),
      primaryText: colors.textPrimary,
      secondaryText: colors.textSecondary,
      danger: colors.danger,
      badgeFill: dark ? const Color(0xFF26397A) : colors.primarySoft,
      badgeText: dark ? const Color(0xFF93B4FF) : colors.primary,
    );
  }

  final bool dark;
  final Color baseFill;
  final Color activeFill;
  final Color disabledFill;
  final Color border;
  final Color contrastFill;
  final Color contrastForeground;
  final Color primaryText;
  final Color secondaryText;
  final Color danger;
  final Color badgeFill;
  final Color badgeText;
}

/// Minimal 1px-bordered horizontal segmented control matching the clean Dark/Light UI style.
class SimpleButtonGroup extends StatelessWidget {
  const SimpleButtonGroup({
    super.key,
    required this.items,
    this.expand = true,
    this.contrastActive = false,
    this.borderRadius = AppRadius.sm,
    this.height = 38.0,
  });

  final List<SimpleButtonItem> items;
  final bool expand;
  final bool contrastActive;
  final double borderRadius;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final palette = _SimplePalette.of(context);
    final innerRadius = (borderRadius - 1).clamp(0.0, borderRadius);

    return Container(
      decoration: BoxDecoration(
        color: palette.baseFill,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: palette.border, width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(innerRadius),
        child: SizedBox(
          height: height,
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Container(width: 1, color: palette.border),
                if (expand)
                  Expanded(
                    child: _SegmentTile(
                      item: items[i],
                      palette: palette,
                      contrastActive: contrastActive,
                      expand: true,
                    ),
                  )
                else
                  _SegmentTile(
                    item: items[i],
                    palette: palette,
                    contrastActive: contrastActive,
                    expand: false,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentTile extends StatelessWidget {
  const _SegmentTile({
    required this.item,
    required this.palette,
    required this.contrastActive,
    required this.expand,
  });

  final SimpleButtonItem item;
  final _SimplePalette palette;
  final bool contrastActive;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final isContrastSelected =
        item.selected && item.enabled && contrastActive && palette.dark;

    late final Color bg;
    if (!item.enabled) {
      bg = palette.disabledFill;
    } else if (isContrastSelected) {
      bg = palette.contrastFill;
    } else if (item.selected) {
      bg = palette.activeFill;
    } else {
      bg = Colors.transparent;
    }

    late final Color fg;
    if (!item.enabled) {
      fg = palette.secondaryText.withValues(alpha: 0.45);
    } else if (isContrastSelected) {
      fg = palette.contrastForeground;
    } else if (item.destructive && !item.selected) {
      fg = palette.danger;
    } else {
      fg = palette.primaryText;
    }

    Widget content = Material(
      color: bg,
      child: InkWell(
        onTap: item.enabled ? item.onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Center(
            widthFactor: expand ? null : 1,
            child: _ButtonLabelRow(
              icon: item.icon,
              label: item.label,
              badgeCount: item.badgeCount,
              foreground: fg,
              bold: item.selected,
              palette: palette,
              invertedBadge: isContrastSelected,
            ),
          ),
        ),
      ),
    );

    if (item.tooltip != null && item.tooltip!.isNotEmpty) {
      content = Tooltip(message: item.tooltip!, child: content);
    }

    return Semantics(
      button: true,
      enabled: item.enabled,
      selected: item.selected,
      label: item.tooltip ?? item.label,
      child: content,
    );
  }
}

/// Compact 1px-bordered single action button with optional icon and numeric badge.
class SimpleBadgeButton extends StatelessWidget {
  const SimpleBadgeButton({
    super.key,
    this.label,
    this.icon,
    this.badgeCount,
    this.tooltip,
    this.destructive = false,
    this.borderRadius = AppRadius.sm,
    this.height = 36.0,
    required this.onTap,
  });

  final String? label;
  final IconData? icon;
  final int? badgeCount;
  final String? tooltip;
  final bool destructive;
  final double borderRadius;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = _SimplePalette.of(context);
    final enabled = onTap != null;
    final radius = BorderRadius.circular(borderRadius);
    final fg = !enabled
        ? palette.secondaryText.withValues(alpha: 0.45)
        : (destructive ? palette.danger : palette.primaryText);

    Widget button = Container(
      height: height,
      decoration: BoxDecoration(
        color: enabled ? palette.baseFill : palette.disabledFill,
        borderRadius: radius,
        border: Border.all(color: palette.border, width: 1),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _ButtonLabelRow(
              icon: icon,
              label: label,
              badgeCount: badgeCount,
              foreground: fg,
              bold: false,
              palette: palette,
            ),
          ),
        ),
      ),
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      button = Tooltip(message: tooltip!, child: button);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip ?? label,
      child: button,
    );
  }
}

class _ButtonLabelRow extends StatelessWidget {
  const _ButtonLabelRow({
    required this.icon,
    required this.label,
    required this.badgeCount,
    required this.foreground,
    required this.bold,
    required this.palette,
    this.invertedBadge = false,
  });

  final IconData? icon;
  final String? label;
  final int? badgeCount;
  final Color foreground;
  final bool bold;
  final _SimplePalette palette;
  final bool invertedBadge;

  @override
  Widget build(BuildContext context) {
    final hasLabel = label != null && label!.isNotEmpty;
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: foreground),
          if (hasLabel) const SizedBox(width: 5),
        ],
        if (hasLabel)
          Flexible(
            child: Text(
              label!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: foreground,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                  ),
            ),
          ),
        if (badgeCount != null && badgeCount! > 0) ...[
          const SizedBox(width: 6),
          _CountBadge(
            count: badgeCount!,
            palette: palette,
            inverted: invertedBadge,
          ),
        ],
      ],
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({
    required this.count,
    required this.palette,
    this.inverted = false,
  });

  final int count;
  final _SimplePalette palette;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    final text = count > 99 ? '99+' : '$count';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: inverted
            ? palette.contrastForeground.withValues(alpha: 0.12)
            : palette.badgeFill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: inverted ? palette.contrastForeground : palette.badgeText,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}
