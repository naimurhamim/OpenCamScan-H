import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/filter_type.dart';
import 'detector.dart';
import 'enhancer.dart';
import 'geometry.dart';
import 'ml_corner_detector.dart';
import 'ml_dewarper.dart';
import 'ml_orientation_detector.dart';
import 'warper.dart';

/// Long-lived worker isolate running all OpenCV operations off the UI thread.
class ScannerIsolate {
  ScannerIsolate({
    Future<Uint8List?> Function()? modelBytesLoader,
    Future<Uint8List?> Function()? dewarpModelBytesLoader,
    Future<Uint8List?> Function()? oriModelBytesLoader,
  })  : _modelBytesLoader = modelBytesLoader,
        _dewarpModelBytesLoader = dewarpModelBytesLoader,
        _oriModelBytesLoader = oriModelBytesLoader;

  final Future<Uint8List?> Function()? _modelBytesLoader;
  final Future<Uint8List?> Function()? _dewarpModelBytesLoader;
  final Future<Uint8List?> Function()? _oriModelBytesLoader;
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  Isolate? _isolate;
  Future<void>? _starting;
  Future<void>? _dewarpLoadFuture;
  Future<void>? _oriLoadFuture;
  int _nextId = 1;
  final Map<int, Completer<Object?>> _pending = {};
  bool _disposed = false;

  Future<void> _ensureStarted() async {
    if (_disposed) {
      throw StateError('ScannerIsolate has been disposed');
    }
    if (_workerPort != null) return;
    if (_starting != null) return _starting;

    final startCompleter = Completer<void>();
    _starting = startCompleter.future;

    try {
      final rx = ReceivePort();
      _receivePort = rx;
      final readyCompleter = Completer<SendPort>();

      rx.listen((message) {
        if (message is SendPort) {
          if (!readyCompleter.isCompleted) readyCompleter.complete(message);
          return;
        }
        if (message is Map<String, Object?>) {
          final id = message['id'] as int;
          final completer = _pending.remove(id);
          if (completer == null) return;
          final err = message['error'] as String?;
          if (err != null) {
            completer.completeError(StateError(err));
          } else {
            completer.complete(message['result']);
          }
        }
      });

      _isolate = await Isolate.spawn(_workerMain, rx.sendPort);
      final port = await readyCompleter.future;
      if (_disposed) {
        port.send({'op': 'shutdown'});
        throw StateError('ScannerIsolate disposed during startup');
      }

      Uint8List? modelBytes;
      try {
        modelBytes = await (_modelBytesLoader?.call() ??
            _defaultLoadAssetBytes(MlCornerDetector.assetPath));
      } catch (e) {
        debugPrint('ML corner model load skipped: $e');
      }

      if (_disposed) {
        port.send({'op': 'shutdown'});
        throw StateError('ScannerIsolate disposed during startup');
      }

      if (modelBytes != null && modelBytes.isNotEmpty) {
        try {
          await _sendToPort<void>(port, {
            'op': 'initModel',
            'bytes': TransferableTypedData.fromList([modelBytes]),
          });
        } catch (e) {
          debugPrint('ML corner model init skipped: $e');
        }
      }

      _workerPort = port;
      startCompleter.complete();
    } catch (e, st) {
      _starting = null;
      if (!startCompleter.isCompleted) {
        startCompleter.completeError(e, st);
      }
      rethrow;
    }
  }

