import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'page_compositor.dart';

/// Persists reusable transparent-PNG user signatures under
/// `<appDocs>/opencamscan/signatures/` for offline document signing.
class SignatureService {
  SignatureService({Future<Directory> Function()? rootProvider})
      : _rootProvider = rootProvider;

  final Future<Directory> Function()? _rootProvider;
  final Uuid _uuid = const Uuid();
  Directory? _cachedDir;

  Future<Directory> signaturesDir() async {
    if (_cachedDir != null) return _cachedDir!;
    final base = _rootProvider != null
        ? await _rootProvider()
        : await getApplicationDocumentsDirectory();
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}opencamscan${Platform.pathSeparator}signatures',
    );
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    _cachedDir = dir;
    return dir;
  }

  /// Returns all saved signature PNG files sorted newest-first.
  Future<List<File>> listSignatures() async {
    final dir = await signaturesDir();
    if (!dir.existsSync()) return const [];
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.png')) {
        files.add(entity);
      }
    }
    files.sort((a, b) {
      final byTime = b.lastModifiedSync().compareTo(a.lastModifiedSync());
      if (byTime != 0) return byTime;
      return b.path.compareTo(a.path);
    });
    return files;
  }

  /// Saves raw transparent PNG bytes as a reusable signature file.
  Future<File> saveSignaturePngBytes(Uint8List pngBytes) async {
    if (pngBytes.isEmpty) {
      throw ArgumentError('Signature PNG bytes must not be empty');
    }
    final dir = await signaturesDir();
    final shortId = _uuid.v4().substring(0, 8);
    final path =
        '${dir.path}${Platform.pathSeparator}sig_${DateTime.now().microsecondsSinceEpoch}_$shortId.png';
    final file = File(path);
    await file.writeAsBytes(pngBytes, flush: true);
    return file;
  }

  /// Extracts ink strokes from a cropped paper signature image into a saved transparent PNG.
  Future<File> saveExtractedSignatureFromImage(
    String srcImagePath, {
    int inkColorValue = 0xFF111827,
  }) async {
    final dir = await signaturesDir();
    final shortId = _uuid.v4().substring(0, 8);
    final path =
        '${dir.path}${Platform.pathSeparator}sig_${DateTime.now().microsecondsSinceEpoch}_$shortId.png';
    await PageCompositor.extractSignaturePng(
      srcImagePath: srcImagePath,
      outPngPath: path,
      inkColorValue: inkColorValue,
    );
    return File(path);
  }

  /// Deletes a saved signature file and evicts its Flutter image cache entry.
  Future<void> deleteSignature(String path) async {
    final file = File(path);
    if (file.existsSync()) {
      try {
        await file.delete();
      } catch (_) {}
    }
    try {
      await FileImage(file).evict();
    } catch (_) {}
  }
}
