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

cv.Mat _removeShadowSingleChannel(cv.Mat ch, cv.Mat dilateKernel) {
  cv.Mat? half;
  cv.Mat? dilated;
  cv.Mat? med;
  cv.Mat? bg;
  try {
    if (ch.cols >= 8 && ch.rows >= 8) {
      half = cv.resize(
        ch,
        (math.max(4, ch.cols ~/ 2), math.max(4, ch.rows ~/ 2)),
        interpolation: cv.INTER_AREA,
      );
      dilated = cv.dilate(half, dilateKernel);
      med = cv.medianBlur(dilated, 21);
      bg = cv.resize(med, (ch.cols, ch.rows), interpolation: cv.INTER_LINEAR);
    } else {
      dilated = cv.dilate(ch, dilateKernel);
      bg = cv.medianBlur(dilated, 5);
    }
    return cv.divide(ch, bg, scale: 255.0);
  } finally {
    bg?.dispose();
    med?.dispose();
    dilated?.dispose();
    half?.dispose();
  }
}

cv.Mat _magicColor(cv.Mat src) {
  cv.Mat? kernel;
  cv.VecMat? channels;
  final cleaned = <cv.Mat>[];
  cv.VecMat? cleanedVec;
  cv.Mat? merged;
  cv.Mat? stretched;
  cv.Mat? blur;

  try {
    kernel = cv.getStructuringElement(cv.MORPH_RECT, (15, 15));
    if (src.channels == 1) {
      merged = _removeShadowSingleChannel(src, kernel);
    } else {
      channels = cv.split(src);
      for (var i = 0; i < channels.length; i++) {
        cleaned.add(_removeShadowSingleChannel(channels[i], kernel));
      }
      cleanedVec = cv.VecMat.fromList(cleaned);
      merged = cv.merge(cleanedVec);
    }

    stretched = cv.convertScaleAbs(merged, alpha: 1.15, beta: -15.0);
    blur = cv.gaussianBlur(stretched, (0, 0), 3.0);
    return cv.addWeighted(stretched, 1.5, blur, -0.5, 0.0);
  } finally {
    blur?.dispose();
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
    kernel?.dispose();
  }
}

cv.Mat _grayscaleClahe(cv.Mat src) {
  cv.Mat? gray;
  cv.CLAHE? clahe;
  try {
    gray = src.channels == 1
        ? src.clone()
        : cv.cvtColor(src, cv.COLOR_BGR2GRAY);
    clahe = cv.createCLAHE(clipLimit: 2.0, tileGridSize: (8, 8));
    return clahe.apply(gray);
  } finally {
    clahe?.dispose();
    gray?.dispose();
  }
}

cv.Mat _blackAndWhite(cv.Mat src) {
  cv.Mat? gray;
  cv.Mat? kernel;
  cv.Mat? clean;
  cv.Mat? thresh;
  try {
    gray = src.channels == 1
        ? src.clone()
        : cv.cvtColor(src, cv.COLOR_BGR2GRAY);
    kernel = cv.getStructuringElement(cv.MORPH_RECT, (15, 15));
    clean = _removeShadowSingleChannel(gray, kernel);
    thresh = cv.adaptiveThreshold(
      clean,
      255.0,
      cv.ADAPTIVE_THRESH_GAUSSIAN_C,
      cv.THRESH_BINARY,
      31,
      15.0,
    );
    return cv.medianBlur(thresh, 3);
  } finally {
    thresh?.dispose();
    clean?.dispose();
    kernel?.dispose();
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
