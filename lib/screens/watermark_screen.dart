import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../models/scan_page.dart';
import '../models/watermark_config.dart';
import '../providers/documents_provider.dart';
import '../services/page_compositor.dart';
import '../theme/app_tokens.dart';

/// Interactive user-defined watermark editor supporting single or tiled diagonal
/// watermarks with live WYSIWYG preview and apply-to-all-pages support.
class WatermarkScreen extends StatefulWidget {
  const WatermarkScreen({
    super.key,
    required this.document,
    this.initialPageIndex = 0,
  });

  final ScanDocument document;
  final int initialPageIndex;

  @override
  State<WatermarkScreen> createState() => _WatermarkScreenState();
}

class _WatermarkScreenState extends State<WatermarkScreen> {
  late final TextEditingController _textController;
  late int _pageIndex;
  WatermarkConfig _config = const WatermarkConfig();
  bool _applyToAll = true;
  Size? _pageImageSize;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: _config.text);
    final maxIdx =
        widget.document.pages.isEmpty ? 0 : widget.document.pages.length - 1;
    _pageIndex = widget.initialPageIndex.clamp(0, maxIdx);
    unawaited(_loadCurrentPageDimensions());
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  ScanPage? get _currentPage {
    if (widget.document.pages.isEmpty) return null;
    return widget.document.pages[_pageIndex];
  }

  Future<void> _loadCurrentPageDimensions() async {
    final page = _currentPage;
    if (page == null) return;
    try {
      final f = File(page.processedPath);
      if (!f.existsSync()) return;
      final bytes = await f.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        final img = frame.image;
        final size = Size(img.width.toDouble(), img.height.toDouble());
        img.dispose();
        if (mounted) setState(() => _pageImageSize = size);
      } finally {
        codec.dispose();
      }
    } catch (_) {}
  }

  void _changePage(int nextIdx) {
    if (nextIdx < 0 || nextIdx >= widget.document.pages.length) return;
    setState(() => _pageIndex = nextIdx);
    unawaited(_loadCurrentPageDimensions());
  }

  Future<void> _applyWatermark() async {
    final trimmed = _config.text.trim();
    if (trimmed.isEmpty || _applying || widget.document.pages.isEmpty) return;

    setState(() => _applying = true);
    final tempPaths = <String, String>{};
    try {
      final tmpDir = await getTemporaryDirectory();
      final ts = DateTime.now().microsecondsSinceEpoch;
      final targets = _applyToAll
          ? widget.document.pages
          : [_currentPage!];

      for (var i = 0; i < targets.length; i++) {
        final page = targets[i];
        final outPath =
            '${tmpDir.path}${Platform.pathSeparator}wm_${page.id}_${ts}_$i.jpg';
        await PageCompositor.compositeWatermarkOnPage(
          basePagePath: page.processedPath,
          config: _config.copyWith(text: trimmed),
          outPath: outPath,
        );
        tempPaths[page.id] = outPath;
      }

      if (!mounted) return;
      await context.read<DocumentsProvider>().replaceMultiplePageProcessedImages(
            widget.document.id,
            tempPaths,
          );
      if (!mounted) return;
      Navigator.of(context).pop<bool>(true);
    } catch (e) {
      if (mounted) {
        setState(() => _applying = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to apply watermark: $e')),
        );
      }
    } finally {
      for (final path in tempPaths.values) {
        try {
          final f = File(path);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final page = _currentPage;
    final pageCount = widget.document.pages.length;
    final canApply =
        _config.text.trim().isNotEmpty && page != null && !_applying;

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
                      'Add Watermark',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: canApply ? _applyWatermark : null,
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
              child: page == null
                  ? const Center(
                      child: Text(
                        'No pages in document',
                        style: TextStyle(color: Colors.white70),
                      ),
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

                        return Stack(
                          children: [
                            Positioned.fromRect(
                              rect: pageRect,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    File(page.processedPath),
                                    key: ValueKey(
                                      '${page.processedPath}-${widget.document.updatedAt.microsecondsSinceEpoch}',
                                    ),
                                    fit: BoxFit.fill,
                                    filterQuality: FilterQuality.medium,
                                    errorBuilder: (_, _, _) => Container(
                                      color: Colors.white12,
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.description_outlined,
                                        color: Colors.white38,
                                        size: 40,
                                      ),
                                    ),
                                  ),
                                  IgnorePointer(
                                    child: CustomPaint(
                                      painter: _WatermarkPreviewPainter(
                                        config: _config,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (pageCount > 1)
                              Positioned(
                                bottom: 10,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.72),
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.pill,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: const Icon(
                                            Icons.chevron_left_rounded,
                                            color: Colors.white,
                                          ),
                                          onPressed: _pageIndex > 0
                                              ? () => _changePage(_pageIndex - 1)
                                              : null,
                                        ),
                                        Text(
                                          '${_pageIndex + 1} / $pageCount',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: const Icon(
                                            Icons.chevron_right_rounded,
                                            color: Colors.white,
                                          ),
                                          onPressed: _pageIndex < pageCount - 1
                                              ? () => _changePage(_pageIndex + 1)
                                              : null,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
            Container(
              constraints: const BoxConstraints(maxHeight: 310),
              decoration: const BoxDecoration(
                color: Color(0xFF171B26),
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _textController,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Enter watermark text...',
                        hintStyle: const TextStyle(color: Colors.white38),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.08),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: const BorderSide(color: Colors.white24),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: const BorderSide(color: Colors.white24),
                        ),
                        suffixIcon: _textController.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white54,
                                  size: 18,
                                ),
                                onPressed: () {
                                  _textController.clear();
                                  setState(
                                    () => _config = _config.copyWith(text: ''),
                                  );
                                },
                              ),
                      ),
                      onChanged: (value) => setState(
                        () => _config = _config.copyWith(text: value),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Tiled'),
                          selected: _config.tiled,
                          selectedColor: colors.primary,
                          backgroundColor: Colors.white12,
                          side: BorderSide(
                            color: _config.tiled ? colors.primary : Colors.white24,
                          ),
                          labelStyle: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                          checkmarkColor: Colors.white,
                          onSelected: (_) => setState(
                            () => _config = _config.copyWith(tiled: true),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        ChoiceChip(
                          label: const Text('Single'),
                          selected: !_config.tiled,
                          selectedColor: colors.primary,
                          backgroundColor: Colors.white12,
                          side: BorderSide(
                            color:
                                !_config.tiled ? colors.primary : Colors.white24,
                          ),
                          labelStyle: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                          checkmarkColor: Colors.white,
                          onSelected: (_) => setState(
                            () => _config = _config.copyWith(tiled: false),
                          ),
                        ),
                        const Spacer(),
                        for (final hex in WatermarkConfig.presetColors) ...[
                          GestureDetector(
                            onTap: () => setState(
                              () => _config = _config.copyWith(colorValue: hex),
                            ),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              width: 26,
                              height: 26,
                              margin: const EdgeInsets.only(left: 8),
                              decoration: BoxDecoration(
                                color: Color(hex),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _config.colorValue == hex
                                      ? Colors.white
                                      : Colors.white30,
                                  width: _config.colorValue == hex ? 2.8 : 1,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _SliderControl(
                      label: 'Opacity',
                      valueLabel: '${(_config.opacity * 100).round()}%',
                      value: _config.opacity,
                      min: 0.08,
                      max: 0.65,
                      activeColor: colors.primary,
                      onChanged: (v) => setState(
                        () => _config = _config.copyWith(opacity: v),
                      ),
                    ),
                    _SliderControl(
                      label: 'Size',
                      valueLabel: '${_config.fontSize.round()}',
                      value: _config.fontSize,
                      min: 18.0,
                      max: 64.0,
                      activeColor: colors.primary,
                      onChanged: (v) => setState(
                        () => _config = _config.copyWith(fontSize: v),
                      ),
                    ),
                    _SliderControl(
                      label: 'Angle',
                      valueLabel: '${_config.angleDegrees.round()}°',
                      value: _config.angleDegrees,
                      min: -45.0,
                      max: 45.0,
                      activeColor: colors.sunny,
                      onChanged: (v) => setState(
                        () => _config = _config.copyWith(angleDegrees: v),
                      ),
                    ),
                    if (pageCount > 1)
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Apply to all pages',
                          style: TextStyle(color: Colors.white, fontSize: 13),
                        ),
                        value: _applyToAll,
                        onChanged: (v) => setState(() => _applyToAll = v),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderControl extends StatelessWidget {
  const _SliderControl({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.activeColor,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final Color activeColor;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            activeColor: activeColor,
            inactiveColor: Colors.white24,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            valueLabel,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _WatermarkPreviewPainter extends CustomPainter {
  const _WatermarkPreviewPainter({required this.config});

  final WatermarkConfig config;

  @override
  void paint(Canvas canvas, Size size) {
    paintWatermark(canvas, size, config);
  }

  @override
  bool shouldRepaint(covariant _WatermarkPreviewPainter oldDelegate) =>
      oldDelegate.config != config;
}
