import 'dart:typed_data';

import '../models/filter_type.dart';
import 'geometry.dart';

export '../models/filter_type.dart';
export 'geometry.dart';

/// Abstraction for the document scanning backend so a native engine can swap in later.
abstract class ScannerEngine {
  /// Detects a normalized [0..1] document quad from a contiguous grayscale buffer.
  Future<Quad?> detectGray(Uint8List gray, int w, int h);

  /// Detects a normalized [0..1] document quad from an image file on disk.
  Future<Quad?> detectImageFile(String path);

  /// Detects clockwise 90° turns (`0..3`) needed to orient the cropped document upright.
  Future<int> detectOrientation(String srcPath, Quad quad) async => 0;

  /// Warps, enhances, adjusts brightness/contrast, rotates, and writes a JPEG to [outPath].
  Future<String> process(
    String srcPath,
    Quad quad,
    int rotation,
    FilterType filter,
    double brightness,
    double contrast,
    String outPath, {
    bool autoFlatten = false,
  });

  /// Generates a resized JPEG thumbnail at [outPath] whose longest side <= [maxSide].
  Future<void> thumbnail(String src, String out, int maxSide);

  /// Releases any background isolate or native resources held by this engine.
  Future<void> dispose() async {}
}
