import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../scanner/scanner_engine.dart';
import '../theme/app_tokens.dart';
import '../widgets/corner_handle.dart';
import '../widgets/glass_surface.dart';
import 'filter_screen.dart';

/// Output returned when cropping/adjusting an existing or newly captured page.
class CropResult {
  const CropResult({
    required this.sourceQuad,
    required this.rotation,
  });

  final Quad sourceQuad;
  final int rotation;
}

/// Interactive quadrilateral adjustment screen with corner + edge-midpoint handles,
/// 90° rotation, auto-detect, and live RawMagnifier loupe.
class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.imagePath,
    required this.initialQuad,
    this.initialRotation = 0,
    this.initialFilter,
    this.initialBrightness = 0.0,
    this.initialContrast = 1.0,
    this.editMode = false,
  });

  final String imagePath;
  final Quad initialQuad;
  final int initialRotation;
  final FilterType? initialFilter;
  final double initialBrightness;
  final double initialContrast;
  final bool editMode;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late Quad _displayQuad;
  late int _rotation;
  Size? _rawImageSize;
  bool _detecting = false;

  int? _activeCorner;
  int? _activeEdge;
  Offset? _loupeFocalStage;

  @override
  void initState() {
    super.initState();
    _rotation = ((widget.initialRotation % 4) + 4) % 4;
    _displayQuad = widget.initialQuad.rotate90(_rotation, 1.0, 1.0).clamped();
    unawaited(_resolveImageSize());
  }

  Future<void> _resolveImageSize() async {
    final file = File(widget.imagePath);
    if (!file.existsSync()) return;
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final w = frame.image.width.toDouble();
    final h = frame.image.height.toDouble();
    frame.image.dispose();
    codec.dispose();
    if (mounted) {
      setState(() => _rawImageSize = Size(w, h));
    }
  }

  Size get _rotatedImageSize {
    final raw = _rawImageSize ?? const Size(3, 4);
    return _rotation.isOdd ? Size(raw.height, raw.width) : raw;
  }

  Rect _fittedImageRect(Size stageSize) {
    final fitted = applyBoxFit(BoxFit.contain, _rotatedImageSize, stageSize);
    final dest = fitted.destination;
    return Rect.fromLTWH(
      (stageSize.width - dest.width) * 0.5,
      (stageSize.height - dest.height) * 0.5,
      dest.width,
      dest.height,
    );
  }

  Offset _toStage(Offset norm, Rect rect) => Offset(
        rect.left + norm.dx * rect.width,
        rect.top + norm.dy * rect.height,
      );

  Future<void> _runAutoDetect() async {
    if (_detecting) return;
    setState(() => _detecting = true);
    try {
      final engine = context.read<ScannerEngine>();
      final detected = await engine.detectImageFile(widget.imagePath);
      if (!mounted) return;
      if (detected != null) {
        setState(() {
          _displayQuad = detected.rotate90(_rotation, 1.0, 1.0).clamped();
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No clear paper edges found.')),
        );
      }
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  void _setFullPage() {
    setState(() => _displayQuad = Quad.fullInset(0.02));
  }

  void _rotate90() {
    setState(() {
      _rotation = (_rotation + 1) % 4;
      _displayQuad = _displayQuad.rotate90(1, 1.0, 1.0).clamped();
    });
  }

  Quad get _sourceQuad =>
      _displayQuad.rotate90((4 - _rotation) % 4, 1.0, 1.0).clamped();

  Future<void> _onConfirm() async {
    if (!_displayQuad.isConvex) return;
    final sourceQuad = _sourceQuad;
    if (widget.editMode) {
      Navigator.of(context).pop(
        CropResult(sourceQuad: sourceQuad, rotation: _rotation),
      );
      return;
    }

    final result = await Navigator.of(context).push<FilterActionResult>(
      MaterialPageRoute(
        builder: (_) => FilterScreen(
          imagePath: widget.imagePath,
          quad: sourceQuad,
          rotation: _rotation,
          initialFilter: widget.initialFilter,
          initialBrightness: widget.initialBrightness,
          initialContrast: widget.initialContrast,
          editMode: false,
        ),
      ),
    );
    if (!mounted || result == null) return;
    Navigator.of(context).pop(result);
  }

  void _dragCorner(int index, Offset stageDelta, Rect imageRect) {
    final dx = stageDelta.dx / math.max(1.0, imageRect.width);
    final dy = stageDelta.dy / math.max(1.0, imageRect.height);
    final current = _displayQuad.points[index];
    final next = Offset(
      (current.dx + dx).clamp(0.0, 1.0),
      (current.dy + dy).clamp(0.0, 1.0),
    );
    setState(() {
      _displayQuad = _displayQuad.copyWithCorner(index, next);
      _loupeFocalStage = _toStage(next, imageRect);
    });
  }

  void _dragEdge(int edgeIdx, Offset stageDelta, Rect imageRect) {
    final i1 = edgeIdx;
    final i2 = (edgeIdx + 1) % 4;
    final pts = _displayQuad.points;
    final p1 = pts[i1];
    final p2 = pts[i2];

    var dx = stageDelta.dx / math.max(1.0, imageRect.width);
    var dy = stageDelta.dy / math.max(1.0, imageRect.height);

    final minX = math.min(p1.dx, p2.dx);
    final maxX = math.max(p1.dx, p2.dx);
    final minY = math.min(p1.dy, p2.dy);
    final maxY = math.max(p1.dy, p2.dy);

    dx = dx.clamp(-minX, 1.0 - maxX);
    dy = dy.clamp(-minY, 1.0 - maxY);

    final np1 = Offset(p1.dx + dx, p1.dy + dy);
    final np2 = Offset(p2.dx + dx, p2.dy + dy);
    setState(() {
      _displayQuad = _displayQuad
          .copyWithCorner(i1, np1)
          .copyWithCorner(i2, np2);
      _loupeFocalStage = _toStage(
        Offset((np1.dx + np2.dx) * 0.5, (np1.dy + np2.dy) * 0.5),
        imageRect,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final isConvex = _displayQuad.isConvex;
    final lineColor = isConvex ? colors.primary : colors.coral;

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    GlassCircleButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Adjust Corners',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          Text(
                            isConvex
                                ? 'Drag corners or edges to refine'
                                : 'Invalid shape — unfold crossing edges',
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: isConvex ? colors.textSecondary : colors.coral,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: GlassContainer(
                    elevated: true,
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final stageSize = constraints.biggest;
                        final imgRect = _fittedImageRect(stageSize);
                        final ptsStage = _displayQuad.points
                            .map((n) => _toStage(n, imgRect))
                            .toList(growable: false);

                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fromRect(
                              rect: imgRect,
                              child: RotatedBox(
                                quarterTurns: _rotation,
                                child: Image.file(
                                  File(widget.imagePath),
                                  fit: BoxFit.fill,
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: CropPolygonPainter(
                                    corners: ptsStage,
                                    lineColor: lineColor,
                                  ),
                                ),
                              ),
                            ),
                            for (var e = 0; e < 4; e++)
                              _buildEdgeHandle(e, ptsStage, imgRect, lineColor),
                            for (var i = 0; i < 4; i++)
                              CornerHandle(
                                center: ptsStage[i],
                                color: lineColor,
                                active: _activeCorner == i,
                                onPanStart: (_) => setState(() {
                                  _activeCorner = i;
                                  _loupeFocalStage = ptsStage[i];
                                }),
                                onPanUpdate: (d) =>
                                    _dragCorner(i, d.delta, imgRect),
                                onPanEnd: (_) => setState(() {
                                  _activeCorner = null;
                                  _loupeFocalStage = null;
                                }),
                              ),
                            if (_loupeFocalStage != null)
                              _buildLoupe(_loupeFocalStage!, stageSize, lineColor),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          GlassPillButton(
                            label: _detecting ? 'Detecting...' : 'Auto',
                            icon: Icons.auto_awesome_rounded,
                            onTap: _runAutoDetect,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          GlassPillButton(
                            label: 'Full',
                            icon: Icons.crop_free_rounded,
                            onTap: _setFullPage,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          GlassPillButton(
                            label: 'Rotate 90°',
                            icon: Icons.rotate_right_rounded,
                            onTap: _rotate90,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      width: double.infinity,
                      child: NavyPillButton(
                        label: widget.editMode ? 'Apply Crop' : 'Next',
                        icon: Icons.check_rounded,
                        onPressed: isConvex ? _onConfirm : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEdgeHandle(
    int edgeIdx,
    List<Offset> ptsStage,
    Rect imgRect,
    Color lineColor,
  ) {
    final a = ptsStage[edgeIdx];
    final b = ptsStage[(edgeIdx + 1) % 4];
    final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5);
    final angle = math.atan2(b.dy - a.dy, b.dx - a.dx);

    return EdgeMidpointHandle(
      center: mid,
      angleRadians: angle,
      color: lineColor,
      active: _activeEdge == edgeIdx,
      onPanStart: (_) => setState(() {
        _activeEdge = edgeIdx;
        _loupeFocalStage = mid;
      }),
      onPanUpdate: (d) => _dragEdge(edgeIdx, d.delta, imgRect),
      onPanEnd: (_) => setState(() {
        _activeEdge = null;
        _loupeFocalStage = null;
      }),
    );
  }

  Widget _buildLoupe(Offset focal, Size stageSize, Color accentColor) {
    const loupeSize = 116.0;
    const half = loupeSize * 0.5;
    final placeBelow = focal.dy < 160.0;
    final loupeTop = placeBelow
        ? math.min(stageSize.height - loupeSize, focal.dy + 36.0)
        : math.max(0.0, focal.dy - loupeSize - 24.0);
    final loupeLeft = (focal.dx - half)
        .clamp(0.0, math.max(0.0, stageSize.width - loupeSize))
        .toDouble();
    final loupeCenter = Offset(loupeLeft + half, loupeTop + half);
    final focalOffset = focal - loupeCenter;

    return Positioned(
      left: loupeLeft,
      top: loupeTop,
      width: loupeSize,
      height: loupeSize,
      child: IgnorePointer(
        child: RawMagnifier(
          size: const Size(loupeSize, loupeSize),
          magnificationScale: 2.0,
          focalPointOffset: focalOffset,
          decoration: MagnifierDecoration(
            shape: CircleBorder(
              side: BorderSide(color: accentColor, width: 2.5),
            ),
            shadows: const [
              BoxShadow(
                color: Color(0x45000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Center(
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: accentColor, width: 1.5),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
