import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/filter_type.dart';

/// Applies preset enhancement, brightness/contrast adjustments, and 90-degree rotation.
/// Returns a newly allocated [cv.Mat]; caller is responsible for disposing it.
cv.Mat enhanceDocument(
  cv.Mat src, {
  required FilterType filter,
  double brightness = 0.0,
  double contrast = 1.0,
  int rotation = 0,
}) {
  cv.Mat? filtered;
  cv.Mat? adjusted;
  try {
    filtered = switch (filter) {
      FilterType.original => src.clone(),
      FilterType.magicColor => _magicColor(src),
      FilterType.grayscale => _grayscaleClahe(src),
      FilterType.bw => _blackAndWhite(src),
      FilterType.lighten => _lighten(src),
    };

    if (brightness.abs() > 0.001 || (contrast - 1.0).abs() > 0.001) {
      adjusted = cv.convertScaleAbs(
        filtered,
        alpha: contrast.clamp(0.4, 2.5),
        beta: (brightness * 80.0).clamp(-100.0, 100.0),
      );
    } else {
      adjusted = filtered.clone();
    }

    final turns = ((rotation % 4) + 4) % 4;
    return switch (turns) {
      1 => cv.rotate(adjusted, cv.ROTATE_90_CLOCKWISE),
      2 => cv.rotate(adjusted, cv.ROTATE_180),
      3 => cv.rotate(adjusted, cv.ROTATE_90_COUNTERCLOCKWISE),
      _ => adjusted.clone(),
    };
  } finally {
    adjusted?.dispose();
    filtered?.dispose();
  }
}

cv.Mat _removeShadowSingleChannel(cv.Mat ch) {
  final minSide = math.min(ch.cols, ch.rows);
  final longSide = math.max(ch.cols, ch.rows);

  cv.Mat? scaled;
  cv.Mat? kernel;
  cv.Mat? dilated;
  cv.Mat? med;
  cv.Mat? bg;

  try {
    final cv.Mat work;
    if (longSide > 400 && minSide >= 8) {
      final s = 400.0 / longSide;
      final sw = math.max(4, (ch.cols * s).round());
      final sh = math.max(4, (ch.rows * s).round());
      scaled = cv.resize(ch, (sw, sh), interpolation: cv.INTER_AREA);
      work = scaled;
    } else {
      work = ch;
    }

    final workMin = math.min(work.cols, work.rows);
    final isSmall = workMin < 48;
    final dilateSize = isSmall ? 5 : 11;
    final medSize = isSmall ? 5 : 21;

    kernel = cv.getStructuringElement(cv.MORPH_RECT, (dilateSize, dilateSize));
    dilated = cv.dilate(work, kernel);
    med = cv.medianBlur(dilated, medSize);

    if (work.cols != ch.cols || work.rows != ch.rows) {
      bg = cv.resize(med, (ch.cols, ch.rows), interpolation: cv.INTER_LINEAR);
      return cv.divide(ch, bg, scale: 255.0);
    }
    return cv.divide(ch, med, scale: 255.0);
  } finally {
    bg?.dispose();
    med?.dispose();
    dilated?.dispose();
    kernel?.dispose();
    scaled?.dispose();
  }
}

cv.Mat _applyUnsharpMask(cv.Mat src, double sigma, double amount) {
  cv.Mat? blur;
  try {
    blur = cv.gaussianBlur(src, (0, 0), sigma);
    return cv.addWeighted(src, 1.0 + amount, blur, -amount, 0.0);
  } finally {
    blur?.dispose();
  }
}

cv.Mat _magicColor(cv.Mat src) {
  cv.VecMat? channels;
  final cleaned = <cv.Mat>[];
  cv.VecMat? cleanedVec;
  cv.Mat? merged;
  cv.Mat? stretched;

  try {
    if (src.channels == 1) {
      merged = _removeShadowSingleChannel(src);
    } else {
      channels = cv.split(src);
      for (var i = 0; i < channels.length; i++) {
        cleaned.add(_removeShadowSingleChannel(channels[i]));
      }
      cleanedVec = cv.VecMat.fromList(cleaned);
      merged = cv.merge(cleanedVec);
    }

    stretched = cv.convertScaleAbs(merged, alpha: 1.22, beta: -26.0);
    final sigma = math.max(src.cols, src.rows) >= 2000 ? 1.4 : 1.1;
    return _applyUnsharpMask(stretched, sigma, 0.65);
  } finally {
    stretched?.dispose();
    merged?.dispose();
    cleanedVec?.dispose();
    for (final c in cleaned) {
      c.dispose();
    }
    if (channels != null) {
      for (var i = 0; i < channels.length; i++) {
        channels[i].dispose();
      }
      channels.dispose();
    }
  }
}

cv.Mat _grayscaleClahe(cv.Mat src) {
  cv.Mat? gray;
  cv.Mat? clean;
  cv.CLAHE? clahe;
  cv.Mat? eq;
  try {
    gray = src.channels == 1
        ? src.clone()
        : cv.cvtColor(src, cv.COLOR_BGR2GRAY);
    clean = _removeShadowSingleChannel(gray);
    clahe = cv.createCLAHE(clipLimit: 2.0, tileGridSize: (8, 8));
    eq = clahe.apply(clean);
    return _applyUnsharpMask(eq, 1.2, 0.4);
  } finally {
    eq?.dispose();
    clahe?.dispose();
    clean?.dispose();
    gray?.dispose();
  }
}

cv.Mat _blackAndWhite(cv.Mat src) {
  cv.Mat? gray;
  cv.Mat? clean;
  cv.Mat? preDenoised;
  try {
    gray = src.channels == 1
        ? src.clone()
        : cv.cvtColor(src, cv.COLOR_BGR2GRAY);
    clean = _removeShadowSingleChannel(gray);
    final minSide = math.min(src.cols, src.rows);
    final cv.Mat prepared;
    if (minSide >= 1200) {
      preDenoised = cv.gaussianBlur(clean, (3, 3), 0);
      prepared = preDenoised;
    } else {
      prepared = clean;
    }

    final blockSize = ((minSide / 35.0).round() | 1).clamp(21, 71);
    return cv.adaptiveThreshold(
      prepared,
      255.0,
      cv.ADAPTIVE_THRESH_GAUSSIAN_C,
      cv.THRESH_BINARY,
      blockSize,
      14.0,
    );
  } finally {
    preDenoised?.dispose();
    clean?.dispose();
    gray?.dispose();
  }
}

cv.Mat _lighten(cv.Mat src) {
  final table = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    table[i] = (math.pow(i / 255.0, 0.8) * 255.0).round().clamp(0, 255);
  }
  cv.Mat? lut;
  cv.Mat? gammaApplied;
  try {
    lut = cv.Mat.fromList(1, 256, cv.MatType.CV_8UC1, table);
    gammaApplied = cv.LUT(src, lut);
    return cv.convertScaleAbs(gammaApplied, alpha: 1.05, beta: 20.0);
  } finally {
    gammaApplied?.dispose();
    lut?.dispose();
  }
}
