import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../providers/settings_provider.dart';
import '../scanner/scanner_engine.dart';
import '../theme/app_tokens.dart';
import '../widgets/filter_selector.dart';
import '../widgets/glass_surface.dart';

/// Returned by [FilterScreen] when the user finishes adjusting a page.
class FilterActionResult {
  const FilterActionResult({
    required this.sourcePath,
    required this.processedTempPath,
    required this.quad,
    required this.filter,
    required this.rotation,
    required this.brightness,
    required this.contrast,
    required this.addMore,
  });

  final String sourcePath;
  final String processedTempPath;
  final Quad quad;
  final FilterType filter;
  final int rotation;
  final double brightness;
  final double contrast;
  final bool addMore;
}

/// Filter, brightness, and contrast adjustment screen powered by OpenCV.
class FilterScreen extends StatefulWidget {
  const FilterScreen({
    super.key,
    required this.imagePath,
    required this.quad,
    this.rotation = 0,
    this.initialFilter,
    this.initialBrightness = 0.0,
    this.initialContrast = 1.0,
    this.editMode = false,
  });

  final String imagePath;
  final Quad quad;
  final int rotation;
  final FilterType? initialFilter;
  final double initialBrightness;
  final double initialContrast;
  final bool editMode;

  @override
  State<FilterScreen> createState() => _FilterScreenState();
}

class _FilterScreenState extends State<FilterScreen> {
  late FilterType _filter;
  late int _rotation;
  late double _brightness;
  late double _contrast;

  String? _previewPath;
  int _renderSeq = 0;
  bool _processing = true;
  Timer? _debounce;
  String? _sessionPreviewFile;

  @override
  void initState() {
    super.initState();
    final defaultFilter = context.read<SettingsProvider>().defaultFilter;
    _filter = widget.initialFilter ?? defaultFilter;
    _rotation = ((widget.rotation % 4) + 4) % 4;
    _brightness = widget.initialBrightness;
    _contrast = widget.initialContrast;
    unawaited(_processNow());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _scheduleProcess() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_processNow());
    });
  }

  Future<void> _processNow() async {
    final seq = ++_renderSeq;
    if (mounted) setState(() => _processing = true);

    try {
      final engine = context.read<ScannerEngine>();
      var autoFlatten = true;
      try {
        autoFlatten = context.read<SettingsProvider>().autoFlatten;
      } on ProviderNotFoundException {
        autoFlatten = true;
      }
      if (_sessionPreviewFile == null) {
        final tmpDir = await getTemporaryDirectory();
        _sessionPreviewFile =
            '${tmpDir.path}${Platform.pathSeparator}preview_${const Uuid().v4()}.jpg';
      }
      final outPath = _sessionPreviewFile!;
      await engine.process(
        widget.imagePath,
        widget.quad,
        _rotation,
        _filter,
        _brightness,
        _contrast,
        outPath,
        autoFlatten: autoFlatten,
      );
      await FileImage(File(outPath)).evict();
      if (!mounted || seq != _renderSeq) return;
      setState(() {
        _previewPath = outPath;
        _processing = false;
      });
    } catch (e) {
      if (!mounted || seq != _renderSeq) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to process page: $e')),
      );
    }
  }

  Future<void> _finish({required bool addMore}) async {
    if (_processing || _previewPath == null) {
      await _processNow();
    }
    if (!mounted || _previewPath == null) return;
    Navigator.of(context).pop(
      FilterActionResult(
        sourcePath: widget.imagePath,
        processedTempPath: _previewPath!,
        quad: widget.quad,
        filter: _filter,
        rotation: _rotation,
        brightness: _brightness,
        contrast: _contrast,
        addMore: addMore,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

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
                      child: Text(
                        'Enhance & Filter',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    GlassCircleButton(
                      icon: Icons.rotate_right_rounded,
                      tooltip: 'Rotate 90°',
                      onTap: () {
                        setState(() => _rotation = (_rotation + 1) % 4);
                        unawaited(_processNow());
                      },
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
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_previewPath != null)
                          InteractiveViewer(
                            minScale: 1.0,
                            maxScale: 4.0,
                            child: Image.file(
                              File(_previewPath!),
                              key: ValueKey('$_renderSeq-${_previewPath!}'),
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                            ),
                          )
                        else
                          const Center(child: CircularProgressIndicator()),
                        if (_processing)
                          Align(
                            alignment: Alignment.topRight,
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.sm),
                              child: GlassContainer(
                                borderRadius: AppRadius.pill,
                                padding: const EdgeInsets.all(AppSpacing.sm),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: colors.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              FilterSelector(
                selected: _filter,
                onChanged: (next) {
                  setState(() => _filter = next);
                  unawaited(_processNow());
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: GlassContainer(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.brightness_6_rounded,
                            size: 18,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          SizedBox(
                            width: 66,
                            child: Text(
                              'Bright',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: _brightness,
                              min: -0.5,
                              max: 0.5,
                              onChanged: (v) {
                                setState(() => _brightness = v);
                                _scheduleProcess();
                              },
                            ),
                          ),
                          if (_brightness != 0.0 || _contrast != 1.0)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _brightness = 0.0;
                                  _contrast = 1.0;
                                });
                                unawaited(_processNow());
                              },
                              child: const Text('Reset'),
                            ),
                        ],
                      ),
                      Row(
                        children: [
                          Icon(
                            Icons.tonality_rounded,
                            size: 18,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          SizedBox(
                            width: 66,
                            child: Text(
                              'Contrast',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: _contrast,
                              min: 0.6,
                              max: 1.8,
                              onChanged: (v) {
                                setState(() => _contrast = v);
                                _scheduleProcess();
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: widget.editMode
                    ? SizedBox(
                        width: double.infinity,
                        child: NavyPillButton(
                          label: 'Save Changes',
                          icon: Icons.check_rounded,
                          onPressed: () => unawaited(_finish(addMore: false)),
                        ),
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => unawaited(_finish(addMore: true)),
                              icon: const Icon(Icons.add_a_photo_rounded, size: 18),
                              label: const Text('Add Page'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: NavyPillButton(
                              label: 'Save',
                              icon: Icons.check_rounded,
                              onPressed: () => unawaited(_finish(addMore: false)),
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
}
