import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/filter_type.dart';

/// Applies preset enhancement, brightness/contrast adjustments, and 90-degree rotation.
/// For [FilterType.magicColor], [FilterType.grayscale], and [FilterType.bw], any
/// border-connected exterior background around a folded or skewed page is set to solid
/// black (0) like CamScanner. Caller is responsible for disposing the returned [cv.Mat].
cv.Mat enhanceDocument(
  cv.Mat src, {
  required FilterType filter,
  double brightness = 0.0,
  double contrast = 1.0,
  int rotation = 0,
}) {
  cv.Mat? filtered;
  cv.Mat? adjusted;
  cv.Mat? extBgMask;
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

    if (filter == FilterType.magicColor ||
        filter == FilterType.grayscale ||
        filter == FilterType.bw) {
      extBgMask = _detectExteriorBackgroundMask(src);
      if (extBgMask != null) {
        adjusted.setTo(cv.Scalar.all(0), mask: extBgMask);
      }
    }

    final turns = ((rotation % 4) + 4) % 4;
    return switch (turns) {
      1 => cv.rotate(adjusted, cv.ROTATE_90_CLOCKWISE),
      2 => cv.rotate(adjusted, cv.ROTATE_180),
      3 => cv.rotate(adjusted, cv.ROTATE_90_COUNTERCLOCKWISE),
      _ => adjusted.clone(),
    };
  } finally {
    extBgMask?.dispose();
    adjusted?.dispose();
    filtered?.dispose();
  }
}

cv.Mat _estimateIlluminationBg(cv.Mat ch) {
  final minSide = math.min(ch.cols, ch.rows);
  final longSide = math.max(ch.cols, ch.rows);

  cv.Mat? scaled;
  cv.Mat? kernel;
  cv.Mat? dilated;
  cv.Mat? med;
  cv.Mat? floorMat;
  cv.Mat? clamped;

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

    // Prevent dark exterior gaps/crevices from dividing by near-zero noise into white.
    final medBytes = _extractBytes(med, 1);
    final hist = Int32List(256);
    for (var i = 0; i < medBytes.length; i++) {
      hist[medBytes[i]]++;
    }
    final p85 = _percentileFromHist(hist, medBytes.length, 0.85);
    final cv.Mat safeMed;
    if (p85 >= 140) {
      final floorVal = (p85 * 0.35).round().clamp(24, 80);
      floorMat = cv.Mat.zeros(med.rows, med.cols, cv.MatType.CV_8UC1)
        ..setTo(cv.Scalar.all(floorVal.toDouble()));
      clamped = cv.max(med, floorMat);
      safeMed = clamped;
    } else {
      safeMed = med;
    }

    if (work.cols != ch.cols || work.rows != ch.rows) {
      return cv.resize(safeMed, (ch.cols, ch.rows), interpolation: cv.INTER_LINEAR);
    }
    return safeMed.clone();
  } finally {
    clamped?.dispose();
    floorMat?.dispose();
    med?.dispose();
    dilated?.dispose();
    kernel?.dispose();
    scaled?.dispose();
  }
}

cv.Mat _removeShadowSingleChannel(cv.Mat ch) {
  final bg = _estimateIlluminationBg(ch);
  try {
    return cv.divide(ch, bg, scale: 255.0);
  } finally {
    bg.dispose();
  }
}