  static Future<Uint8List?> _defaultLoadAssetBytes(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      return data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
    } catch (_) {
      try {
        final file = File(assetPath);
        if (file.existsSync()) {
          return file.readAsBytes();
        }
      } catch (_) {}
      return null;
    }
  }

  Future<void> _ensureOptionalModelLoaded({
    required String assetPath,
    required Future<Uint8List?> Function()? loader,
    required String initOp,
    required String label,
  }) async {
    await _ensureStarted();
    final port = _workerPort;
    if (_disposed || port == null) return;

    Uint8List? bytes;
    try {
      bytes = await (loader?.call() ?? _defaultLoadAssetBytes(assetPath));
    } catch (e) {
      debugPrint('$label load skipped: $e');
    }
    if (_disposed || bytes == null || bytes.isEmpty) return;

    try {
      await _sendToPort<void>(port, {
        'op': initOp,
        'bytes': TransferableTypedData.fromList([bytes]),
      });
    } catch (e) {
      debugPrint('$label init skipped: $e');
    }
  }

  Future<void> _ensureDewarperLoaded() {
    return _dewarpLoadFuture ??= _ensureOptionalModelLoaded(
      assetPath: MlDewarper.assetPath,
      loader: _dewarpModelBytesLoader,
      initOp: 'initDewarper',
      label: 'ML dewarper model',
    );
  }

  Future<void> _ensureOrientationLoaded() {
    return _oriLoadFuture ??= _ensureOptionalModelLoaded(
      assetPath: MlOrientationDetector.assetPath,
      loader: _oriModelBytesLoader,
      initOp: 'initOrientation',
      label: 'ML orientation model',
    );
  }

  Future<T> _sendToPort<T>(
    SendPort port,
    Map<String, Object?> payload,
  ) async {
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    payload['id'] = id;
    port.send(payload);
    final res = await completer.future;
    return res as T;
  }

  Future<T> _call<T>(Map<String, Object?> payload) async {
    await _ensureStarted();
    return _sendToPort<T>(_workerPort!, payload);
  }

  Future<Quad?> detectGray(Uint8List gray, int w, int h) async {
    final res = await _call<List<Object?>?>({
      'op': 'detectGray',
      'bytes': TransferableTypedData.fromList([gray]),
      'w': w,
      'h': h,
    });
    return res == null ? null : Quad.fromJson(res);
  }

  Future<Quad?> detectImageFile(String path) async {
    final res = await _call<List<Object?>?>({
      'op': 'detectFile',
      'path': path,
    });
    return res == null ? null : Quad.fromJson(res);
  }

  Future<int> detectOrientation(String srcPath, Quad quad) async {
    await _ensureOrientationLoaded();
    return _call<int>({
      'op': 'detectOrientation',
      'srcPath': srcPath,
      'quad': quad.toJson(),
    });
  }

  Future<String> process({
    required String srcPath,
    required Quad quad,
    required int rotation,
    required FilterType filter,
    required double brightness,
    required double contrast,
    required String outPath,
    bool autoFlatten = false,
  }) async {
    if (autoFlatten) {
      await _ensureDewarperLoaded();
    }
    return _call<String>({
      'op': 'process',
      'srcPath': srcPath,
      'quad': quad.toJson(),
      'rotation': rotation,
      'filter': filter.name,
      'brightness': brightness,
      'contrast': contrast,
      'outPath': outPath,
      'autoFlatten': autoFlatten,
    });
  }

  Future<void> thumbnail(String src, String out, int maxSide) {
    return _call<void>({
      'op': 'thumbnail',
      'src': src,
      'out': out,
      'maxSide': maxSide,
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _workerPort?.send({'op': 'shutdown'});
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('ScannerIsolate disposed'));
    }
    _pending.clear();
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _workerPort = null;
    _receivePort = null;
    _isolate = null;
  }
}

class _WorkerState {
  MlCornerDetector? mlDetector;
  MlDewarper? mlDewarper;
  MlOrientationDetector? mlOrientation;

  void disposeCornerDetector() {
    mlDetector?.dispose();
    mlDetector = null;
  }

  void disposeDewarper() {
    mlDewarper?.dispose();
    mlDewarper = null;
  }

  void disposeOrientation() {
    mlOrientation?.dispose();
    mlOrientation = null;
  }

  void dispose() {
    disposeCornerDetector();
    disposeDewarper();
    disposeOrientation();
  }
}

void _workerMain(SendPort replyTo) {
  final inbox = ReceivePort();
  final state = _WorkerState();
  replyTo.send(inbox.sendPort);

  inbox.listen((raw) {
    if (raw is! Map<String, Object?>) return;
    final op = raw['op'] as String?;
    if (op == 'shutdown') {
      state.dispose();
      inbox.close();
      return;
    }

    final id = raw['id'] as int;
    try {
      final result = _handleOp(op!, raw, state);
      replyTo.send({'id': id, 'result': result});
    } catch (e, st) {
      replyTo.send({'id': id, 'error': '$e\n$st'});
    }
  });
}

