import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../providers/scan_session_provider.dart';
import '../providers/settings_provider.dart';
import '../scanner/quad_tracker.dart';
import '../scanner/scanner_engine.dart';
import '../services/camera_fx_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';
import '../widgets/quad_overlay.dart';
import '../widgets/scan_line_overlay.dart';

/// Camera capture modes shown in the bottom studio switcher.
enum CameraScanMode { single, batch }

/// Uncropped 4:3 CamScanner-style camera screen with anti-shake capture,
/// shutter sound, fly-to-thumbnail batch dock, undo, and single-slot retake support.
class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.initialMode = CameraScanMode.single,
    this.onImageCaptured,
    this.onOpenReview,
    this.onDoneSession,
    this.onImportFiles,
    this.onOpenTools,
    this.retakeMode = false,
    this.retakePageNumber,
    this.guideLabel,
    this.idCardGuide = false,
  });

  final CameraScanMode initialMode;
  final Future<void> Function(
    String imagePath,
    Quad? initialQuad,
    CameraScanMode mode,
  )? onImageCaptured;
  final VoidCallback? onOpenReview;
  final VoidCallback? onDoneSession;
  final VoidCallback? onImportFiles;
  final VoidCallback? onOpenTools;
  final bool retakeMode;
  final int? retakePageNumber;
  final String? guideLabel;
  final bool idCardGuide;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin, RouteAware {
  CameraController? _controller;
  final QuadTracker _tracker = QuadTracker(
    stableFraction: 0.022,
    stableRequiredFrames: 7,
  );
  final ImagePicker _picker = ImagePicker();

  final GlobalKey _rootStackKey = GlobalKey();
  final GlobalKey _viewfinderKey = GlobalKey();
  final GlobalKey _thumbDockKey = GlobalKey();

  late CameraScanMode _mode;
  bool _initializing = true;
  bool _permissionDenied = false;
  String? _errorText;
  bool _capturing = false;
  bool _holdingSteady = false;
  bool _workerBusy = false;
  bool _shutterFlashVisible = false;
  bool _routeObserverSubscribed = false;
  bool _routeVisible = true;
  bool _allowingDiscardPop = false;

  DateTime _lastDetectAt = DateTime.fromMillisecondsSinceEpoch(0);
  FlashMode _flashMode = FlashMode.off;
  Offset? _focusRingPos;
  Timer? _focusRingTimer;
  Timer? _shutterFlashTimer;
  Timer? _steadyHintTimer;

  late final AnimationController _flyController;
  String? _flyingThumbPath;
  Rect? _flyFromRect;
  Rect? _flyToRect;

  @override
  void initState() {
    super.initState();
    _mode = widget.retakeMode ? CameraScanMode.single : widget.initialMode;
    _flyController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _flyingThumbPath = null);
        }
      });
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initCamera());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_routeObserverSubscribed) {
      final route = ModalRoute.of(context);
      if (route is ModalRoute<void>) {
        appRouteObserver.subscribe(this, route);
        _routeObserverSubscribed = true;
      }
    }
  }

  @override
  void dispose() {
    if (_routeObserverSubscribed) {
      appRouteObserver.unsubscribe(this);
      _routeObserverSubscribed = false;
    }
    _focusRingTimer?.cancel();
    _shutterFlashTimer?.cancel();
    _steadyHintTimer?.cancel();
    _flyController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disposeController());
    super.dispose();
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _steadyHintTimer?.cancel();
    _holdingSteady = false;
    unawaited(_disposeController());
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_routeVisible) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (_controller == null && !_permissionDenied) {
        unawaited(_initCamera());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (controller != null && controller.value.isInitialized) {
        unawaited(_disposeController());
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_routeVisible &&
          ModalRoute.of(context)?.isCurrent == true &&
          _controller == null &&
          !_permissionDenied) {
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
    if (!mounted || !_routeVisible) return;
    if (!status.isGranted) {
      setState(() {
        _initializing = false;
        _permissionDenied = true;
      });
      return;
    }

    try {
      final cameras = await availableCameras();
      if (!mounted || !_routeVisible) return;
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

      if (!mounted || !_routeVisible) {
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

      if (!mounted || !_routeVisible) {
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
    if (!mounted || _capturing || _workerBusy || !_routeVisible) return;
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
        if (!mounted || !_routeVisible) return;
        final portraitQuad = sensorQuad == null
            ? null
            : mapSensorQuadToPortrait(sensorQuad, sensorOrientation);
        _tracker.update(portraitQuad);
        setState(() {});

        final autoCapture = context.read<SettingsProvider>().autoCapture;
        final checkNow = DateTime.now();
        if (autoCapture &&
            !widget.retakeMode &&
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

  void _triggerShutterFlash() {
    _shutterFlashTimer?.cancel();
    setState(() => _shutterFlashVisible = true);
    _shutterFlashTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _shutterFlashVisible = false);
    });
  }

  Rect? _rectInRootStack(GlobalKey key) {
    final stackObj = _rootStackKey.currentContext?.findRenderObject();
    final targetObj = key.currentContext?.findRenderObject();
    if (stackObj is! RenderBox || targetObj is! RenderBox) return null;
    if (!stackObj.attached || !targetObj.attached) return null;
    final topLeft = targetObj.localToGlobal(Offset.zero, ancestor: stackObj);
    return topLeft & targetObj.size;
  }

  void _startFlyToThumbAnimation(String imagePath) {
    final stackObj = _rootStackKey.currentContext?.findRenderObject();
    if (stackObj is! RenderBox || !stackObj.attached) return;

    final stackSize = stackObj.size;
    final from = _rectInRootStack(_viewfinderKey) ??
        Rect.fromLTWH(0, 60, stackSize.width, stackSize.width * 4 / 3);
    final to = _rectInRootStack(_thumbDockKey) ??
        Rect.fromLTWH(stackSize.width - 78, stackSize.height - 78, 44, 54);

    setState(() {
      _flyingThumbPath = imagePath;
      _flyFromRect = from;
      _flyToRect = to;
    });
    _flyController.forward(from: 0.0);
  }

  Future<void> _capturePhoto() async {
    final controller = _controller;
    if (_capturing || controller == null || !controller.value.isInitialized) {
      return;
    }

    final settings = context.read<SettingsProvider>();
    final captureMode =
        widget.retakeMode ? CameraScanMode.single : _mode;
    final liveQuad = settings.autoCapture ? _tracker.current : null;
    final shouldUseAntiShake = settings.antiShake;
    final shouldPlaySound = settings.shutterSound;

    setState(() {
      _capturing = true;
      _holdingSteady = false;
    });

    try {
      if (shouldUseAntiShake) {
        _steadyHintTimer?.cancel();
        _steadyHintTimer = Timer(const Duration(milliseconds: 160), () {
          if (mounted && _capturing) {
            setState(() => _holdingSteady = true);
          }
        });
        await CameraFxService.waitUntilSteady();
        _steadyHintTimer?.cancel();
        if (mounted) {
          setState(() => _holdingSteady = false);
        }
        if (!mounted ||
            !_routeVisible ||
            _controller == null ||
            !_controller!.value.isInitialized) {
          return;
        }
      }

      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      final file = await controller.takePicture();

      if (shouldPlaySound) {
        unawaited(CameraFxService.playShutterSound());
      } else {
        unawaited(CameraFxService.playCaptureHaptic());
      }

      if (!mounted) return;
      _triggerShutterFlash();

      if (widget.retakeMode) {
        Navigator.of(context).pop<String>(file.path);
        return;
      }

      if (captureMode == CameraScanMode.batch) {
        _startFlyToThumbAnimation(file.path);
      }

      await _openCapturedImage(file.path, liveQuad, captureMode);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
      }
    } finally {
      _steadyHintTimer?.cancel();
      if (mounted) {
        setState(() {
          _capturing = false;
          _holdingSteady = false;
        });
        final active = _controller;
        if (_routeVisible &&
            active != null &&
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

    if (widget.retakeMode) {
      final picked = await _picker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      Navigator.of(context).pop<String>(picked.path);
      return;
    }

    final pickedList = await _picker.pickMultiImage();
    if (pickedList.isEmpty || !mounted) return;

    setState(() => _capturing = true);
    try {
      if (controller != null && controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      if (!mounted) return;
      if (pickedList.length == 1) {
        await _openCapturedImage(
          pickedList.first.path,
          null,
          CameraScanMode.single,
        );
      } else {
        for (final file in pickedList) {
          await _openCapturedImage(
            file.path,
            null,
            CameraScanMode.batch,
          );
        }
        if (mounted) {
          widget.onOpenReview?.call();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
        final active = _controller;
        if (_routeVisible &&
            active != null &&
            active.value.isInitialized &&
            context.read<SettingsProvider>().autoCapture) {
          unawaited(_startStream(active).catchError((_) {}));
        }
      }
    }
  }

  Future<void> _openCapturedImage(
    String imagePath,
    Quad? initialQuad,
    CameraScanMode mode,
  ) async {
    final handler = widget.onImageCaptured;
    if (handler != null) {
      await handler(imagePath, initialQuad, mode);
    }
  }

  void _undoLastBatchPage(ScanSessionProvider session) {
    final removed = session.removeLastPage();
    if (removed == null) return;
    unawaited(HapticFeedback.selectionClick());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Removed last page (${session.pages.length} remaining)',
          ),
          duration: const Duration(milliseconds: 1100),
        ),
      );
  }

  Future<void> _confirmCloseSession() async {
    final session = context.read<ScanSessionProvider>();
    if (widget.retakeMode || session.pages.isEmpty) {
      _allowingDiscardPop = true;
      Navigator.of(context).pop();
      return;
    }

    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard Scans?'),
        content: Text(
          'Discard ${session.pages.length} scanned ${session.pages.length == 1 ? 'page' : 'pages'} without saving?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Scanning'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      session.clear();
      _allowingDiscardPop = true;
      Navigator.of(context).pop();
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
    final shouldConfirmPop =
        !widget.retakeMode && session.pages.isNotEmpty && !_allowingDiscardPop;

    return PopScope(
      canPop: !shouldConfirmPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_confirmCloseSession());
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            key: _rootStackKey,
            children: [
              Column(
                children: [
                  _buildTopBar(colors, settings),
                  Expanded(
                    child: Container(
                      color: Colors.black,
                      alignment: Alignment.center,
                      child: Container(
                        key: _viewfinderKey,
                        child: _buildViewfinder(
                          colors,
                          session,
                          liveAutoDetect: settings.autoCapture,
                        ),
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
              if (_flyingThumbPath != null &&
                  _flyFromRect != null &&
                  _flyToRect != null)
                _buildFlyingThumbOverlay(colors.primary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFlyingThumbOverlay(Color accentColor) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _flyController,
        builder: (context, _) {
          final t = Curves.easeInOutCubic.transform(_flyController.value);
          final rect = Rect.lerp(_flyFromRect, _flyToRect, t)!;
          final radius = uiRadiusLerp(0.0, 8.0, t);
          final opacity = (1.0 - (t * 0.25)).clamp(0.0, 1.0);
          return Positioned(
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
            child: Opacity(
              opacity: opacity,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: accentColor, width: 1.5),
                  boxShadow: const [
                    BoxShadow(color: Colors.black54, blurRadius: 12),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.file(
                  File(_flyingThumbPath!),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Container(color: Colors.white24),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  double uiRadiusLerp(double a, double b, double t) => a + (b - a) * t;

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
            onPressed: () => unawaited(_confirmCloseSession()),
          ),
          if (widget.retakeMode) ...[
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(AppRadius.pill),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.6),
                ),
              ),
              child: Text(
                widget.guideLabel ?? 'Retake Page ${widget.retakePageNumber ?? 1}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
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
          if (!widget.retakeMode)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
              tooltip: 'Camera options',
              onSelected: (value) {
                if (value == 'toggle_sound') {
                  unawaited(settings.setShutterSound(!settings.shutterSound));
                  return;
                }
                if (value == 'toggle_antishake') {
                  unawaited(settings.setAntiShake(!settings.antiShake));
                  return;
                }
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
                  value: 'toggle_sound',
                  checked: settings.shutterSound,
                  child: const Text('Shutter sound'),
                ),
                CheckedPopupMenuItem<String>(
                  value: 'toggle_antishake',
                  checked: settings.antiShake,
                  child: const Text('Anti-shake capture'),
                ),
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
                if (liveAutoDetect && !widget.retakeMode)
                  QuadOverlay(
                    quad: _tracker.current,
                    previewPortraitSize: portraitSize,
                    previewFit: BoxFit.contain,
                    stabilityProgress: _tracker.stabilityProgress,
                  ),
                if (widget.idCardGuide)
                  IgnorePointer(
                    child: _IdCardGuideOverlay(accentColor: colors.primary),
                  ),
                if (_holdingSteady)
                  Positioned(
                    top: AppSpacing.md,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(
                            color: colors.sunny.withValues(alpha: 0.75),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.vibration_rounded,
                              size: 14,
                              color: colors.sunny,
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Hold steady...',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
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
                    opacity: _shutterFlashVisible ? 0.52 : 0.0,
                    duration: const Duration(milliseconds: 100),
                    child: Container(color: Colors.white),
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
    final pages = session.pages;
    final hasToolsAction = widget.onOpenTools != null;
    final hasPages = !widget.retakeMode && pages.isNotEmpty;
    final reviewCallback = widget.onOpenReview ?? widget.onDoneSession;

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
          if (!widget.retakeMode) ...[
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
          ] else
            const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: widget.retakeMode
                      ? _DockActionButton(
                          icon: Icons.photo_library_outlined,
                          label: 'Gallery',
                          onTap: _importFromGallery,
                        )
                      : hasPages
                          ? Tooltip(
                              message: 'Undo last page',
                              child: IconButton(
                                icon: const Icon(
                                  Icons.undo_rounded,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                onPressed: () => _undoLastBatchPage(session),
                              ),
                            )
                          : hasToolsAction
                              ? _DockActionButton(
                                  icon: Icons.grid_view_rounded,
                                  label: 'All Tools',
                                  onTap: () {
                                    Navigator.of(context).pop();
                                    widget.onOpenTools?.call();
                                  },
                                )
                              : _DockActionButton(
                                  icon: Icons.photo_library_outlined,
                                  label: 'Import Images',
                                  onTap: _importFromGallery,
                                ),
                ),
              ),
              _ShutterButton(
                progress: liveAutoDetect && !widget.retakeMode
                    ? _tracker.stabilityProgress
                    : 0.0,
                busy: _holdingSteady,
                primary: colors.primary,
                sunny: colors.sunny,
                onTap: _capturePhoto,
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: widget.retakeMode
                      ? const SizedBox(width: 48)
                      : hasPages
                          ? _BatchThumbnailDock(
                              key: _thumbDockKey,
                              pages: pages,
                              isProcessing: session.hasProcessingPages,
                              accentColor: colors.primary,
                              badgeColor: colors.coral,
                              onTap: reviewCallback,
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

class _BatchThumbnailDock extends StatelessWidget {
  const _BatchThumbnailDock({
    super.key,
    required this.pages,
    required this.isProcessing,
    required this.accentColor,
    required this.badgeColor,
    required this.onTap,
  });

  final List<StagedScanPage> pages;
  final bool isProcessing;
  final Color accentColor;
  final Color badgeColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final latest = pages.last;
    final count = pages.length;

    return Semantics(
      button: true,
      label: 'Review $count captured pages',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 56,
                height: 60,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    if (count > 1)
                      Transform.rotate(
                        angle: -0.09 * math.pi / 2,
                        child: Container(
                          width: 42,
                          height: 50,
                          decoration: BoxDecoration(
                            color: const Color(0xFF2B3042),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: Colors.white38,
                              width: 1.2,
                            ),
                          ),
                        ),
                      ),
                    Container(
                      width: 44,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white, width: 1.5),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black54,
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.file(
                            File(latest.displayThumbPath),
                            key: ValueKey('${latest.id}-${latest.version}'),
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, _, _) => Container(
                              color: const Color(0xFF1F2435),
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.description_outlined,
                                color: Colors.white54,
                                size: 20,
                              ),
                            ),
                          ),
                          if (isProcessing)
                            ScanLineOverlay(
                              compact: true,
                              accentColor: accentColor,
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: -2,
                      right: -2,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 20,
                          minHeight: 20,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: badgeColor,
                          shape: count < 10 ? BoxShape.circle : BoxShape.rectangle,
                          borderRadius:
                              count < 10 ? null : BorderRadius.circular(10),
                          border: Border.all(color: Colors.black, width: 1.2),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '$count',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white,
                size: 24,
              ),
            ],
          ),
        ),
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
    required this.busy,
    required this.primary,
    required this.sunny,
    required this.onTap,
  });

  final double progress;
  final bool busy;
  final Color primary;
  final Color sunny;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ringColor =
        busy ? sunny : (progress >= 0.9 ? sunny : primary);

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
                value: busy ? null : (progress > 0 ? progress : 1.0),
                strokeWidth: 4,
                valueColor: AlwaysStoppedAnimation<Color>(ringColor),
                backgroundColor: Colors.white24,
              ),
            ),
            AnimatedScale(
              scale: busy ? 0.92 : 1.0,
              duration: const Duration(milliseconds: 120),
              child: Container(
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
            ),
          ],
        ),
      ),
    );
  }
}

class _IdCardGuideOverlay extends StatelessWidget {
  const _IdCardGuideOverlay({required this.accentColor});

  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final cardW = size.width * 0.86;
        final cardH = (cardW / 1.586).clamp(80.0, size.height * 0.72);
        final cardRect = Rect.fromCenter(
          center: Offset(size.width / 2, size.height * 0.47),
          width: cardW,
          height: cardH,
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _IdCardGuidePainter(
                cardRect: cardRect,
                accentColor: accentColor,
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              top: cardRect.bottom + 14,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: const Text(
                    'Align ID card inside the frame',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _IdCardGuidePainter extends CustomPainter {
  const _IdCardGuidePainter({
    required this.cardRect,
    required this.accentColor,
  });

  final Rect cardRect;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final hole = Path()
      ..addRRect(RRect.fromRectAndRadius(cardRect, const Radius.circular(14)));
    final scrim = Path.combine(PathOperation.difference, full, hole);
    canvas.drawPath(
      scrim,
      Paint()..color = Colors.black.withValues(alpha: 0.48),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(cardRect, const Radius.circular(14)),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    const len = 24.0;
    final bracketPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    final l = cardRect.left;
    final r = cardRect.right;
    final t = cardRect.top;
    final b = cardRect.bottom;

    // Top-left
    canvas.drawLine(Offset(l, t + len), Offset(l, t + 10), bracketPaint);
    canvas.drawLine(Offset(l + 10, t), Offset(l + len, t), bracketPaint);
    // Top-right
    canvas.drawLine(Offset(r - len, t), Offset(r - 10, t), bracketPaint);
    canvas.drawLine(Offset(r, t + 10), Offset(r, t + len), bracketPaint);
    // Bottom-left
    canvas.drawLine(Offset(l, b - len), Offset(l, b - 10), bracketPaint);
    canvas.drawLine(Offset(l + 10, b), Offset(l + len, b), bracketPaint);
    // Bottom-right
    canvas.drawLine(Offset(r - len, b), Offset(r - 10, b), bracketPaint);
    canvas.drawLine(Offset(r, b - len), Offset(r, b - 10), bracketPaint);
  }

  @override
  bool shouldRepaint(covariant _IdCardGuidePainter oldDelegate) =>
      oldDelegate.cardRect != cardRect || oldDelegate.accentColor != accentColor;
}