cv.Mat _normalizeMagicLuminance(cv.Mat ch) {
  final bg = _estimateIlluminationBg(ch);
  cv.Mat? normMat;
  try {
    final lBytes = _extractBytes(ch, 1);
    final bgBytes = _extractBytes(bg, 1);
    final normBytes = Uint8List(lBytes.length);
    for (var i = 0; i < lBytes.length; i++) {
      final bgVal = bgBytes[i].toDouble();
      // Compensate veiling glare on shadowed printed ink before tone mapping.
      final glare = ((185.0 - bgVal) * 0.35).clamp(0.0, 36.0);
      final denom = math.max(bgVal - glare, 24.0);
      final numVal = math.max(lBytes[i].toDouble() - glare, 0.0);
      normBytes[i] = ((numVal / denom) * 255.0).round().clamp(0, 255);
    }
    normMat = cv.Mat.fromList(ch.rows, ch.cols, cv.MatType.CV_8UC1, normBytes);
    final preSigma = math.max(ch.cols, ch.rows) >= 2000 ? 2.2 : 1.8;
    return _applyUnsharpMask(normMat, preSigma, 0.95);
  } finally {
    normMat?.dispose();
    bg.dispose();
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
  final postSigma = math.max(src.cols, src.rows) >= 2000 ? 1.15 : 1.0;
  final lutBytes = _buildMagicColorToneLut();

  cv.Mat? lutMat;
  cv.Mat? singleClean;
  cv.Mat? singleToned;
  cv.Mat? bgrConverted;
  cv.Mat? lab;
  cv.VecMat? labChannels;
  cv.Mat? normL;
  cv.Mat? lOut;
  cv.Mat? aBg;
  cv.Mat? bBg;
  cv.Mat? aOut;
  cv.Mat? bOut;
  cv.VecMat? mergedVec;
  cv.Mat? mergedLab;
  cv.Mat? bgrOut;

  try {
    lutMat = cv.Mat.fromList(1, 256, cv.MatType.CV_8UC1, lutBytes);
    if (src.channels == 1) {
      singleClean = _normalizeMagicLuminance(src);
      singleToned = cv.LUT(singleClean, lutMat);
      return _applyUnsharpMask(singleToned, postSigma, 0.35);
    }

    final cv.Mat bgrSrc;
    if (src.channels == 4) {
      bgrConverted = cv.cvtColor(src, cv.COLOR_BGRA2BGR);
      bgrSrc = bgrConverted;
    } else {
      bgrSrc = src;
    }

    lab = cv.cvtColor(bgrSrc, cv.COLOR_BGR2Lab);
    labChannels = cv.split(lab);
    final lCh = labChannels[0];
    final aCh = labChannels[1];
    final bCh = labChannels[2];

    // Normalize illumination on Luminance only so faint watermarks/stamps keep their hue.
    normL = _normalizeMagicLuminance(lCh);
    lOut = cv.LUT(normL, lutMat);

    aBg = _estimateChromaTint(aCh);
    bBg = _estimateChromaTint(bCh);

    final h = bgrSrc.rows;
    final w = bgrSrc.cols;
    final total = h * w;
    final lBytes = _extractBytes(lOut, 1);
    final aBytes = _extractBytes(aCh, 1);
    final bBytes = _extractBytes(bCh, 1);
    final aBgBytes = _extractBytes(aBg, 1);
    final bBgBytes = _extractBytes(bBg, 1);

    final aOutBytes = Uint8List(total);
    final bOutBytes = Uint8List(total);
    for (var i = 0; i < total; i++) {
      final da = (aBytes[i] - aBgBytes[i]).toDouble();
      final db = (bBytes[i] - bBgBytes[i]).toDouble();
      final cSq = da * da + db * db;
      // Suppress residual chroma noise on bright paper while keeping colored ink/watermarks.
      final scale = (lBytes[i] >= 246 && cSq < 42.25) ? 0.15 : 1.25;
      aOutBytes[i] = (128.0 + da * scale).round().clamp(0, 255);
      bOutBytes[i] = (128.0 + db * scale).round().clamp(0, 255);
    }

    aOut = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, aOutBytes);
    bOut = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, bOutBytes);
    mergedVec = cv.VecMat.fromList([lOut, aOut, bOut]);
    mergedLab = cv.merge(mergedVec);
    bgrOut = cv.cvtColor(mergedLab, cv.COLOR_Lab2BGR);
    return _applyUnsharpMask(bgrOut, postSigma, 0.35);
  } finally {
    bgrOut?.dispose();
    mergedLab?.dispose();
    mergedVec?.dispose();
    bOut?.dispose();
    aOut?.dispose();
    bBg?.dispose();
    aBg?.dispose();
    lOut?.dispose();
    normL?.dispose();
    if (labChannels != null) {
      for (var i = 0; i < labChannels.length; i++) {
        labChannels[i].dispose();
      }
      labChannels.dispose();
    }
    lab?.dispose();
    bgrConverted?.dispose();
    singleToned?.dispose();
    singleClean?.dispose();
    lutMat?.dispose();
  }
}

