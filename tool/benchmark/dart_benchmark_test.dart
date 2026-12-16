import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:opencamscan/models/filter_type.dart';
import 'package:opencamscan/scanner/detector.dart';
import 'package:opencamscan/scanner/enhancer.dart';
import 'package:opencamscan/scanner/geometry.dart';
import 'package:opencamscan/scanner/ml_corner_detector.dart';
import 'package:opencamscan/scanner/ml_dewarper.dart';
import 'package:opencamscan/scanner/ml_orientation_detector.dart';
import 'package:opencamscan/scanner/warper.dart';

double _quadIoU(Quad a, Quad b, {int size = 256}) {
  final m1 = cv.Mat.zeros(size, size, cv.MatType.CV_8UC1);
  final m2 = cv.Mat.zeros(size, size, cv.MatType.CV_8UC1);
  cv.VecVecPoint? pts1;
  cv.VecVecPoint? pts2;

  List<cv.Point> toPts(Quad q) {
    final c = q.clamped();
    return [
      cv.Point((c.tl.dx * size).round(), (c.tl.dy * size).round()),
      cv.Point((c.tr.dx * size).round(), (c.tr.dy * size).round()),
      cv.Point((c.br.dx * size).round(), (c.br.dy * size).round()),
      cv.Point((c.bl.dx * size).round(), (c.bl.dy * size).round()),
    ];
  }

  try {
    pts1 = cv.VecVecPoint.fromList([toPts(a)]);
    pts2 = cv.VecVecPoint.fromList([toPts(b)]);
    cv.fillPoly(m1, pts1, cv.Scalar.all(1));
    cv.fillPoly(m2, pts2, cv.Scalar.all(1));
    final d1 = m1.data;
    final d2 = m2.data;
    final total = size * size;
    var inter = 0;
    var union = 0;
    for (var i = 0; i < total; i++) {
      final v1 = d1[i] != 0;
      final v2 = d2[i] != 0;
      if (v1 && v2) inter++;
      if (v1 || v2) union++;
    }
    return union > 0 ? inter / union : 0.0;
  } finally {
    pts2?.dispose();
    pts1?.dispose();
    m2.dispose();
    m1.dispose();
  }
}

Quad _quadFromJsonList(List<dynamic> coords) {
  Offset pt(int idx) {
    final pair = coords[idx] as List<dynamic>;
    return Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble());
  }

  return Quad(tl: pt(0), tr: pt(1), br: pt(2), bl: pt(3));
}

double _median(List<double> sorted) {
  if (sorted.isEmpty) return 0.0;
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) * 0.5;
}

