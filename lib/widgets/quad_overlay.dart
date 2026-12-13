import 'package:flutter/material.dart';

import '../scanner/geometry.dart';
import '../theme/app_tokens.dart';

/// Draws the live detected quadrilateral over the camera preview,
/// or an animated coral scan line inside the preview bounds when unlocked.
class QuadOverlay extends StatefulWidget {
  const QuadOverlay({
    super.key,
    required this.quad,
    required this.previewPortraitSize,
    this.previewFit = BoxFit.contain,
    this.stabilityProgress = 0.0,
  });

  final Quad? quad;
  final Size previewPortraitSize;
  final BoxFit previewFit;
  final double stabilityProgress;

  @override
  State<QuadOverlay> createState() => _QuadOverlayState();
}

class _QuadOverlayState extends State<QuadOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scanController;

  @override
  void initState() {
    super.initState();
    _scanController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _scanController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _scanController,
        builder: (context, _) {
          return CustomPaint(
            size: Size.infinite,
            painter: _QuadOverlayPainter(
              quad: widget.quad,
              previewPortraitSize: widget.previewPortraitSize,
              previewFit: widget.previewFit,
              stabilityProgress: widget.stabilityProgress,
              scanFraction: _scanController.value,
              primary: colors.primary,
              coral: colors.coral,
              sunny: colors.sunny,
            ),
          );
        },
      ),
    );
  }
}

class _QuadOverlayPainter extends CustomPainter {
  const _QuadOverlayPainter({
    required this.quad,
    required this.previewPortraitSize,
    required this.previewFit,
    required this.stabilityProgress,
    required this.scanFraction,
    required this.primary,
    required this.coral,
    required this.sunny,
  });

  final Quad? quad;
  final Size previewPortraitSize;
  final BoxFit previewFit;
  final double stabilityProgress;
  final double scanFraction;
  final Color primary;
  final Color coral;
  final Color sunny;

  Rect _viewportRect(Size canvasSize) {
    if (previewPortraitSize.width <= 0 || previewPortraitSize.height <= 0) {
      return Offset.zero & canvasSize;
    }
    final fitted = applyBoxFit(previewFit, previewPortraitSize, canvasSize);
    final dest = fitted.destination;
    final dx = (canvasSize.width - dest.width) * 0.5;
    final dy = (canvasSize.height - dest.height) * 0.5;
    return Rect.fromLTWH(dx, dy, dest.width, dest.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final viewport = _viewportRect(size);
    final activeQuad = quad;
    if (activeQuad == null) {
      _paintScanLine(canvas, viewport);
      return;
    }

    Offset mapPt(Offset norm) => Offset(
          viewport.left + norm.dx * viewport.width,
          viewport.top + norm.dy * viewport.height,
        );

    final pts = activeQuad.points.map(mapPt).toList(growable: false);
    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    final strokeColor = stabilityProgress >= 0.9 ? sunny : primary;
    final fillPaint = Paint()
      ..color = strokeColor.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    final strokePaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, strokePaint);

    final dotOuter = Paint()..color = Colors.white;
    final dotInner = Paint()..color = strokeColor;
    for (final pt in pts) {
      canvas.drawCircle(pt, 7.5, dotOuter);
      canvas.drawCircle(pt, 5.0, dotInner);
    }
  }

  void _paintScanLine(Canvas canvas, Rect viewport) {
    final y = viewport.top + viewport.height * (0.14 + 0.72 * scanFraction);
    final left = viewport.left + viewport.width * 0.08;
    final right = viewport.right - viewport.width * 0.08;

    final glow = Paint()
      ..color = coral.withValues(alpha: 0.30)
      ..strokeWidth = 8.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(left, y), Offset(right, y), glow);

    final line = Paint()
      ..shader = LinearGradient(
        colors: [
          coral.withValues(alpha: 0.0),
          coral,
          coral,
          coral.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.18, 0.82, 1.0],
      ).createShader(Rect.fromLTRB(left, y - 2, right, y + 2))
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(left, y), Offset(right, y), line);
  }

  @override
  bool shouldRepaint(covariant _QuadOverlayPainter oldDelegate) =>
      oldDelegate.quad != quad ||
      oldDelegate.previewPortraitSize != previewPortraitSize ||
      oldDelegate.previewFit != previewFit ||
      oldDelegate.stabilityProgress != stabilityProgress ||
      oldDelegate.scanFraction != scanFraction ||
      oldDelegate.primary != primary ||
      oldDelegate.coral != coral;
}