Uint8List _buildMagicColorToneLut() {
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    if (i <= 42) {
      lut[i] = 0;
    } else if (i >= 235) {
      lut[i] = 255;
    } else {
      final t = (i - 42.0) / 193.0;
      final num = math.pow(t, 2.05).toDouble();
      final den = num + math.pow(1.0 - t, 1.15).toDouble() * 0.48;
      lut[i] = (255.0 * num / den).round().clamp(0, 255);
    }
  }
  return lut;
}

cv.Mat _estimateChromaTint(cv.Mat ch) {
  final w = ch.cols;
  final h = ch.rows;
  final longSide = math.max(w, h);
  final sw = longSide > 64 ? math.max(8, (w * 64.0 / longSide).round()) : w;
  final sh = longSide > 64 ? math.max(8, (h * 64.0 / longSide).round()) : h;

  cv.Mat? small;
  cv.Mat? blurred;
  cv.Mat? clamped;
  try {
    small = (sw == w && sh == h)
        ? ch.clone()
        : cv.resize(ch, (sw, sh), interpolation: cv.INTER_AREA);
    final minDim = math.min(sw, sh);
    final medK = minDim >= 3
        ? math.min(15, minDim.isOdd ? minDim : minDim - 1)
        : 1;
    final cv.Mat medSource;
    if (medK >= 3) {
      blurred = cv.medianBlur(small, medK);
      medSource = blurred;
    } else {
      medSource = small;
    }

    final bytes = _extractBytes(medSource, 1);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = bytes[i].clamp(110, 146);
    }
    clamped = cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, bytes);
    return (sw == w && sh == h)
        ? clamped.clone()
        : cv.resize(clamped, (w, h), interpolation: cv.INTER_LINEAR);
  } finally {
    clamped?.dispose();
    blurred?.dispose();
    small?.dispose();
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

/// Detects a border-connected exterior background mask (CV_8UC1, 255 for BG, 0 for paper)
/// around slightly folded or skewed paper. Returns null when no exterior BG is present.
cv.Mat? _detectExteriorBackgroundMask(cv.Mat src) {
  if (src.isEmpty || src.cols < 16 || src.rows < 16) {
    return null;
  }

  final longSide = math.max(src.cols, src.rows);
  final pw = longSide > 320
      ? math.max(16, (src.cols * 320.0 / longSide).round())
      : src.cols;
  final ph = longSide > 320
      ? math.max(16, (src.rows * 320.0 / longSide).round())
      : src.rows;

  cv.Mat? bgrConverted;
  cv.Mat? resized;
  cv.Mat? kernel7;
  cv.Mat? closed1;
  cv.Mat? closed2;
  cv.Mat? blurred;
  cv.Mat? lab;

  try {
    if (src.channels == 1) {
      bgrConverted = cv.cvtColor(src, cv.COLOR_GRAY2BGR);
    } else if (src.channels == 4) {
      bgrConverted = cv.cvtColor(src, cv.COLOR_BGRA2BGR);
    } else if (src.channels != 3) {
      return null;
    }

    final bgrSrc = bgrConverted ?? src;
    resized = (pw == bgrSrc.cols && ph == bgrSrc.rows)
        ? bgrSrc.clone()
        : cv.resize(bgrSrc, (pw, ph), interpolation: cv.INTER_AREA);

    // Close thin interior dark strokes/folds twice before measuring Lab paper appearance.
    kernel7 = cv.getStructuringElement(cv.MORPH_RECT, (7, 7));
    closed1 = cv.morphologyEx(
      resized,
      cv.MORPH_CLOSE,
      kernel7,
      borderType: cv.BORDER_REPLICATE,
    );
    closed2 = cv.morphologyEx(
      closed1,
      cv.MORPH_CLOSE,
      kernel7,
      borderType: cv.BORDER_REPLICATE,
    );
    blurred = cv.gaussianBlur(closed2, (3, 3), 0);
    lab = cv.cvtColor(blurred, cv.COLOR_BGR2Lab);

    final labBytes = _extractBytes(lab, 3);
    final core = _computePaperCoreLab(labBytes, pw, ph);
    if (core.paperL < 70) {
      return null;
    }

    final hasColor = src.channels >= 3;
    final dLThresh = math.max(
      core.paperL * 0.35,
      math.min(110.0, (core.paperL - core.paperL25) * 1.4 + core.paperL * 0.34),
    );

    final fill = _floodFillExteriorBg(
      labBytes,
      pw,
      ph,
      core.paperL,
      core.paperA,
      core.paperB,
      dLThresh,
      hasColor,
    );

    final totalPx = pw * ph;
    final minExt = math.max(12, (totalPx * 0.0015).round());
    final maxExt = (totalPx * 0.45).round();
    if (fill.extCount < minExt || fill.extCount > maxExt) {
      return null;
    }

    final centerIdx = (ph ~/ 2) * pw + (pw ~/ 2);
    if (fill.mask[centerIdx] != 0) {
      return null;
    }

    // Reject fragmented multi-color patterned cloth blobs along borders (e.g. floral fabric).
    if (_countBorderMaskRuns(fill.mask, pw, ph) > 4 ||
        _maskedLStdDev(labBytes, fill.mask, fill.extCount) > 28.0) {
      return null;
    }

    // Require an actual paper-to-BG transition step so smooth shadows on flat paper never blacken.
    if (_meanBoundaryLabDelta(labBytes, fill.mask, pw, ph) < 18.0) {
      return null;
    }

    return _buildFinalMaskMat(fill.mask, pw, ph, src.cols, src.rows);
  } finally {
    lab?.dispose();
    blurred?.dispose();
    closed2?.dispose();
    closed1?.dispose();
    kernel7?.dispose();
    resized?.dispose();
    bgrConverted?.dispose();
  }
}

({int paperL, int paperL25, int paperA, int paperB}) _computePaperCoreLab(
  Uint8List labBytes,
  int pw,
  int ph,
) {
  final x0 = (pw * 0.2).floor();
  final x1 = (pw * 0.8).ceil().clamp(x0 + 1, pw);
  final y0 = (ph * 0.2).floor();
  final y1 = (ph * 0.8).ceil().clamp(y0 + 1, ph);

  final lHist = Int32List(256);
  var coreCount = 0;
  for (var y = y0; y < y1; y++) {
    final rowOffset = y * pw;
    for (var x = x0; x < x1; x++) {
      lHist[labBytes[(rowOffset + x) * 3]]++;
      coreCount++;
    }
  }

  final paperL = _percentileFromHist(lHist, coreCount, 0.75);
  final paperL25 = _percentileFromHist(lHist, coreCount, 0.25);

  final aHist = Int32List(256);
  final bHist = Int32List(256);
  var abCount = 0;
  for (var y = y0; y < y1; y++) {
    final rowOffset = y * pw;
    for (var x = x0; x < x1; x++) {
      final base = (rowOffset + x) * 3;
      if ((labBytes[base] - paperL).abs() <= 25) {
        aHist[labBytes[base + 1]]++;
        bHist[labBytes[base + 2]]++;
        abCount++;
      }
    }
  }

  final paperA = abCount > 0 ? _percentileFromHist(aHist, abCount, 0.50) : 128;
  final paperB = abCount > 0 ? _percentileFromHist(bHist, abCount, 0.50) : 128;
  return (paperL: paperL, paperL25: paperL25, paperA: paperA, paperB: paperB);
}

({Uint8List mask, int extCount}) _floodFillExteriorBg(
  Uint8List labBytes,
  int pw,
  int ph,
  int paperL,
  int paperA,
  int paperB,
  double dLThresh,
  bool hasColor,
) {
  final totalPx = pw * ph;
  final mask = Uint8List(totalPx);
  final queue = Int32List(totalPx);
  var head = 0;
  var tail = 0;

  bool isCandidate(int idx) {
    final base = idx * 3;
    final dL = (paperL - labBytes[base]).toDouble();
    if (dL > dLThresh) {
      return true;
    }
    if (!hasColor) {
      return false;
    }
    final da = (labBytes[base + 1] - paperA).toDouble();
    final db = (labBytes[base + 2] - paperB).toDouble();
    final dCSq = da * da + db * db;
    if (dCSq <= 256.0) {
      return false;
    }
    return dL > 14.0 || dCSq > 576.0;
  }

  void tryPush(int idx) {
    if (mask[idx] != 0 || !isCandidate(idx)) {
      return;
    }
    mask[idx] = 255;
    queue[tail++] = idx;
  }

  for (var x = 0; x < pw; x++) {
    tryPush(x);
    if (ph > 1) {
      tryPush((ph - 1) * pw + x);
    }
  }
  for (var y = 1; y < ph - 1; y++) {
    tryPush(y * pw);
    if (pw > 1) {
      tryPush(y * pw + pw - 1);
    }
  }

  while (head < tail) {
    final idx = queue[head++];
    final x = idx % pw;
    final y = idx ~/ pw;
    if (x > 0) tryPush(idx - 1);
    if (x + 1 < pw) tryPush(idx + 1);
    if (y > 0) tryPush(idx - pw);
    if (y + 1 < ph) tryPush(idx + pw);
  }

  return (mask: mask, extCount: tail);
}

double _meanBoundaryLabDelta(
  Uint8List labBytes,
  Uint8List mask,
  int pw,
  int ph,
) {
  const dirs = [
    (-1, 0),
    (1, 0),
    (0, -1),
    (0, 1),
  ];

  var sumDelta = 0.0;
  var edgeCount = 0;

  for (var y = 0; y < ph; y++) {
    final rowOffset = y * pw;
    for (var x = 0; x < pw; x++) {
      final idx = rowOffset + x;
      if (mask[idx] == 0) {
        continue;
      }

      for (final (dx, dy) in dirs) {
        final nx = x + dx;
        final ny = y + dy;
        if (nx < 0 || nx >= pw || ny < 0 || ny >= ph) {
          continue;
        }
        final nIdx = ny * pw + nx;
        if (mask[nIdx] != 0) {
          continue;
        }

        // Sample 1 step deeper on each side when possible to span the 3x3 Gaussian edge.
        final bxx = x - dx;
        final byy = y - dy;
        final bgIdx = (bxx >= 0 && bxx < pw && byy >= 0 && byy < ph && mask[byy * pw + bxx] != 0)
            ? byy * pw + bxx
            : idx;

        final pxx = nx + dx;
        final pyy = ny + dy;
        final pIdx = (pxx >= 0 && pxx < pw && pyy >= 0 && pyy < ph && mask[pyy * pw + pxx] == 0)
            ? pyy * pw + pxx
            : nIdx;

        final bBase = bgIdx * 3;
        final pBase = pIdx * 3;
        final dL = (labBytes[pBase] - labBytes[bBase]).toDouble();
        final da = (labBytes[pBase + 1] - labBytes[bBase + 1]).toDouble();
        final db = (labBytes[pBase + 2] - labBytes[bBase + 2]).toDouble();
        sumDelta += math.sqrt(dL * dL + da * da + db * db);
        edgeCount++;
      }
    }
  }

  return edgeCount > 0 ? sumDelta / edgeCount : 0.0;
}

cv.Mat _buildFinalMaskMat(
  Uint8List proxyMask,
  int pw,
  int ph,
  int targetCols,
  int targetRows,
) {
  cv.Mat? maskProxy;
  cv.Mat? kernel5;
  cv.Mat? maskClosed;
  cv.Mat? maskBlurred;
  cv.Mat? maskResized;
  try {
    maskProxy = cv.Mat.fromList(ph, pw, cv.MatType.CV_8UC1, proxyMask);
    kernel5 = cv.getStructuringElement(cv.MORPH_RECT, (5, 5));
    maskClosed = cv.morphologyEx(
      maskProxy,
      cv.MORPH_CLOSE,
      kernel5,
      borderType: cv.BORDER_REPLICATE,
    );
    maskBlurred = cv.gaussianBlur(maskClosed, (3, 3), 0);
    maskResized = (pw == targetCols && ph == targetRows)
        ? maskBlurred.clone()
        : cv.resize(
            maskBlurred,
            (targetCols, targetRows),
            interpolation: cv.INTER_LINEAR,
          );
    final (_, outMask) = cv.threshold(maskResized, 127.0, 255.0, cv.THRESH_BINARY);
    return outMask;
  } finally {
    maskResized?.dispose();
    maskBlurred?.dispose();
    maskClosed?.dispose();
    kernel5?.dispose();
    maskProxy?.dispose();
  }
}

Uint8List _extractBytes(cv.Mat mat, int channels) {
  final w = mat.cols;
  final h = mat.rows;
  final total = w * h * channels;
  final raw = mat.data;
  if (mat.isContinuous && raw.length >= total) {
    return Uint8List.fromList(Uint8List.sublistView(raw, 0, total));
  }
  final out = Uint8List(total);
  if (channels == 1) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        out[y * w + x] = mat.atU8(y, i1: x);
      }
    }
  } else {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = mat.atPixel(y, x);
        final base = (y * w + x) * channels;
        for (var c = 0; c < channels; c++) {
          out[base + c] = px[c].toInt();
        }
      }
    }
  }
  return out;
}