void _runSuite({
  required String name,
  required String outJsonPath,
  required Map<String, dynamic> gtMap,
  required List<String> keys,
  required Quad? Function(cv.Mat mat) detector,
}) {
  final perImage = <Map<String, Object?>>[];
  final ious = <double>[];
  var detectedCount = 0;
  var iou90 = 0;
  var iou95 = 0;
  var totalMs = 0.0;

  for (final rf in keys) {
    final info = gtMap[rf] as Map<String, dynamic>;
    final gtQuad = _quadFromJsonList(info['quad'] as List<dynamic>);
    final imgFile = File('assets/raw-images/$rf');
    expect(imgFile.existsSync(), isTrue, reason: 'Missing raw image $rf');

    final bytes = imgFile.readAsBytesSync();
    final mat = cv.imdecode(bytes, cv.IMREAD_COLOR);
    try {
      final sw = Stopwatch()..start();
      final pred = detector(mat);
      sw.stop();
      final ms = sw.elapsedMicroseconds / 1000.0;
      totalMs += ms;

      final iou = pred != null ? _quadIoU(pred, gtQuad) : 0.0;
      if (pred != null) detectedCount++;
      if (iou >= 0.90) iou90++;
      if (iou >= 0.95) iou95++;
      ious.add(iou);
      perImage.add({
        'file': rf,
        'detected': pred != null,
        'iou': double.parse(iou.toStringAsFixed(4)),
        'ms': double.parse(ms.toStringAsFixed(1)),
      });
    } finally {
      mat.dispose();
    }
  }

  final sortedIous = List<double>.from(ious)..sort();
  final meanIoU = ious.reduce((a, b) => a + b) / ious.length;
  final medIoU = _median(sortedIous);
  final avgMs = totalMs / keys.length;

  perImage.sort(
    (a, b) => (a['iou']! as double).compareTo(b['iou']! as double),
  );
  final worst5 = perImage
      .take(5)
      .map((e) => '${(e['file']! as String).substring(13, 19)}:${e['iou']}')
      .toList();

  final summary = {
    'detector': name,
    'total': keys.length,
    'ok': detectedCount,
    'meanIoU': double.parse(meanIoU.toStringAsFixed(4)),
    'medIoU': double.parse(medIoU.toStringAsFixed(4)),
    'iou90': iou90,
    'iou95': iou95,
    'avgMs': double.parse(avgMs.toStringAsFixed(1)),
    'worst5': worst5,
    'results': perImage,
  };

  File(outJsonPath)
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(summary));

  // ignore: avoid_print
  print(
    '${name.toUpperCase()}: ok=$detectedCount/${keys.length} '
    'meanIoU=${meanIoU.toStringAsFixed(4)} medIoU=${medIoU.toStringAsFixed(4)} '
    'IoU>=0.90:$iou90/${keys.length} IoU>=0.95:$iou95/${keys.length} '
    'avg=${avgMs.toStringAsFixed(1)}ms worst5=$worst5',
  );
}

void main() {
  test('Benchmarks classical OpenCV vs DocAligner ML detector on 33 GT photos', () {
    final gtFile = File('tool/benchmark/out/gt.json');
    expect(gtFile.existsSync(), isTrue, reason: 'gt.json must exist');

    final gtMap = jsonDecode(gtFile.readAsStringSync()) as Map<String, dynamic>;
    final keys = gtMap.keys.toList()..sort();
    expect(keys.length, greaterThan(0));

    _runSuite(
      name: 'baseline_classical',
      outJsonPath: 'tool/benchmark/out/baseline_classical.json',
      gtMap: gtMap,
      keys: keys,
      detector: detectQuadInMat,
    );

    final modelFile = File(MlCornerDetector.assetPath);
    expect(modelFile.existsSync(), isTrue, reason: 'Missing ONNX asset');
    final ml = MlCornerDetector.fromFile(modelFile.path);
    final dewarper = MlDewarper.fromFile(MlDewarper.assetPath);
    final ori = MlOrientationDetector.fromFile(MlOrientationDetector.assetPath);
    try {
      _runSuite(
        name: 'ml_docaligner',
        outJsonPath: 'tool/benchmark/out/ml_docaligner.json',
        gtMap: gtMap,
        keys: keys,
        detector: ml.detect,
      );
      _writeV103ComparisonSheet(ml, dewarper, ori, gtMap);
    } finally {
      ori.dispose();
      dewarper.dispose();
      ml.dispose();
    }
  });
}

