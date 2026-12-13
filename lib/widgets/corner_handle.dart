import 'package:flutter/material.dart';

/// Paints the dimmed outside mask and crop quadrilateral polygon.
class CropPolygonPainter extends CustomPainter {
  const CropPolygonPainter({
    required this.corners,
    required this.lineColor,
  });

  final List<Offset> corners;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.length != 4) return;

    final quadPath = Path()
      ..moveTo(corners[0].dx, corners[0].dy)
      ..lineTo(corners[1].dx, corners[1].dy)
      ..lineTo(corners[2].dx, corners[2].dy)
      ..lineTo(corners[3].dx, corners[3].dy)
      ..close();

    // Dim area outside the crop polygon using even-odd fill.
    final maskPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(quadPath, Offset.zero);
    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withValues(alpha: 0.42),
    );

    canvas.drawPath(
      quadPath,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CropPolygonPainter oldDelegate) =>
      oldDelegate.lineColor != lineColor || !_listEquals(oldDelegate.corners, corners);

  bool _listEquals(List<Offset> a, List<Offset> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Circular draggable corner handle for crop adjustment.
class CornerHandle extends StatelessWidget {
  const CornerHandle({
    super.key,
    required this.center,
    required this.color,
    required this.active,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
  });

  final Offset center;
  final Color color;
  final bool active;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;

  static const double hitSize = 44;

  @override
  Widget build(BuildContext context) {
    final dotSize = active ? 24.0 : 20.0;
    return Positioned(
      left: center.dx - hitSize * 0.5,
      top: center.dy - hitSize * 0.5,
      width: hitSize,
      height: hitSize,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: onPanStart,
        onPanUpdate: onPanUpdate,
        onPanEnd: onPanEnd,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: dotSize,
            height: dotSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: color, width: 3.2),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill-shaped draggable handle placed at the midpoint of a crop quad edge.
class EdgeMidpointHandle extends StatelessWidget {
  const EdgeMidpointHandle({
    super.key,
    required this.center,
    required this.angleRadians,
    required this.color,
    required this.active,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
  });

  final Offset center;
  final double angleRadians;
  final Color color;
  final bool active;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;

  static const double hitSize = 40;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: center.dx - hitSize * 0.5,
      top: center.dy - hitSize * 0.5,
      width: hitSize,
      height: hitSize,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: onPanStart,
        onPanUpdate: onPanUpdate,
        onPanEnd: onPanEnd,
        child: Center(
          child: Transform.rotate(
            angle: angleRadians,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              width: active ? 26 : 22,
              height: active ? 10 : 8,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: color, width: 2.2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x38000000),
                    blurRadius: 4,
                    offset: Offset(0, 1),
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
