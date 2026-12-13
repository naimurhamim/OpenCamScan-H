import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/filter_type.dart';
import 'detector.dart';
import 'enhancer.dart';
import 'geometry.dart';
import 'warper.dart';

/// Long-lived worker isolate running all OpenCV operations off the UI thread.
class ScannerIsolate {
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  Isolate? _isolate;
  Future<void>? _starting;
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
    _workerPort = await readyCompleter.future;
    startCompleter.complete();
  }

  Future<T> _call<T>(Map<String, Object?> payload) async {
    await _ensureStarted();
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    payload['id'] = id;
    _workerPort!.send(payload);
    final res = await completer.future;
    return res as T;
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

  Future<String> process({
    required String srcPath,
    required Quad quad,
    required int rotation,
    required FilterType filter,
    required double brightness,
    required double contrast,
    required String outPath,
  }) {
    return _call<String>({
      'op': 'process',
      'srcPath': srcPath,
      'quad': quad.toJson(),
      'rotation': rotation,
      'filter': filter.name,
      'brightness': brightness,
      'contrast': contrast,
      'outPath': outPath,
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

void _workerMain(SendPort replyTo) {
  final inbox = ReceivePort();
  replyTo.send(inbox.sendPort);

  inbox.listen((raw) {
    if (raw is! Map<String, Object?>) return;
    final op = raw['op'] as String?;
    if (op == 'shutdown') {
      inbox.close();
      return;
    }

    final id = raw['id'] as int;
    try {
      final result = _handleOp(op!, raw);
      replyTo.send({'id': id, 'result': result});
    } catch (e, st) {
      replyTo.send({'id': id, 'error': '$e\n$st'});
    }
  });
}

Object? _handleOp(String op, Map<String, Object?> args) {
  switch (op) {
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
        return detectQuadInMat(mat)?.toJson();
      } finally {
        mat.dispose();
      }

    case 'process':
      final srcPath = args['srcPath']! as String;
      final quad = Quad.fromJson(args['quad']! as List<Object?>);
      final rotation = args['rotation']! as int;
      final filter = FilterType.fromName(args['filter'] as String?);
      final brightness = (args['brightness']! as num).toDouble();
      final contrast = (args['contrast']! as num).toDouble();
      final outPath = args['outPath']! as String;

      final srcBytes = File(srcPath).readAsBytesSync();
      final src = cv.imdecode(srcBytes, cv.IMREAD_COLOR);
      cv.Mat? warped;
      cv.Mat? enhanced;
      cv.VecI32? encParams;
      try {
        if (src.isEmpty) {
          throw StateError('Failed to decode source image: $srcPath');
        }
        warped = warpDocument(src, quad);
        enhanced = enhanceDocument(
          warped,
          filter: filter,
          brightness: brightness,
          contrast: contrast,
          rotation: rotation,
        );
        encParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 92]);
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
        encParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 82]);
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
