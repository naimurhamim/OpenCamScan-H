import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../scanner/scanner_engine.dart';
import '../services/signature_service.dart';
import '../theme/app_tokens.dart';
import 'camera_screen.dart';
import 'crop_screen.dart';

/// Screen for drawing a smooth finger signature or scanning/extracting a signature from paper.
/// Pops with the saved transparent PNG file path (`String?`).
class SignaturePadScreen extends StatefulWidget {
  const SignaturePadScreen({
    super.key,
    this.signatureService,
  });

  final SignatureService? signatureService;

  @override
  State<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _SignaturePadScreenState extends State<SignaturePadScreen> {
  static const List<({String label, int value})> _inkColors = [
    (label: 'Black', value: 0xFF111827),
    (label: 'Blue', value: 0xFF1D4ED8),
    (label: 'Red', value: 0xFFDC2626),
  ];

  late final SignatureService _sigService;
  final ImagePicker _picker = ImagePicker();
  final List<_SignatureStroke> _strokes = [];
  _SignatureStroke? _activeStroke;

  int _selectedColorValue = 0xFF111827;
  double _strokeWidth = 3.8;
  Size _canvasSize = Size.zero;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _sigService = widget.signatureService ?? SignatureService();
  }

  void _onPanStart(DragStartDetails details) {
    if (_saving || _canvasSize.isEmpty) return;
    final pt = _clampToCanvas(details.localPosition);
    setState(() {
      _activeStroke = _SignatureStroke(
        points: [pt],
        color: Color(_selectedColorValue),
        width: _strokeWidth,
      );
      _strokes.add(_activeStroke!);
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_activeStroke == null || _canvasSize.isEmpty) return;
    final pt = _clampToCanvas(details.localPosition);
    final last = _activeStroke!.points.last;
    if ((pt - last).distanceSquared < 1.2) return;
    setState(() {
      _activeStroke!.points.add(pt);
    });
  }

  void _onPanEnd(DragEndDetails _) {
    _activeStroke = null;
  }

  Offset _clampToCanvas(Offset pos) {
    return Offset(
      pos.dx.clamp(0.0, _canvasSize.width),
      pos.dy.clamp(0.0, _canvasSize.height),
    );
  }

  void _undo() {
    if (_strokes.isEmpty || _saving) return;
    setState(() {
      _activeStroke = null;
      _strokes.removeLast();
    });
  }

  void _clear() {
    if (_strokes.isEmpty || _saving) return;
    setState(() {
      _activeStroke = null;
      _strokes.clear();
    });
  }

  Future<void> _saveDrawnSignature() async {
    if (_strokes.isEmpty || _saving || _canvasSize.isEmpty) return;
    setState(() => _saving = true);

    ui.Picture? picture;
    ui.Image? rendered;
    try {
      final bounds = _computeStrokesBounds(_strokes, _canvasSize);
      final targetW = (bounds.width * 3.0).clamp(240.0, 1200.0);
      final scale = targetW / math.max(1.0, bounds.width);
      final outW = math.max(1, (bounds.width * scale).round());
      final outH = math.max(1, (bounds.height * scale).round());

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(scale);
      canvas.translate(-bounds.left, -bounds.top);
      _paintStrokes(canvas, _strokes);

      picture = recorder.endRecording();
      rendered = await picture.toImage(outW, outH);
      final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode drawn signature');
      }

      final saved = await _sigService.saveSignaturePngBytes(
        byteData.buffer.asUint8List(),
      );
      if (!mounted) return;
      Navigator.of(context).pop<String>(saved.path);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save signature: $e')),
        );
      }
    } finally {
      rendered?.dispose();
      picture?.dispose();
    }
  }

  Future<void> _scanPaperSignature() async {
    if (_saving) return;
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded),
                title: const Text('Capture Signature with Camera'),
                onTap: () => Navigator.of(ctx).pop('camera'),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_rounded),
                title: const Text('Import Signature from Gallery'),
                onTap: () => Navigator.of(ctx).pop('gallery'),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !mounted) return;

    String? rawPath;
    if (source == 'camera') {
      rawPath = await Navigator.of(context).push<String>(
        MaterialPageRoute<String>(
          builder: (_) => const CameraScreen(
            retakeMode: true,
            guideLabel: 'Capture Signature on Paper',
          ),
        ),
      );
    } else {
      final picked = await _picker.pickImage(source: ImageSource.gallery);
      rawPath = picked?.path;
    }
    if (rawPath == null || !mounted) return;

    final crop = await Navigator.of(context).push<CropResult>(
      MaterialPageRoute<CropResult>(
        builder: (_) => CropScreen(
          imagePath: rawPath!,
          initialQuad: Quad.fullInset(0.18),
          editMode: true,
        ),
      ),
    );
    if (crop == null || !mounted) return;

    setState(() => _saving = true);
    String? tempWarpedPath;
    try {
      final engine = context.read<ScannerEngine>();
      final tmpDir = await getTemporaryDirectory();
      tempWarpedPath =
          '${tmpDir.path}${Platform.pathSeparator}sig_crop_${DateTime.now().microsecondsSinceEpoch}.jpg';

      await engine.process(
        rawPath,
        crop.sourceQuad,
        crop.rotation,
        FilterType.original,
        0.0,
        1.0,
        tempWarpedPath,
      );

      final saved = await _sigService.saveExtractedSignatureFromImage(
        tempWarpedPath,
        inkColorValue: _selectedColorValue,
      );
      if (!mounted) return;
      Navigator.of(context).pop<String>(saved.path);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not extract paper signature: $e')),
        );
      }
    } finally {
      if (tempWarpedPath != null) {
        try {
          final f = File(tempWarpedPath);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
      }
    }
  }

  static Rect _computeStrokesBounds(
    List<_SignatureStroke> strokes,
    Size canvasSize,
  ) {
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var maxPad = 8.0;

    for (final s in strokes) {
      maxPad = math.max(maxPad, s.width + 10.0);
      for (final p in s.points) {
        if (p.dx < minX) minX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy > maxY) maxY = p.dy;
      }
    }

    if (!minX.isFinite) {
      return Rect.fromLTWH(0, 0, canvasSize.width, canvasSize.height);
    }

    final left = math.max(0.0, minX - maxPad);
    final top = math.max(0.0, minY - maxPad);
    final right = math.min(canvasSize.width, maxX + maxPad);
    final bottom = math.min(canvasSize.height, maxY + maxPad);
    return Rect.fromLTRB(
      left,
      top,
      math.max(left + 16.0, right),
      math.max(top + 16.0, bottom),
    );
  }

  static void _paintStrokes(Canvas canvas, List<_SignatureStroke> strokes) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      if (stroke.points.length == 1) {
        canvas.drawCircle(
          stroke.points.first,
          stroke.width / 2.0,
          Paint()..color = stroke.color,
        );
        continue;
      }

      final path = Path()
        ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
      for (var i = 1; i < stroke.points.length - 1; i++) {
        final p0 = stroke.points[i];
        final p1 = stroke.points[i + 1];
        final mid = Offset((p0.dx + p1.dx) / 2.0, (p0.dy + p1.dy) / 2.0);
        path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
      }
      final tail = stroke.points.last;
      path.lineTo(tail.dx, tail.dy);

      canvas.drawPath(
        path,
        Paint()
          ..color = stroke.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke.width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Scaffold(
      backgroundColor: const Color(0xFF10131C),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.xs,
                AppSpacing.md,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  ),
                  const Expanded(
                    child: Text(
                      'New Signature',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        (_strokes.isEmpty || _saving) ? null : _saveDrawnSignature,
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: Colors.white,
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Save'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    boxShadow: const [
                      BoxShadow(color: Colors.black45, blurRadius: 18),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      _canvasSize = constraints.biggest;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: _onPanStart,
                        onPanUpdate: _onPanUpdate,
                        onPanEnd: _onPanEnd,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned(
                              left: 28,
                              right: 28,
                              bottom: constraints.maxHeight * 0.24,
                              child: IgnorePointer(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      height: 1.2,
                                      color: const Color(0xFFDCE3EE),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _strokes.isEmpty
                                          ? 'Sign smoothly here with your finger'
                                          : 'Signature line',
                                      style: const TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            CustomPaint(
                              painter: _SignaturePadPainter(
                                strokes: _strokes,
                                paintFn: _paintStrokes,
                              ),
                              size: constraints.biggest,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              decoration: const BoxDecoration(
                color: Color(0xFF171B26),
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      for (final ink in _inkColors) ...[
                        GestureDetector(
                          onTap: () =>
                              setState(() => _selectedColorValue = ink.value),
                          child: Semantics(
                            label: '${ink.label} ink',
                            selected: _selectedColorValue == ink.value,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Color(ink.value),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _selectedColorValue == ink.value
                                      ? Colors.white
                                      : Colors.white24,
                                  width: _selectedColorValue == ink.value ? 3 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      const SizedBox(width: 4),
                      Expanded(
                        child: Slider(
                          value: _strokeWidth,
                          min: 2.0,
                          max: 8.0,
                          divisions: 12,
                          activeColor: colors.primary,
                          inactiveColor: Colors.white24,
                          onChanged: (v) => setState(() => _strokeWidth = v),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Undo',
                        onPressed: _strokes.isEmpty ? null : _undo,
                        icon: Icon(
                          Icons.undo_rounded,
                          color: _strokes.isEmpty ? Colors.white24 : Colors.white,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Clear',
                        onPressed: _strokes.isEmpty ? null : _clear,
                        icon: Icon(
                          Icons.delete_sweep_outlined,
                          color: _strokes.isEmpty ? Colors.white24 : colors.coral,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : _scanPaperSignature,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white30),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: const Icon(Icons.document_scanner_outlined, size: 18),
                      label: const Text('Scan Paper Signature'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SignatureStroke {
  _SignatureStroke({
    required this.points,
    required this.color,
    required this.width,
  });

  final List<Offset> points;
  final Color color;
  final double width;
}

class _SignaturePadPainter extends CustomPainter {
  const _SignaturePadPainter({
    required this.strokes,
    required this.paintFn,
  });

  final List<_SignatureStroke> strokes;
  final void Function(Canvas, List<_SignatureStroke>) paintFn;

  @override
  void paint(Canvas canvas, Size size) {
    paintFn(canvas, strokes);
  }

  @override
  bool shouldRepaint(covariant _SignaturePadPainter oldDelegate) => true;
}
