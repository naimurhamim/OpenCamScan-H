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

/// Live camera capture screen with throttled edge detection, quad stabilization,
/// auto-capture, flash cycling, gallery import, and session tray.
class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.onImageCaptured,
    this.onDoneSession,
  });

  final Future<void> Function(String imagePath, Quad initialQuad)? onImageCaptured;
  final VoidCallback? onDoneSession;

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

  bool _initializing = true;
  bool _permissionDenied = false;
  String? _errorText;
  bool _capturing = false;
  bool _workerBusy = false;
  DateTime _lastDetectAt = DateTime.fromMillisecondsSinceEpoch(0);
  FlashMode _flashMode = FlashMode.off;
  Offset? _focusRingPos;
  Timer? _focusRingTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initCamera());
  }

  @override
  void dispose() {
    _focusRingTimer?.cancel();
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
      await _startStream(controller);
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

  Future<void> _handleTapToFocus(
    TapUpDetails details,
    Size stageSize,
    Size portraitSize,
  ) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _capturing) {
      return;
    }

    final fitted = applyBoxFit(BoxFit.cover, portraitSize, stageSize);
    final dest = fitted.destination;
    if (dest.width <= 0 || dest.height <= 0) return;

    final left = (stageSize.width - dest.width) * 0.5;
    final top = (stageSize.height - dest.height) * 0.5;
    final local = details.localPosition;
    final focusPoint = Offset(
      ((local.dx - left) / dest.width).clamp(0.0, 1.0).toDouble(),
      ((local.dy - top) / dest.height).clamp(0.0, 1.0).toDouble(),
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

  Future<void> _capturePhoto() async {
    final controller = _controller;
    if (_capturing || controller == null || !controller.value.isInitialized) {
      return;
    }

    final liveQuad = _tracker.current;
    setState(() => _capturing = true);
    final engine = context.read<ScannerEngine>();

    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      final file = await controller.takePicture();
      final refined = await _refineQuad(engine, file.path, liveQuad);
      if (!mounted) return;
      await _openCapturedImage(file.path, refined);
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
        if (active != null && active.value.isInitialized) {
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
      await _openCapturedImage(picked.path, detected ?? Quad.fullInset(0.05));
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
        final active = _controller;
        if (active != null && active.value.isInitialized) {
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

  Future<void> _openCapturedImage(String imagePath, Quad initialQuad) async {
    final handler = widget.onImageCaptured;
    if (handler != null) {
      await handler(imagePath, initialQuad);
    }
  }

  Size _portraitPreviewSize(CameraController controller) {
    final raw = controller.value.previewSize;
    if (raw == null) return const Size(3, 4);
    // Android CameraX reports landscape dimensions; swap for portrait viewport fit.
    return raw.width > raw.height
        ? Size(raw.height, raw.width)
        : raw;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final settings = context.watch<SettingsProvider>();
    final session = context.watch<ScanSessionProvider>();

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildCameraBody(colors),
          _buildTopBar(colors, settings),
          _buildBottomBar(colors, session),
          if (_capturing)
            Container(
              color: Colors.black45,
              child: const Center(
                child: CircularProgressIndicator(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCameraBody(AppColors colors) {
    if (_initializing) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_permissionDenied) {
      return GlassBackdrop(
        child: Center(
          child: Padding(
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
          ),
        ),
      );
    }
    if (_errorText != null || _controller == null || !_controller!.value.isInitialized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: GlassContainer(
            elevated: true,
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Text(
              _errorText ?? 'Camera unavailable',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final controller = _controller!;
    final portraitSize = _portraitPreviewSize(controller);

    return LayoutBuilder(
      builder: (context, constraints) {
        final stageSize = constraints.biggest;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => unawaited(
            _handleTapToFocus(details, stageSize, portraitSize),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: portraitSize.width,
                  height: portraitSize.height,
                  child: CameraPreview(controller),
                ),
              ),
              QuadOverlay(
                quad: _tracker.current,
                previewPortraitSize: portraitSize,
                stabilityProgress: _tracker.stabilityProgress,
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
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopBar(AppColors colors, SettingsProvider settings) {
    final flashIcon = switch (_flashMode) {
      FlashMode.auto => Icons.flash_auto_rounded,
      FlashMode.torch => Icons.flash_on_rounded,
      _ => Icons.flash_off_rounded,
    };

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Row(
            children: [
              GlassCircleButton(
                icon: Icons.close_rounded,
                tooltip: 'Close',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const Spacer(),
              GlassPillButton(
                label: settings.autoCapture ? 'Auto' : 'Manual',
                icon: settings.autoCapture
                    ? Icons.auto_awesome_rounded
                    : Icons.pan_tool_alt_rounded,
                selected: settings.autoCapture,
                onTap: () => unawaited(
                  settings.setAutoCapture(!settings.autoCapture),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              GlassCircleButton(
                icon: flashIcon,
                tooltip: 'Flash',
                onTap: _cycleFlash,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(AppColors colors, ScanSessionProvider session) {
    final staged = session.stagedThumbnails;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: GlassContainer(
            blur: 14,
            borderRadius: AppRadius.xl,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                GlassCircleButton(
                  icon: Icons.photo_library_rounded,
                  tooltip: 'Import from gallery',
                  onTap: _importFromGallery,
                ),
                _ShutterButton(
                  progress: _tracker.stabilityProgress,
                  primary: colors.primary,
                  sunny: colors.sunny,
                  onTap: _capturePhoto,
                ),
                if (staged.isEmpty)
                  const SizedBox(width: 46)
                else
                  GestureDetector(
                    onTap: widget.onDoneSession,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.navy,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              File(staged.last),
                              width: 28,
                              height: 34,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Done (${staged.length})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ],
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
                  progress > 0 ? (progress >= 0.9 ? sunny : primary) : Colors.white70,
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
