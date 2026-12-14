import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../models/scan_page.dart';
import '../providers/documents_provider.dart';
import '../services/page_compositor.dart';
import '../services/signature_service.dart';
import '../theme/app_tokens.dart';
import 'signature_pad_screen.dart';

/// Interactive page signature editor for placing, dragging, resizing, and rotating
/// a saved or newly drawn/scanned signature onto a document page.
class PageSignScreen extends StatefulWidget {
  const PageSignScreen({
    super.key,
    required this.document,
    required this.page,
    this.signatureService,
  });

  final ScanDocument document;
  final ScanPage page;
  final SignatureService? signatureService;

  @override
  State<PageSignScreen> createState() => _PageSignScreenState();
}

class _PageSignScreenState extends State<PageSignScreen> {
  late final SignatureService _sigService;

  List<File> _signatures = const [];
  String? _selectedSigPath;
  Size? _pageImageSize;
  double _sigAspectRatio = 2.5;

  double _normCenterX = 0.72;
  double _normCenterY = 0.80;
  double _normWidth = 0.30;
  double _angleDegrees = 0.0;
  bool _loading = true;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _sigService = widget.signatureService ?? SignatureService();
    unawaited(_loadInitialData());
  }

  Future<void> _loadInitialData() async {
    final sigsFuture = _sigService.listSignatures();
    final pageSizeFuture = _readImageDimensions(widget.page.processedPath);
    final results = await Future.wait([sigsFuture, pageSizeFuture]);
    if (!mounted) return;

    final sigs = results[0] as List<File>;
    final pageSize = results[1] as Size?;
    String? initialPath;
    double initialAspect = 2.5;
    if (sigs.isNotEmpty) {
      initialPath = sigs.first.path;
      final sigSize = await _readImageDimensions(initialPath);
      if (sigSize != null && sigSize.height > 0) {
        initialAspect = (sigSize.width / sigSize.height).clamp(0.3, 8.0);
      }
    }

    if (!mounted) return;
    setState(() {
      _signatures = sigs;
      _pageImageSize = pageSize;
      _selectedSigPath = initialPath;
      _sigAspectRatio = initialAspect;
      _loading = false;
    });
  }

  Future<Size?> _readImageDimensions(String path) async {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final bytes = await f.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        final img = frame.image;
        final size = Size(img.width.toDouble(), img.height.toDouble());
        img.dispose();
        return size;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Future<void> _selectSignature(String path) async {
    final sigSize = await _readImageDimensions(path);
    if (!mounted) return;
    setState(() {
      _selectedSigPath = path;
      if (sigSize != null && sigSize.height > 0) {
        _sigAspectRatio = (sigSize.width / sigSize.height).clamp(0.3, 8.0);
      }
    });
  }

  Future<void> _createNewSignature() async {
    final createdPath = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => SignaturePadScreen(signatureService: _sigService),
      ),
    );
    if (createdPath == null || !mounted) return;
    final sigs = await _sigService.listSignatures();
    final sigSize = await _readImageDimensions(createdPath);
    if (!mounted) return;
    setState(() {
      _signatures = sigs;
      _selectedSigPath = createdPath;
      if (sigSize != null && sigSize.height > 0) {
        _sigAspectRatio = (sigSize.width / sigSize.height).clamp(0.3, 8.0);
      }
    });
  }

  Future<void> _deleteSavedSignature(String path) async {
    final colors = context.appColors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Signature?'),
        content: const Text(
          'Permanently remove this saved signature from your device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    await _sigService.deleteSignature(path);
    final sigs = await _sigService.listSignatures();
    if (!mounted) return;
    setState(() {
      _signatures = sigs;
      if (_selectedSigPath == path) {
        _selectedSigPath = sigs.isNotEmpty ? sigs.first.path : null;
      }
    });
  }

  Future<void> _applySignature() async {
    final sigPath = _selectedSigPath;
    if (sigPath == null || _applying) return;

    setState(() => _applying = true);
    String? tempOutPath;
    try {
      final tmpDir = await getTemporaryDirectory();
      tempOutPath =
          '${tmpDir.path}${Platform.pathSeparator}signed_${DateTime.now().microsecondsSinceEpoch}.jpg';

      await PageCompositor.compositeSignatureOnPage(
        basePagePath: widget.page.processedPath,
        signaturePngPath: sigPath,
        normCenterX: _normCenterX,
        normCenterY: _normCenterY,
        normWidth: _normWidth,
        rotationRadians: _angleDegrees * math.pi / 180.0,
        outPath: tempOutPath,
      );

      if (!mounted) return;
      await context.read<DocumentsProvider>().replacePageProcessedImage(
            widget.document.id,
            widget.page.id,
            tempOutPath,
          );
      if (!mounted) return;
      Navigator.of(context).pop<bool>(true);
    } catch (e) {
      if (mounted) {
        setState(() => _applying = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to apply signature: $e')),
        );
      }
    } finally {
      if (tempOutPath != null) {
        try {
          final f = File(tempOutPath);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final hasSelection = _selectedSigPath != null;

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
                    onPressed: _applying ? null : () => Navigator.of(context).pop(),
                  ),
                  const Expanded(
                    child: Text(
                      'Sign Page',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        (hasSelection && !_applying) ? _applySignature : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: Colors.white,
                    ),
                    child: _applying
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Apply'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final stageSize = constraints.biggest;
                        final imgSize = _pageImageSize ?? const Size(3, 4);
                        final fitted =
                            applyBoxFit(BoxFit.contain, imgSize, stageSize);
                        final pageRect = Alignment.center.inscribe(
                          fitted.destination,
                          Offset.zero & stageSize,
                        );

                        final sigDisplayW =
                            (_normWidth * pageRect.width).clamp(36.0, pageRect.width * 0.85);
                        final sigDisplayH = sigDisplayW / _sigAspectRatio;
                        final centerInPage = Offset(
                          _normCenterX * pageRect.width,
                          _normCenterY * pageRect.height,
                        );

                        return Stack(
                          children: [
                            Positioned.fromRect(
                              rect: pageRect,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Positioned.fill(
                                    child: Image.file(
                                      File(widget.page.processedPath),
                                      key: ValueKey(
                                        '${widget.page.processedPath}-${widget.document.updatedAt.microsecondsSinceEpoch}',
                                      ),
                                      fit: BoxFit.fill,
                                      filterQuality: FilterQuality.medium,
                                    ),
                                  ),
                                  if (hasSelection)
                                    Positioned(
                                      left: centerInPage.dx - sigDisplayW / 2.0,
                                      top: centerInPage.dy - sigDisplayH / 2.0,
                                      width: sigDisplayW,
                                      height: sigDisplayH,
                                      child: Transform.rotate(
                                        angle: _angleDegrees * math.pi / 180.0,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onPanUpdate: (details) {
                                            setState(() {
                                              _normCenterX = (_normCenterX +
                                                      details.delta.dx /
                                                          math.max(1.0, pageRect.width))
                                                  .clamp(0.05, 0.95);
                                              _normCenterY = (_normCenterY +
                                                      details.delta.dy /
                                                          math.max(1.0, pageRect.height))
                                                  .clamp(0.05, 0.95);
                                            });
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              border: Border.all(
                                                color: colors.primary,
                                                width: 1.6,
                                              ),
                                              borderRadius: BorderRadius.circular(4),
                                              color: colors.primary.withValues(alpha: 0.06),
                                            ),
                                            child: Stack(
                                              clipBehavior: Clip.none,
                                              children: [
                                                Positioned.fill(
                                                  child: Image.file(
                                                    File(_selectedSigPath!),
                                                    fit: BoxFit.contain,
                                                    filterQuality: FilterQuality.medium,
                                                  ),
                                                ),
                                                Positioned(
                                                  top: -10,
                                                  right: -10,
                                                  child: GestureDetector(
                                                    onTap: () => setState(
                                                      () => _selectedSigPath = null,
                                                    ),
                                                    child: Container(
                                                      width: 22,
                                                      height: 22,
                                                      decoration: BoxDecoration(
                                                        color: colors.coral,
                                                        shape: BoxShape.circle,
                                                      ),
                                                      child: const Icon(
                                                        Icons.close_rounded,
                                                        size: 14,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                AppSpacing.md,
              ),
              decoration: const BoxDecoration(
                color: Color(0xFF171B26),
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasSelection) ...[
                    Row(
                      children: [
                        const Text(
                          'Size',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        Expanded(
                          child: Slider(
                            value: _normWidth,
                            min: 0.12,
                            max: 0.72,
                            activeColor: colors.primary,
                            inactiveColor: Colors.white24,
                            onChanged: (v) => setState(() => _normWidth = v),
                          ),
                        ),
                        const Text(
                          'Angle',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        Expanded(
                          child: Slider(
                            value: _angleDegrees,
                            min: -45.0,
                            max: 45.0,
                            activeColor: colors.sunny,
                            inactiveColor: Colors.white24,
                            onChanged: (v) => setState(() => _angleDegrees = v),
                          ),
                        ),
                      ],
                    ),
                  ],
                  SizedBox(
                    height: 62,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        InkWell(
                          onTap: _createNewSignature,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          child: Container(
                            width: 78,
                            margin: const EdgeInsets.only(right: AppSpacing.sm),
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(
                                color: colors.primary.withValues(alpha: 0.7),
                              ),
                            ),
                            child: const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.add_rounded, color: Colors.white, size: 22),
                                SizedBox(height: 2),
                                Text(
                                  'New',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        for (final sig in _signatures)
                          _SavedSigChip(
                            file: sig,
                            selected: _selectedSigPath == sig.path,
                            accentColor: colors.primary,
                            onTap: () => unawaited(_selectSignature(sig.path)),
                            onDelete: () => unawaited(_deleteSavedSignature(sig.path)),
                          ),
                      ],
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

class _SavedSigChip extends StatelessWidget {
  const _SavedSigChip({
    required this.file,
    required this.selected,
    required this.accentColor,
    required this.onTap,
    required this.onDelete,
  });

  final File file;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onDelete,
      child: Container(
        width: 92,
        margin: const EdgeInsets.only(right: AppSpacing.sm),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: selected ? accentColor : Colors.white24,
            width: selected ? 2.5 : 1,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              file,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
            ),
            Positioned(
              top: -4,
              right: -4,
              child: GestureDetector(
                onTap: onDelete,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 12,
                    color: Colors.white,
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
