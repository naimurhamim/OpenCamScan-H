import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../providers/scan_session_provider.dart';
import '../providers/settings_provider.dart';
import '../scanner/quad_tracker.dart';
import '../scanner/scanner_engine.dart';
import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';
import '../widgets/quad_overlay.dart';

/// Camera capture modes shown in the bottom studio switcher.
enum CameraScanMode { single, batch }

/// Uncropped 4:3 CamScanner-style camera screen with live edge detection,
/// Single & Batch modes, tap-to-focus, flash toggle, and quick import actions.
class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.initialMode = CameraScanMode.single,
    this.onImageCaptured,
    this.onDoneSession,
    this.onImportFiles,
    this.onOpenTools,
  });

  final CameraScanMode initialMode;
  final Future<void> Function(
    String imagePath,
    Quad initialQuad,
    CameraScanMode mode,
  )? onImageCaptured;
  final VoidCallback? onDoneSession;
  final VoidCallback? onImportFiles;
  final VoidCallback? onOpenTools;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  CameraController? _controller;
  final QuadTracker _tracker = QuadTracker(
    stableFraction: 0.022,
    stableRequiredFrames: 7,
  );
  final ImagePicker _picker = ImagePicker();

  late CameraScanMode _mode;
  bool _initializing = true;
  bool _permissionDenied = false;
  String? _errorText;
  bool _capturing = false;
  bool _workerBusy = false;
  bool _batchFlashVisible = false;
  DateTime _lastDetectAt = DateTime.fromMillisecondsSinceEpoch(0);
  FlashMode _flashMode = FlashMode.off;
  Offset? _focusRingPos;
  Timer? _focusRingTimer;
  Timer? _batchFlashTimer;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initCamera());
  }

  @override
  void dispose() {
    _focusRingTimer?.cancel();
    _batchFlashTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disposeController());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (controller != null && controller.value.isInitialized) {
        unawaited(_disposeController());
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null && !_permissionDenied) {
        unawaited(_initCamera());
      }
    }
  }

  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    await controller.dispose();
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _errorText = null;
      _permissionDenied = false;
    });

    final status = await Permission.camera.request();
    if (!mounted) return;
    if (!status.isGranted) {
      setState(() {
        _initializing = false;
        _permissionDenied = true;
      });
      return;
    }

    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() {
          _initializing = false;
          _errorText = 'No camera available on this device.';
        });
        return;
      }

      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      CameraController? controller;
      Object? lastError;
      for (final preset in const [
        ResolutionPreset.max,
        ResolutionPreset.ultraHigh,
        ResolutionPreset.veryHigh,
      ]) {
        final attempt = CameraController(
          back,
          preset,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420,
        );
        try {
          await attempt.initialize();
          controller = attempt;
          break;
        } catch (e) {
          lastError = e;
          await attempt.dispose();
        }
      }
      if (controller == null) {
        throw lastError ?? StateError('Camera initialization failed');
      }

      if (!mounted) {
        await controller.dispose();
        return;
      }

      await controller.setFlashMode(_flashMode);
      try {
        await controller.setFocusMode(FocusMode.auto);
      } catch (_) {}
      try {
        await controller.setExposureMode(ExposureMode.auto);
      } catch (_) {}

      if (!mounted) {
        await controller.dispose();
        return;
      }
      _controller = controller;
      _tracker.reset();
      if (context.read<SettingsProvider>().autoCapture) {
        await _startStream(controller);
      }
      if (mounted) setState(() => _initializing = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorText = 'Could not start camera: $e';
      });
    }
  }

  Future<void> _startStream(CameraController controller) async {
    if (controller.value.isStreamingImages) return;
    await controller.startImageStream(_onCameraFrame);
  }

  Future<void> _syncLiveStream(bool enabled) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      _tracker.reset();
      if (enabled) {
        if (!_capturing) {
          await _startStream(controller);
        }
      } else if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Camera stream toggle error: $e');
    }
  }

  void _onCameraFrame(CameraImage image) {
    if (!mounted || _capturing || _workerBusy) return;
    if (image.planes.isEmpty) return;

    final now = DateTime.now();
    if (now.difference(_lastDetectAt).inMilliseconds < 100) return;

    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final yPlane = image.planes[0];
    final sub = extractSubsampledYPlane(
      yPlane.bytes,
      image.width,
      image.height,
      yPlane.bytesPerRow,
      maxLongSide: 512,
    );
    if (sub.bytes.isEmpty || sub.width < 16 || sub.height < 16) return;

    _workerBusy = true;
    _lastDetectAt = now;

    final sensorOrientation = controller.description.sensorOrientation;
    final engine = context.read<ScannerEngine>();

    unawaited(
      engine.detectGray(sub.bytes, sub.width, sub.height).then((sensorQuad) {
        if (!mounted) return;
        final portraitQuad = sensorQuad == null
            ? null
            : mapSensorQuadToPortrait(sensorQuad, sensorOrientation);
        _tracker.update(portraitQuad);
        setState(() {});

        final autoCapture = context.read<SettingsProvider>().autoCapture;
        final checkNow = DateTime.now();
        if (autoCapture &&
            !_capturing &&
            _tracker.canAutoCapture(checkNow)) {
          _tracker.markAutoCaptured(checkNow);
          unawaited(_capturePhoto());
        }
      }).catchError((Object e) {
        debugPrint('Live quad detection error: $e');
      }).whenComplete(() {
        _workerBusy = false;
      }),
    );
  }

  Future<void> _handleTapToFocus(TapUpDetails details, Size stageSize) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _capturing) {
      return;
    }
    if (stageSize.width <= 0 || stageSize.height <= 0) return;

    final local = details.localPosition;
    final focusPoint = Offset(
      (local.dx / stageSize.width).clamp(0.0, 1.0).toDouble(),
      (local.dy / stageSize.height).clamp(0.0, 1.0).toDouble(),
    );

    _focusRingTimer?.cancel();
    setState(() => _focusRingPos = local);
    _focusRingTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focusRingPos = null);
    });

    try {
      await controller.setFocusMode(FocusMode.auto);
      await controller.setFocusPoint(focusPoint);
    } catch (_) {}
    try {
      await controller.setExposurePoint(focusPoint);
    } catch (_) {}
  }

  Future<void> _cycleFlash() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final next = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.torch,
      _ => FlashMode.off,
    };
    try {
      await controller.setFlashMode(next);
      if (mounted) setState(() => _flashMode = next);
    } catch (_) {}
  }

  void _triggerBatchShutterFlash() {
    _batchFlashTimer?.cancel();
    setState(() => _batchFlashVisible = true);
    _batchFlashTimer = Timer(const Duration(milliseconds: 140), () {
      if (mounted) setState(() => _batchFlashVisible = false);
    });
  }

  Future<void> _capturePhoto() async {
    final controller = _controller;
    if (_capturing || controller == null || !controller.value.isInitialized) {
      return;
    }

    final captureMode = _mode;
    final liveAutoDetect = context.read<SettingsProvider>().autoCapture;
    final liveQuad = liveAutoDetect ? _tracker.current : null;
    setState(() => _capturing = true);
    final engine = context.read<ScannerEngine>();

    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      final file = await controller.takePicture();
      if (captureMode == CameraScanMode.batch && mounted) {
        _triggerBatchShutterFlash();
      }
      final refined = await _refineQuad(engine, file.path, liveQuad);
      if (!mounted) return;
      await _openCapturedImage(file.path, refined, captureMode);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
        final active = _controller;
        if (active != null &&
            active.value.isInitialized &&
            context.read<SettingsProvider>().autoCapture) {
          _tracker.reset();
          unawaited(_startStream(active).catchError((_) {}));
        }
      }
    }
  }

  Future<void> _importFromGallery() async {
    if (_capturing) return;
    final controller = _controller;
    final engine = context.read<ScannerEngine>();
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;

    setState(() => _capturing = true);
    try {
      if (controller != null && controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      final detected = await engine.detectImageFile(picked.path);
      if (!mounted) return;
      await _openCapturedImage(
        picked.path,
        detected ?? Quad.fullInset(0.05),
        CameraScanMode.single,
      );
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
        final active = _controller;
        if (active != null &&
            active.value.isInitialized &&
            context.read<SettingsProvider>().autoCapture) {
          unawaited(_startStream(active).catchError((_) {}));
        }
      }
    }
  }

  Future<Quad> _refineQuad(
    ScannerEngine engine,
    String filePath,
    Quad? liveQuad,
  ) async {
    Quad? fileQuad;
    try {
      fileQuad = await engine.detectImageFile(filePath);
    } catch (e) {
      debugPrint('Capture quad refinement error: $e');
    }
    return fileQuad ?? liveQuad ?? Quad.fullInset(0.05);
  }

  Future<void> _openCapturedImage(
    String imagePath,
    Quad initialQuad,
    CameraScanMode mode,
  ) async {
    final handler = widget.onImageCaptured;
    if (handler != null) {
      await handler(imagePath, initialQuad, mode);
    }
  }

  Size _portraitPreviewSize(CameraController controller) {
    final raw = controller.value.previewSize;
    if (raw == null) return const Size(3, 4);
    // Android CameraX reports landscape dimensions; swap for portrait 3:4 fit.
    return raw.width > raw.height ? Size(raw.height, raw.width) : raw;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final settings = context.watch<SettingsProvider>();
    final session = context.watch<ScanSessionProvider>();

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(colors, settings),
            Expanded(
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: _buildViewfinder(
                  colors,
                  session,
                  liveAutoDetect: settings.autoCapture,
                ),
              ),
            ),
            _buildBottomDock(
              colors,
              session,
              liveAutoDetect: settings.autoCapture,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(AppColors colors, SettingsProvider settings) {
    final flashIcon = switch (_flashMode) {
      FlashMode.auto => Icons.flash_auto_rounded,
      FlashMode.torch => Icons.flash_on_rounded,
      _ => Icons.flash_off_rounded,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded, color: Colors.white),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Flash',
            icon: Icon(
              flashIcon,
              color: _flashMode == FlashMode.off ? Colors.white : colors.sunny,
            ),
            onPressed: _cycleFlash,
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: Colors.white70, width: 1.4),
            ),
            child: const Text(
              'HD',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            tooltip: 'Camera options',
            onSelected: (value) {
              if (value == 'toggle_auto') {
                final next = !settings.autoCapture;
                unawaited(settings.setAutoCapture(next));
                unawaited(_syncLiveStream(next));
                return;
              }
              for (final f in FilterType.values) {
                if (value == 'filter_${f.name}') {
                  unawaited(settings.setDefaultFilter(f));
                  return;
                }
              }
            },
            itemBuilder: (ctx) => [
              CheckedPopupMenuItem<String>(
                value: 'toggle_auto',
                checked: settings.autoCapture,
                child: const Text('Live auto-detect & capture'),
              ),
              const PopupMenuDivider(),
              for (final f in FilterType.values)
                CheckedPopupMenuItem<String>(
                  value: 'filter_${f.name}',
                  checked: settings.defaultFilter == f,
                  child: Text('Filter: ${f.label}'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildViewfinder(
    AppColors colors,
    ScanSessionProvider session, {
    required bool liveAutoDetect,
  }) {
    if (_initializing) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    if (_permissionDenied) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.videocam_off_rounded, size: 48, color: colors.coral),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Camera permission required',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Allow camera access in Settings to scan documents offline.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.lg),
              NavyPillButton(
                label: 'Open Settings',
                icon: Icons.settings_rounded,
                onPressed: () => unawaited(openAppSettings()),
              ),
            ],
          ),
        ),
      );
    }
    if (_errorText != null ||
        _controller == null ||
        !_controller!.value.isInitialized) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Text(
            _errorText ?? 'Camera unavailable',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final controller = _controller!;
    final portraitSize = _portraitPreviewSize(controller);
    final batchCount = session.pages.length;

    return CameraPreview(
      controller,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stageSize = constraints.biggest;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => unawaited(
              _handleTapToFocus(details, stageSize),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (liveAutoDetect)
                  QuadOverlay(
                    quad: _tracker.current,
                    previewPortraitSize: portraitSize,
                    previewFit: BoxFit.contain,
                    stabilityProgress: _tracker.stabilityProgress,
                  ),
                if (_mode == CameraScanMode.batch && batchCount > 0)
                  Positioned(
                    top: AppSpacing.md,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(
                            color: colors.primary.withValues(alpha: 0.7),
                          ),
                        ),
                        child: Text(
                          'Batch • $batchCount ${batchCount == 1 ? 'page' : 'pages'}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_focusRingPos != null)
                  Positioned(
                    left: _focusRingPos!.dx - 28,
                    top: _focusRingPos!.dy - 28,
                    child: IgnorePointer(
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(_focusRingPos),
                        tween: Tween(begin: 1.25, end: 1.0),
                        duration: const Duration(milliseconds: 220),
                        builder: (context, scale, child) => Transform.scale(
                          scale: scale,
                          child: child,
                        ),
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.sunny, width: 2.0),
                            color: colors.sunny.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                    ),
                  ),
                IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _batchFlashVisible ? 0.55 : 0.0,
                    duration: const Duration(milliseconds: 110),
                    child: Container(color: Colors.white),
                  ),
                ),
                if (_capturing)
                  Container(
                    color: Colors.black38,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.lg,
                          vertical: AppSpacing.md,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Text(
                              _mode == CameraScanMode.batch
                                  ? 'Capturing page...'
                                  : 'Analyzing edges...',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomDock(
    AppColors colors,
    ScanSessionProvider session, {
    required bool liveAutoDetect,
  }) {
    final staged = session.stagedThumbnails;
    final hasToolsAction = widget.onOpenTools != null;

    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ModeChip(
                label: 'Single',
                selected: _mode == CameraScanMode.single,
                accentColor: colors.primary,
                onTap: () => setState(() => _mode = CameraScanMode.single),
              ),
              const SizedBox(width: AppSpacing.xl),
              _ModeChip(
                label: 'Batch',
                selected: _mode == CameraScanMode.batch,
                accentColor: colors.primary,
                onTap: () => setState(() => _mode = CameraScanMode.batch),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: hasToolsAction
                      ? _DockActionButton(
                          icon: Icons.grid_view_rounded,
                          label: 'All Tools',
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenTools?.call();
                          },
                        )
                      : _DockActionButton(
                          icon: Icons.photo_library_rounded,
                          label: 'Import Images',
                          onTap: _importFromGallery,
                        ),
                ),
              ),
              _ShutterButton(
                progress: liveAutoDetect ? _tracker.stabilityProgress : 0.0,
                primary: colors.primary,
                sunny: colors.sunny,
                onTap: _capturePhoto,
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: staged.isNotEmpty
                      ? GestureDetector(
                          onTap: widget.onDoneSession,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(AppRadius.pill),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.file(
                                    File(staged.last),
                                    width: 26,
                                    height: 32,
                                    fit: BoxFit.cover,
                                    filterQuality: FilterQuality.medium,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Done (${staged.length})',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _DockActionButton(
                              icon: Icons.photo_library_outlined,
                              label: 'Import Images',
                              onTap: _importFromGallery,
                            ),
                            if (widget.onImportFiles != null) ...[
                              const SizedBox(width: AppSpacing.xs),
                              _DockActionButton(
                                icon: Icons.drive_folder_upload_outlined,
                                label: 'Import Files',
                                onTap: () {
                                  Navigator.of(context).pop();
                                  widget.onImportFiles?.call();
                                },
                              ),
                            ],
                          ],
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 24,
              height: 3,
              decoration: BoxDecoration(
                color: selected ? accentColor : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                color: selected ? accentColor : Colors.white70,
                fontSize: 14,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DockActionButton extends StatelessWidget {
  const _DockActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShutterButton extends StatelessWidget {
  const _ShutterButton({
    required this.progress,
    required this.primary,
    required this.sunny,
    required this.onTap,
  });

  final double progress;
  final Color primary;
  final Color sunny;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 72,
        height: 72,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 72,
              height: 72,
              child: CircularProgressIndicator(
                value: progress > 0 ? progress : 1.0,
                strokeWidth: 4,
                valueColor: AlwaysStoppedAnimation<Color>(
                  progress > 0 ? (progress >= 0.9 ? sunny : primary) : primary,
                ),
                backgroundColor: Colors.white24,
              ),
            ),
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: primary.withValues(alpha: 0.25),
                    blurRadius: 10,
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