int _percentileFromHist(Int32List hist, int totalCount, double q) {
  if (totalCount <= 0) {
    return 0;
  }
  final target = math.max(1, (totalCount * q).ceil());
  var acc = 0;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc >= target) {
      return i;
    }
  }
  return 255;
}

int _countBorderMaskRuns(Uint8List mask, int pw, int ph) {
  if (pw <= 0 || ph <= 0) return 0;
  var runs = 0;
  var prev = false;
  var first = false;
  var initialized = false;

  void visit(int x, int y) {
    final cur = mask[y * pw + x] != 0;
    if (!initialized) {
      first = cur;
      initialized = true;
    }
    if (cur && !prev) {
      runs++;
    }
    prev = cur;
  }

  for (var x = 0; x < pw; x++) {
    visit(x, 0);
  }
  for (var y = 1; y < ph; y++) {
    visit(pw - 1, y);
  }
  if (ph > 1) {
    for (var x = pw - 2; x >= 0; x--) {
      visit(x, ph - 1);
    }
  }
  if (pw > 1) {
    for (var y = ph - 2; y >= 1; y--) {
      visit(0, y);
    }
  }

  if (runs > 1 && first && prev) {
    runs--;
  }
  return runs;
}

double _maskedLStdDev(Uint8List labBytes, Uint8List mask, int extCount) {
  if (extCount <= 1) return 0.0;
  var sum = 0.0;
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] != 0) {
      sum += labBytes[i * 3];
    }
  }
  final mean = sum / extCount;
  var sumSq = 0.0;
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] != 0) {
      final d = labBytes[i * 3] - mean;
      sumSq += d * d;
    }
  }
  return math.sqrt(sumSq / extCount);
}