Object? _handleOp(
  String op,
  Map<String, Object?> args,
  _WorkerState state,
) {
  switch (op) {
    case 'initModel':
      final bytes = _materializeModelBytes(args);
      if (bytes == null) return null;
      state.disposeCornerDetector();
      try {
        state.mlDetector = MlCornerDetector.fromBytes(bytes);
      } catch (_) {
        // Leave mlDetector null so detection gracefully falls back to classical OpenCV.
      }
      return null;

    case 'initDewarper':
      final bytes = _materializeModelBytes(args);
      if (bytes == null) return null;
      state.disposeDewarper();
      try {
        state.mlDewarper = MlDewarper.fromBytes(bytes);
      } catch (_) {
        // Gracefully skip auto-flattening if model initialization fails.
      }
      return null;

    case 'initOrientation':
      final bytes = _materializeModelBytes(args);
      if (bytes == null) return null;
      state.disposeOrientation();
      try {
        state.mlOrientation = MlOrientationDetector.fromBytes(bytes);
      } catch (_) {
        // Gracefully default to 0 rotation if orientation initialization fails.
      }
      return null;

    case 'detectGray':
      final ttd = args['bytes']! as TransferableTypedData;
      final bytes = ttd.materialize().asUint8List();
      final w = args['w']! as int;
      final h = args['h']! as int;
      final mat = cv.Mat.zeros(h, w, cv.MatType.CV_8UC1);
      try {
        mat.data.setAll(0, bytes);
        return detectQuadInMat(mat)?.toJson();
      } finally {
        mat.dispose();
      }

    case 'detectFile':
      final path = args['path']! as String;
      final bytes = File(path).readAsBytesSync();
      final mat = cv.imdecode(bytes, cv.IMREAD_COLOR);
      try {
        final quad = state.mlDetector?.detect(mat) ?? detectQuadInMat(mat);
        return quad?.toJson();
      } finally {
        mat.dispose();
      }

    case 'detectOrientation':
      final ori = state.mlOrientation;
      if (ori == null) return 0;
      final srcPath = args['srcPath']! as String;
      final quad = Quad.fromJson(args['quad']! as List<Object?>);
      final srcBytes = File(srcPath).readAsBytesSync();
      final src = cv.imdecode(srcBytes, cv.IMREAD_COLOR);
      cv.Mat? warped;
      cv.Mat? scaled;
      cv.Mat? enhanced;
      try {
        if (src.isEmpty) return 0;
        warped = warpDocument(src, quad);
        final longSide = math.max(warped.cols, warped.rows);
        if (longSide > 1280) {
          final s = 1280.0 / longSide;
          scaled = cv.resize(
            warped,
            (
              math.max(32, (warped.cols * s).round()),
              math.max(32, (warped.rows * s).round()),
            ),
            interpolation: cv.INTER_AREA,
          );
        }
        // Enhance luminance/contrast first so shadowed handwriting classifies accurately.
        enhanced = enhanceDocument(
          scaled ?? warped,
          filter: FilterType.magicColor,
        );
        return ori.detectClockwiseTurns(enhanced);
      } finally {
        enhanced?.dispose();
        scaled?.dispose();
        warped?.dispose();
        src.dispose();
      }

    case 'process':
      final srcPath = args['srcPath']! as String;
      final quad = Quad.fromJson(args['quad']! as List<Object?>);
      final rotation = args['rotation']! as int;
      final filter = FilterType.fromName(args['filter'] as String?);
      final brightness = (args['brightness']! as num).toDouble();
      final contrast = (args['contrast']! as num).toDouble();
      final outPath = args['outPath']! as String;
      final autoFlatten = (args['autoFlatten'] as bool?) ?? false;

      final srcBytes = File(srcPath).readAsBytesSync();
      final src = cv.imdecode(srcBytes, cv.IMREAD_COLOR);
      cv.Mat? withMargin;
      cv.Mat? warped;
      cv.Mat? enhanced;
      cv.VecI32? encParams;
      try {
        if (src.isEmpty) {
          throw StateError('Failed to decode source image: $srcPath');
        }
        final dewarper = state.mlDewarper;
        if (autoFlatten && dewarper != null) {
          withMargin = warpDocumentWithMargin(src, quad);
          final dewarped = dewarper.dewarpIfCurved(withMargin);
          warped = dewarped?.mat ?? warpDocument(src, quad);
        } else {
          warped = warpDocument(src, quad);
        }
        enhanced = enhanceDocument(
          warped,
          filter: filter,
          brightness: brightness,
          contrast: contrast,
          rotation: rotation,
        );
        encParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 95]);
        final (ok, encoded) = cv.imencode('.jpg', enhanced, params: encParams);
        if (!ok) {
          throw StateError('Failed to JPEG-encode processed image');
        }
        final outFile = File(outPath);
        outFile.parent.createSync(recursive: true);
        outFile.writeAsBytesSync(encoded, flush: true);
        return outPath;
      } finally {
        encParams?.dispose();
        enhanced?.dispose();
        warped?.dispose();
        withMargin?.dispose();
        src.dispose();
      }

    case 'thumbnail':
      final srcPath = args['src']! as String;
      final outPath = args['out']! as String;
      final maxSide = args['maxSide']! as int;

      final srcBytes = File(srcPath).readAsBytesSync();
      final src = cv.imdecode(srcBytes, cv.IMREAD_COLOR);
      cv.Mat? resized;
      cv.VecI32? encParams;
      try {
        if (src.isEmpty) {
          throw StateError('Failed to decode source for thumbnail: $srcPath');
        }
        final longSide = math.max(src.cols, src.rows);
        if (longSide > maxSide && maxSide > 0) {
          final s = maxSide / longSide;
          final nw = math.max(1, (src.cols * s).round());
          final nh = math.max(1, (src.rows * s).round());
          resized = cv.resize(src, (nw, nh), interpolation: cv.INTER_AREA);
        } else {
          resized = src.clone();
        }
        encParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 88]);
        final (ok, encoded) = cv.imencode('.jpg', resized, params: encParams);
        if (!ok) {
          throw StateError('Failed to JPEG-encode thumbnail');
        }
        final outFile = File(outPath);
        outFile.parent.createSync(recursive: true);
        outFile.writeAsBytesSync(encoded, flush: true);
        return null;
      } finally {
        encParams?.dispose();
        resized?.dispose();
        src.dispose();
      }

    default:
      throw UnsupportedError('Unknown scanner op: $op');
  }
}

Uint8List? _materializeModelBytes(Map<String, Object?> args) {
  final ttd = args['bytes'] as TransferableTypedData?;
  if (ttd == null) return null;
  final bytes = ttd.materialize().asUint8List();
  return bytes.isEmpty ? null : bytes;
}
