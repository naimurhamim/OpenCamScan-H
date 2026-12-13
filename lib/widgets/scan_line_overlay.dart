import 'package:flutter/material.dart';

/// Animated vertical scan-line sweep displayed while OpenCV processes a scanned page.
class ScanLineOverlay extends StatefulWidget {
  const ScanLineOverlay({
    super.key,
    this.label = 'Processing...',
    this.accentColor = const Color(0xFF2F5BFF),
    this.compact = false,
  });

  final String label;
  final Color accentColor;
  final bool compact;

  @override
  State<ScanLineOverlay> createState() => _ScanLineOverlayState();
}

class _ScanLineOverlayState extends State<ScanLineOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      return Container(
        color: Colors.black26,
        alignment: Alignment.center,
        child: widget.compact
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.accentColor,
                ),
              )
            : _StatusPill(label: widget.label, color: widget.accentColor),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeInOutSine.transform(_controller.value);
        final movingDown = _controller.status == AnimationStatus.forward;
        return Stack(
          fit: StackFit.expand,
          children: [
            Container(color: Colors.black.withValues(alpha: 0.22)),
            CustomPaint(
              painter: _ScanBeamPainter(
                progress: t,
                movingDown: movingDown,
                color: widget.accentColor,
                compact: widget.compact,
              ),
            ),
            if (!widget.compact)
              Align(
                alignment: const Alignment(0, 0.84),
                child: _StatusPill(
                  label: widget.label,
                  color: widget.accentColor,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xCC12151F),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: color,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanBeamPainter extends CustomPainter {
  _ScanBeamPainter({
    required this.progress,
    required this.movingDown,
    required this.color,
    required this.compact,
  });

  final double progress;
  final bool movingDown;
  final Color color;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final y = (size.height * (0.06 + progress * 0.88)).clamp(0.0, size.height);
    final trailHeight = compact ? size.height * 0.35 : size.height * 0.22;

    final trailRect = movingDown
        ? Rect.fromLTRB(0, (y - trailHeight).clamp(0.0, y), size.width, y)
        : Rect.fromLTRB(
            0,
            y,
            size.width,
            (y + trailHeight).clamp(y, size.height),
          );

    final trailPaint = Paint()
      ..shader = LinearGradient(
        begin: movingDown ? Alignment.topCenter : Alignment.bottomCenter,
        end: movingDown ? Alignment.bottomCenter : Alignment.topCenter,
        colors: [
          color.withValues(alpha: 0.0),
          color.withValues(alpha: 0.32),
        ],
      ).createShader(trailRect);
    canvas.drawRect(trailRect, trailPaint);

    final glowPaint = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..strokeWidth = compact ? 3.5 : 6.0
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, compact ? 2.5 : 5.0);
    canvas.drawLine(Offset(0, y), Offset(size.width, y), glowPaint);

    final corePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..strokeWidth = compact ? 1.5 : 2.2;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), corePaint);
  }

  @override
  bool shouldRepaint(covariant _ScanBeamPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.movingDown != movingDown ||
        oldDelegate.color != color ||
        oldDelegate.compact != compact;
  }
}
