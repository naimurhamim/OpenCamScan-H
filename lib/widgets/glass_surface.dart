import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';

/// Soft sky/navy gradient + ambient orb backdrop shared across screens and overlays.
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      colors.bgGradientTop,
                      colors.bg,
                      colors.bgGradientBottom,
                    ],
                  ),
                ),
              ),
              Positioned(
                top: -90,
                left: -70,
                child: _AmbientOrb(
                  size: 300,
                  color:
                      colors.orbPrimary.withValues(alpha: dark ? 0.12 : 0.45),
                ),
              ),
              Positioned(
                top: 140,
                right: -110,
                child: _AmbientOrb(
                  size: 300,
                  color: colors.orbAccent.withValues(alpha: dark ? 0.06 : 0.18),
                ),
              ),
              Positioned(
                bottom: -110,
                left: 30,
                child: _AmbientOrb(
                  size: 290,
                  color:
                      colors.orbPrimary.withValues(alpha: dark ? 0.08 : 0.36),
                ),
              ),
            ],
          ),
        ),
        child,
      ],
    );
  }
}

class _AmbientOrb extends StatelessWidget {
  const _AmbientOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

/// Frosted translucent glass card container with optional tap feedback.
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = AppRadius.lg,
    this.blur = 0,
    this.elevated = false,
    this.borderColor,
    this.fillColor,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double borderRadius;
  final double blur;
  final bool elevated;
  final Color? borderColor;
  final Color? fillColor;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final radius = BorderRadius.circular(borderRadius);
    final effectiveFill =
        fillColor ?? (elevated ? colors.glassFillElevated : colors.glassFill);
    final effectiveBorder = borderColor ?? colors.glassBorder;
    final useGradient = blur <= 0 && fillColor == null;

    final inner = Container(
      decoration: BoxDecoration(
        color: useGradient ? null : effectiveFill,
        gradient: useGradient
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  effectiveFill,
                  colors.glassFill,
                ],
              )
            : null,
        borderRadius: radius,
        border: Border.all(color: effectiveBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: colors.glassShadow,
            blurRadius: blur > 0 ? 18 : 12,
            offset: Offset(0, blur > 0 ? 6 : 4),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: radius,
          child: Padding(
            padding: padding ?? EdgeInsets.zero,
            child: child,
          ),
        ),
      ),
    );

    if (blur <= 0) {
      return inner;
    }

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: inner,
        ),
      ),
    );
  }
}

/// Circular frosted glass button (44-48dp) with optional numeric badge dot.
class GlassCircleButton extends StatelessWidget {
  const GlassCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.badgeCount = 0,
    this.size = 46,
    this.iconColor,
    this.fillColor,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;
  final int badgeCount;
  final double size;
  final Color? iconColor;
  final Color? fillColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Semantics(
      label: tooltip,
      button: true,
      child: Tooltip(
        message: tooltip,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            GlassContainer(
              borderRadius: AppRadius.pill,
              blur: 0,
              elevated: true,
              fillColor: fillColor,
              onTap: onTap,
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(
                  icon,
                  size: AppIconSize.md,
                  color: iconColor ?? colors.textPrimary,
                ),
              ),
            ),
            if (badgeCount > 0)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                  decoration: BoxDecoration(
                    color: colors.coral,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: colors.surface, width: 1.5),
                  ),
                  child: Center(
                    child: Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact flat-bordered button for actions and filter options.
class GlassPillButton extends StatelessWidget {
  const GlassPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.iconColor,
    this.selected = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? iconColor;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(AppRadius.sm);
    final fill = dark
        ? (selected ? const Color(0xFFF4F6FA) : const Color(0xFF0D1016))
        : (selected ? const Color(0xFFF1F5F9) : Colors.white);
    final borderColor = selected
        ? (dark ? const Color(0xFFF4F6FA) : colors.border)
        : colors.border;
    final fg = (dark && selected) ? const Color(0xFF090C11) : colors.textPrimary;

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 16,
                    color: (dark && selected) ? fg : (iconColor ?? fg),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: fg,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Primary dark-navy pill button (or royal blue in dark mode) for hero CTAs.
class NavyPillButton extends StatelessWidget {
  const NavyPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final style = AppTheme.navyPillButtonStyle(colors, dark: dark);

    if (icon != null) {
      return FilledButton.icon(
        style: style,
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        label: Text(label),
      );
    }

    return FilledButton(
      style: style,
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

/// Renders the custom app logo mark with a crisp vector painter fallback.
class AppLogoMark extends StatelessWidget {
  const AppLogoMark({super.key, this.size = 56});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.glassFillElevated,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: colors.glassBorder, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: colors.glassShadow,
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/images/app_logo.png',
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => CustomPaint(
          painter: _FallbackLogoPainter(
            primary: colors.primary,
            coral: colors.coral,
          ),
        ),
      ),
    );
  }
}

class _FallbackLogoPainter extends CustomPainter {
  const _FallbackLogoPainter({
    required this.primary,
    required this.coral,
  });

  final Color primary;
  final Color coral;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bracket = Paint()
      ..color = primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.08
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    const m = 0.22;
    const arm = 0.16;

    // Top-left, top-right, bottom-right, bottom-left viewfinder corners.
    final path = Path()
      ..moveTo(w * m, h * (m + arm))
      ..lineTo(w * m, h * m)
      ..lineTo(w * (m + arm), h * m)
      ..moveTo(w * (1 - m - arm), h * m)
      ..lineTo(w * (1 - m), h * m)
      ..lineTo(w * (1 - m), h * (m + arm))
      ..moveTo(w * (1 - m), h * (1 - m - arm))
      ..lineTo(w * (1 - m), h * (1 - m))
      ..lineTo(w * (1 - m - arm), h * (1 - m))
      ..moveTo(w * (m + arm), h * (1 - m))
      ..lineTo(w * m, h * (1 - m))
      ..lineTo(w * m, h * (1 - m - arm));
    canvas.drawPath(path, bracket);

    final scanLine = Paint()
      ..color = coral
      ..strokeWidth = w * 0.07
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.25, h * 0.5),
      Offset(w * 0.75, h * 0.5),
      scanLine,
    );
  }

  @override
  bool shouldRepaint(covariant _FallbackLogoPainter oldDelegate) =>
      oldDelegate.primary != primary || oldDelegate.coral != coral;
}
