import 'dart:typed_data';

import 'scanner_engine.dart';
import 'scanner_isolate.dart';

/// [ScannerEngine] backed by `opencv_dart` running in a persistent worker isolate.
class OpenCvDartEngine implements ScannerEngine {
  OpenCvDartEngine({
    Future<Uint8List?> Function()? modelBytesLoader,
    Future<Uint8List?> Function()? dewarpModelBytesLoader,
    Future<Uint8List?> Function()? oriModelBytesLoader,
  }) : _isolate = ScannerIsolate(
          modelBytesLoader: modelBytesLoader,
          dewarpModelBytesLoader: dewarpModelBytesLoader,
          oriModelBytesLoader: oriModelBytesLoader,
        );

  final ScannerIsolate _isolate;

  @override
  Future<Quad?> detectGray(Uint8List gray, int w, int h) =>
      _isolate.detectGray(gray, w, h);

  @override
  Future<Quad?> detectImageFile(String path) => _isolate.detectImageFile(path);

  @override
  Future<int> detectOrientation(String srcPath, Quad quad) =>
      _isolate.detectOrientation(srcPath, quad);

  @override
  Future<String> process(
    String srcPath,
    Quad quad,
    int rotation,
    FilterType filter,
    double brightness,
    double contrast,
    String outPath, {
    bool autoFlatten = false,
  }) {
    return _isolate.process(
      srcPath: srcPath,
      quad: quad,
      rotation: rotation,
      filter: filter,
      brightness: brightness,
      contrast: contrast,
      outPath: outPath,
      autoFlatten: autoFlatten,
    );
  }

  @override
  Future<void> thumbnail(String src, String out, int maxSide) =>
      _isolate.thumbnail(src, out, maxSide);

  @override
  Future<void> dispose() => _isolate.dispose();
}