void _writeV103ComparisonSheet(
  MlCornerDetector ml,
  MlDewarper dewarper,
  MlOrientationDetector ori,
  Map<String, dynamic> gtMap,
) {
  const sampleFiles = [
    'IMG_20261216_131420.jpg',
    'IMG_20261216_131427.jpg',
    'IMG_20261216_131429.jpg',
    'IMG_20261216_131146.jpg',
    'IMG_20261216_131155.jpg',
    'IMG_20261216_131308.jpg',
  ];

  const tw = 380;
  const th = 480;
  const labelH = 28;
  const pad = 12;
  final sheetW = pad + 2 * (tw + pad);
  final sheetH = pad + sampleFiles.length * (th + labelH + pad);
  final sheet = cv.Mat.create(rows: sheetH, cols: sheetW, r: 44, g: 44, b: 44);
  final sheetData = sheet.data;

  void placeCell(int row, int col, cv.Mat img, String label) {
    final s = math.min(tw / img.cols, th / img.rows);
    final dw = math.max(1, (img.cols * s).round());
    final dh = math.max(1, (img.rows * s).round());
    final sm = cv.resize(img, (dw, dh), interpolation: cv.INTER_AREA);
    try {
      final ox = pad + col * (tw + pad);
      final oy = pad + row * (th + labelH + pad) + labelH;
      cv.putText(
        sheet,
        label,
        cv.Point(ox, oy - 7),
        cv.FONT_HERSHEY_SIMPLEX,
        0.48,
        cv.Scalar(0, 240, 255, 255),
        thickness: 1,
        lineType: cv.LINE_AA,
      );
      final smBytes = sm.data;
      final rowBytes = dw * 3;
      for (var y = 0; y < dh; y++) {
        final dstOff = ((oy + y) * sheetW + ox) * 3;
        final srcOff = y * rowBytes;
        sheetData.setRange(dstOff, dstOff + rowBytes, smBytes, srcOff);
      }
    } finally {
      sm.dispose();
    }
  }

  cv.VecI32? encParams;
  try {
    for (var r = 0; r < sampleFiles.length; r++) {
      final rf = sampleFiles[r];
      final raw = cv.imdecode(File('assets/raw-images/$rf').readAsBytesSync(), cv.IMREAD_COLOR);
      final info = gtMap[rf] as Map<String, dynamic>;
      final csName = info['cs'] as String;
      final csMat = cv.imdecode(File('assets/clean-images/$csName').readAsBytesSync(), cv.IMREAD_COLOR);
      cv.Mat? planar;
      cv.Mat? oriScaled;
      cv.Mat? oriEnh;
      cv.Mat? withMargin;
      cv.Mat? aligned;
      cv.Mat? enhanced;
      try {
        final quad = ml.detect(raw) ?? _quadFromJsonList(info['quad'] as List<dynamic>);

        // 1. Auto-orientation matching ScannerIsolate's detectOrientation flow
        planar = warpDocument(raw, quad);
        final longSide = math.max(planar.cols, planar.rows);
        if (longSide > 1280) {
          final s = 1280.0 / longSide;
          oriScaled = cv.resize(
            planar,
            (
              math.max(32, (planar.cols * s).round()),
              math.max(32, (planar.rows * s).round()),
            ),
            interpolation: cv.INTER_AREA,
          );
        }
        oriEnh = enhanceDocument(oriScaled ?? planar, filter: FilterType.magicColor);
        final oriRes = ori.detect(oriEnh);

        // 2. Auto-flatten matching ScannerIsolate's process flow
        withMargin = warpDocumentWithMargin(raw, quad);
        final dew = dewarper.dewarpIfCurved(withMargin);
        final curvStr = dew != null ? 'D(${dew.curvature.toStringAsFixed(2)})' : 'P';
        aligned = dew?.mat ?? warpDocument(raw, quad);

        // 3. Magic Color v3 + auto-rotation
        enhanced = enhanceDocument(
          aligned,
          filter: FilterType.magicColor,
          rotation: oriRes.clockwiseTurns,
        );
        final tag = rf.substring(13, 19);
        // ignore: avoid_print
        print('V1.0.3 $tag: $curvStr rot=${oriRes.clockwiseTurns * 90} (conf=${oriRes.confidence.toStringAsFixed(2)})');
        placeCell(r, 0, enhanced, '$tag v1.0.3 $curvStr r${oriRes.clockwiseTurns * 90}');
        placeCell(r, 1, csMat, '$tag CamScanner');
      } finally {
        enhanced?.dispose();
        aligned?.dispose();
        withMargin?.dispose();
        oriEnh?.dispose();
        oriScaled?.dispose();
        planar?.dispose();
        csMat.dispose();
        raw.dispose();
      }
    }

    encParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 90]);
    final (ok, encoded) = cv.imencode('.jpg', sheet, params: encParams);
    expect(ok, isTrue);
    File('tool/benchmark/out/final_v103_vs_camscanner.jpg').writeAsBytesSync(encoded);
  } finally {
    encParams?.dispose();
    sheet.dispose();
  }
}
