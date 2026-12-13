import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/scanner/geometry.dart';
import 'package:opencamscan/scanner/quad_tracker.dart';

void main() {
  group('sortCorners', () {
    test('orders shuffled rectangle corners as TL, TR, BR, BL', () {
      const tl = Offset(20, 30);
      const tr = Offset(180, 25);
      const br = Offset(190, 250);
      const bl = Offset(15, 240);

      final quad = sortCorners([br, tl, bl, tr]);
      expect(quad.tl, tl);
      expect(quad.tr, tr);
      expect(quad.br, br);
      expect(quad.bl, bl);
    });

    test('keeps all 4 corners distinct on an axis-aligned square', () {
      const pts = [
        Offset(100, 100),
        Offset(100, 0),
        Offset(0, 100),
        Offset(0, 0),
      ];
      final quad = sortCorners(pts);
      expect(quad.tl, const Offset(0, 0));
      expect(quad.tr, const Offset(100, 0));
      expect(quad.br, const Offset(100, 100));
      expect(quad.bl, const Offset(0, 100));
    });
  });

  group('Quad geometry & conversions', () {
    test('normalized <-> pixel conversion and scaling roundtrip', () {
      const norm = Quad(
        tl: Offset(0.1, 0.2),
        tr: Offset(0.9, 0.2),
        br: Offset(0.8, 0.8),
        bl: Offset(0.2, 0.8),
      );
      final px = norm.toPixels(1000, 500);
      expect(px.tl, const Offset(100, 100));
      expect(px.br, const Offset(800, 400));

      final back = px.toNormalized(1000, 500);
      expect(back.maxCornerDistance(norm), lessThan(1e-9));
    });

    test('area and interior angles for a rectangle', () {
      const rect = Quad(
        tl: Offset(10, 20),
        tr: Offset(110, 20),
        br: Offset(110, 220),
        bl: Offset(10, 220),
      );
      expect(rect.isConvex, isTrue);
      expect(rect.area, closeTo(20000.0, 1e-6));
      for (final a in rect.interiorAngles) {
        expect(a, closeTo(90.0, 1e-6));
      }
    });

    test('isConvex detects bow-tie and concave quads', () {
      const bowtie = Quad(
        tl: Offset(0, 0),
        tr: Offset(100, 100),
        br: Offset(100, 0),
        bl: Offset(0, 100),
      );
      expect(bowtie.isConvex, isFalse);

      const concave = Quad(
        tl: Offset(0, 0),
        tr: Offset(100, 0),
        br: Offset(30, 30),
        bl: Offset(0, 100),
      );
      expect(concave.isConvex, isFalse);
    });

    test('rotate90 maps normalized quad corners clockwise', () {
      const q = Quad(
        tl: Offset(0.1, 0.2),
        tr: Offset(0.8, 0.2),
        br: Offset(0.8, 0.7),
        bl: Offset(0.1, 0.7),
      );
      final r1 = q.rotate90(1, 1, 1);
      // Old BL (0.1, 0.7) -> (0.3, 0.1) = new TL
      expect(r1.tl.dx, closeTo(0.3, 1e-9));
      expect(r1.tl.dy, closeTo(0.1, 1e-9));
      expect(r1.br.dx, closeTo(0.8, 1e-9));
      expect(r1.br.dy, closeTo(0.8, 1e-9));

      final r4 = q.rotate90(4, 1, 1);
      expect(r4.maxCornerDistance(q), lessThan(1e-9));
    });

    test('JSON serialization roundtrip', () {
      final q = Quad.fullInset(0.08);
      final decoded = Quad.fromJson(q.toJson());
      expect(decoded, q);
    });
  });

  group('scoreQuad', () {
    test('rejects non-convex, tiny (<9%), and skewed (<45 deg) quads', () {
      const concave = Quad(
        tl: Offset(100, 100),
        tr: Offset(700, 100),
        br: Offset(300, 300),
        bl: Offset(100, 700),
      );
      expect(scoreQuad(concave, 1000, 1000), lessThan(0));

      const tiny = Quad(
        tl: Offset(100, 100),
        tr: Offset(300, 100),
        br: Offset(300, 300),
        bl: Offset(100, 300),
      );
      expect(scoreQuad(tiny, 1000, 1000), lessThan(0));

      const acute = Quad(
        tl: Offset(100, 100),
        tr: Offset(900, 100),
        br: Offset(350, 450),
        bl: Offset(250, 400),
      );
      final minAngle = acute.interiorAngles.reduce(math.min);
      expect(minAngle, lessThan(45.0));
      expect(scoreQuad(acute, 1000, 1000), lessThan(0));
    });

    test('prefers centered upright quad over edge-touching quad of equal area', () {
      const centered = Quad(
        tl: Offset(150, 150),
        tr: Offset(650, 150),
        br: Offset(650, 650),
        bl: Offset(150, 650),
      );
      const edgeTouching = Quad(
        tl: Offset(2, 2),
        tr: Offset(502, 2),
        br: Offset(502, 502),
        bl: Offset(2, 502),
      );
      expect(
        scoreQuad(centered, 1000, 1000),
        greaterThan(scoreQuad(edgeTouching, 1000, 1000)),
      );
    });

    test('rejects full-frame boundary artifact quads', () {
      const fullFrame = Quad(
        tl: Offset(0, 0),
        tr: Offset(1000, 0),
        br: Offset(1000, 1000),
        bl: Offset(0, 1000),
      );
      expect(scoreQuad(fullFrame, 1000, 1000), lessThan(0));

      const fourBorderLarge = Quad(
        tl: Offset(5, 5),
        tr: Offset(995, 5),
        br: Offset(995, 950),
        bl: Offset(5, 950),
      );
      expect(scoreQuad(fourBorderLarge, 1000, 1000), lessThan(0));
    });
  });

  group('QuadTracker & sensor mapping', () {
    test('smooths EMA, rejects outlier jumps until 3 frames agree, and clears after 6 misses', () {
      final tracker = QuadTracker();
      const base = Quad(
        tl: Offset(0.15, 0.15),
        tr: Offset(0.85, 0.15),
        br: Offset(0.85, 0.85),
        bl: Offset(0.15, 0.85),
      );
      expect(tracker.update(base), base);

      // Single large jump (>15% diag) is ignored.
      const jumped = Quad(
        tl: Offset(0.40, 0.40),
        tr: Offset(0.95, 0.40),
        br: Offset(0.95, 0.95),
        bl: Offset(0.40, 0.95),
      );
      expect(tracker.update(jumped), base);
      expect(tracker.update(jumped), base);
      // 3rd consecutive jump commits.
      final adopted = tracker.update(jumped);
      expect(adopted, isNotNull);
      expect(adopted!.maxCornerDistance(jumped), lessThan(0.01));

      // Cleared after 6 consecutive nulls.
      for (var i = 0; i < 5; i++) {
        expect(tracker.update(null), isNotNull);
      }
      expect(tracker.update(null), isNull);
    });

    test('triggers stability after 10 steady frames with cooldown', () {
      final tracker = QuadTracker();
      const q = Quad(
        tl: Offset(0.2, 0.2),
        tr: Offset(0.8, 0.2),
        br: Offset(0.8, 0.8),
        bl: Offset(0.2, 0.8),
      );
      for (var i = 0; i < 10; i++) {
        tracker.update(q);
      }
      expect(tracker.isStable, isTrue);
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);
      expect(tracker.canAutoCapture(t0), isTrue);
      tracker.markAutoCaptured(t0);
      expect(tracker.canAutoCapture(t0.add(const Duration(milliseconds: 500))), isFalse);

      for (var i = 0; i < 10; i++) {
        tracker.update(q);
      }
      expect(tracker.canAutoCapture(t0.add(const Duration(seconds: 2))), isTrue);
    });

    test('maps sensor quad 90deg clockwise and compacts strided Y plane', () {
      const sensor = Quad(
        tl: Offset(0.1, 0.2),
        tr: Offset(0.8, 0.2),
        br: Offset(0.8, 0.7),
        bl: Offset(0.1, 0.7),
      );
      final mapped = mapSensorQuadToPortrait(sensor, 90);
      expect(mapped.tl.dx, closeTo(0.3, 1e-9));
      expect(mapped.tl.dy, closeTo(0.1, 1e-9));

      // 3x2 image with stride=5
      final strided = Uint8List.fromList([
        1, 2, 3, 99, 99,
        4, 5, 6, 88, 88,
      ]);
      expect(extractCompactYPlane(strided, 3, 2, 5), [1, 2, 3, 4, 5, 6]);
    });

    test('subsamples strided multi-megapixel Y plane cleanly to <= 512px', () {
      const w = 1280;
      const h = 960;
      const stride = 1344;
      final buf = Uint8List(stride * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          buf[y * stride + x] = (x + y) & 0xFF;
        }
      }

      final sub = extractSubsampledYPlane(buf, w, h, stride, maxLongSide: 512);
      expect(sub.width, 640);
      expect(sub.height, 480);
      expect(sub.bytes.length, 640 * 480);
      // step = 1280 ~/ 512 = 2 -> (0,0) = 0, (1,0) maps to col 2 = 2
      expect(sub.bytes[0], 0);
      expect(sub.bytes[1], 2);
      expect(sub.bytes[sub.width], 2);

      // Small input keeps exact dimensions without downsampling.
      final small = extractSubsampledYPlane(
        Uint8List.fromList([10, 20, 99, 30, 40, 88]),
        2,
        2,
        3,
        maxLongSide: 512,
      );
      expect(small.width, 2);
      expect(small.height, 2);
      expect(small.bytes, [10, 20, 30, 40]);
    });
  });
}
