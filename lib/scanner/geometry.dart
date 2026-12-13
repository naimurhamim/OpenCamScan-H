import 'dart:math' as math;
import 'dart:ui';

/// Ordered 4-point quadrilateral: [tl, tr, br, bl].
class Quad {
  const Quad({
    required this.tl,
    required this.tr,
    required this.br,
    required this.bl,
  });

  factory Quad.fromPoints(List<Offset> orderedPoints) {
    assert(orderedPoints.length == 4);
    return Quad(
      tl: orderedPoints[0],
      tr: orderedPoints[1],
      br: orderedPoints[2],
      bl: orderedPoints[3],
    );
  }

  /// Normalized fallback quad inset from the image frame edges.
  factory Quad.fullInset([double inset = 0.05]) {
    final lo = inset.clamp(0.0, 0.45);
    final hi = 1.0 - lo;
    return Quad(
      tl: Offset(lo, lo),
      tr: Offset(hi, lo),
      br: Offset(hi, hi),
      bl: Offset(lo, hi),
    );
  }

  factory Quad.fromJson(List<dynamic> coords) {
    if (coords.length != 8) {
      throw ArgumentError.value(coords, 'coords', 'Expected 8 numeric coordinates');
    }
    double d(int i) => (coords[i] as num).toDouble();
    return Quad(
      tl: Offset(d(0), d(1)),
      tr: Offset(d(2), d(3)),
      br: Offset(d(4), d(5)),
      bl: Offset(d(6), d(7)),
    );
  }

  final Offset tl;
  final Offset tr;
  final Offset br;
  final Offset bl;

  List<Offset> get points => [tl, tr, br, bl];

  List<double> toJson() => [
        tl.dx,
        tl.dy,
        tr.dx,
        tr.dy,
        br.dx,
        br.dy,
        bl.dx,
        bl.dy,
      ];

  /// Converts a normalized [0..1] quad into pixel coordinates of a [w] x [h] image.
  Quad toPixels(double w, double h) => scale(w, h);

  /// Converts a pixel-space quad into normalized [0..1] coordinates.
  Quad toNormalized(double w, double h) {
    if (w <= 0 || h <= 0) return this;
    return scale(1.0 / w, 1.0 / h);
  }

  Quad scale(double sx, double sy) => Quad(
        tl: Offset(tl.dx * sx, tl.dy * sy),
        tr: Offset(tr.dx * sx, tr.dy * sy),
        br: Offset(br.dx * sx, br.dy * sy),
        bl: Offset(bl.dx * sx, bl.dy * sy),
      );

  Quad clamped({double minX = 0, double minY = 0, double maxX = 1, double maxY = 1}) {
    Offset clampPt(Offset p) => Offset(
          p.dx.clamp(minX, maxX).toDouble(),
          p.dy.clamp(minY, maxY).toDouble(),
        );
    return Quad(
      tl: clampPt(tl),
      tr: clampPt(tr),
      br: clampPt(br),
      bl: clampPt(bl),
    );
  }

  /// Rotates this quad by [k] clockwise 90-degree turns inside a [w] x [h] box.
  /// Pass `w = 1, h = 1` for normalized quads.
  Quad rotate90(int k, double w, double h) {
    final turns = ((k % 4) + 4) % 4;
    if (turns == 0) return this;

    Offset rotatePoint(Offset p) {
      var x = p.dx;
      var y = p.dy;
      var curW = w;
      var curH = h;
      for (var i = 0; i < turns; i++) {
        final nx = curH - y;
        final ny = x;
        x = nx;
        y = ny;
        final nextW = curH;
        curH = curW;
        curW = nextW;
      }
      return Offset(x, y);
    }

    return sortCorners([
      rotatePoint(tl),
      rotatePoint(tr),
      rotatePoint(br),
      rotatePoint(bl),
    ]);
  }

  /// Shoelace polygon area.
  double get area {
    final pts = points;
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      sum += a.dx * b.dy - b.dx * a.dy;
    }
    return sum.abs() * 0.5;
  }

  /// True if the 4 vertices form a strictly non-degenerate convex quadrilateral.
  bool get isConvex {
    final pts = points;
    var sign = 0;
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      final c = pts[(i + 2) % 4];
      final abx = b.dx - a.dx;
      final aby = b.dy - a.dy;
      final bcx = c.dx - b.dx;
      final bcy = c.dy - b.dy;
      final cross = abx * bcy - aby * bcx;
      if (cross.abs() < 1e-6) return false;
      final s = cross > 0 ? 1 : -1;
      if (sign == 0) {
        sign = s;
      } else if (sign != s) {
        return false;
      }
    }
    return true;
  }

  /// Interior angles at [tl, tr, br, bl] in degrees.
  List<double> get interiorAngles {
    final pts = points;
    final angles = <double>[];
    for (var i = 0; i < 4; i++) {
      final prev = pts[(i + 3) % 4];
      final curr = pts[i];
      final next = pts[(i + 1) % 4];
      final v1 = prev - curr;
      final v2 = next - curr;
      final len = v1.distance * v2.distance;
      if (len < 1e-9) {
        angles.add(0);
        continue;
      }
      final dot = v1.dx * v2.dx + v1.dy * v2.dy;
      final cosAngle = (dot / len).clamp(-1.0, 1.0);
      angles.add(math.acos(cosAngle) * 180.0 / math.pi);
    }
    return angles;
  }

  double maxCornerDistance(Quad other) {
    final a = points;
    final b = other.points;
    var maxDist = 0.0;
    for (var i = 0; i < 4; i++) {
      final d = (a[i] - b[i]).distance;
      if (d > maxDist) maxDist = d;
    }
    return maxDist;
  }

  Quad lerpTo(Quad target, double t) {
    final factor = t.clamp(0.0, 1.0);
    return Quad(
      tl: Offset.lerp(tl, target.tl, factor)!,
      tr: Offset.lerp(tr, target.tr, factor)!,
      br: Offset.lerp(br, target.br, factor)!,
      bl: Offset.lerp(bl, target.bl, factor)!,
    );
  }

  Quad copyWithCorner(int index, Offset value) {
    return switch (index) {
      0 => Quad(tl: value, tr: tr, br: br, bl: bl),
      1 => Quad(tl: tl, tr: value, br: br, bl: bl),
      2 => Quad(tl: tl, tr: tr, br: value, bl: bl),
      3 => Quad(tl: tl, tr: tr, br: br, bl: value),
      _ => throw RangeError.index(index, points, 'index', null, 4),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Quad &&
          tl == other.tl &&
          tr == other.tr &&
          br == other.br &&
          bl == other.bl;

  @override
  int get hashCode => Object.hash(tl, tr, br, bl);

  @override
  String toString() => 'Quad(tl: $tl, tr: $tr, br: $br, bl: $bl)';
}

/// Orders 4 unordered corners as TL, TR, BR, BL using sum/difference metrics
/// while guaranteeing all 4 input vertices remain distinct.
Quad sortCorners(List<Offset> points) {
  if (points.length != 4) {
    throw ArgumentError.value(points, 'points', 'Expected exactly 4 points');
  }

  final remaining = List<Offset>.from(points);

  int indexOfExtreme(List<Offset> list, double Function(Offset p) metric,
      {required bool pickMin}) {
    var bestIdx = 0;
    var bestVal = metric(list[0]);
    for (var i = 1; i < list.length; i++) {
      final v = metric(list[i]);
      if (pickMin ? v < bestVal : v > bestVal) {
        bestVal = v;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  final tl = remaining.removeAt(
    indexOfExtreme(remaining, (p) => p.dx + p.dy, pickMin: true),
  );
  final br = remaining.removeAt(
    indexOfExtreme(remaining, (p) => p.dx + p.dy, pickMin: false),
  );
  final tr = remaining.removeAt(
    indexOfExtreme(remaining, (p) => p.dy - p.dx, pickMin: true),
  );
  final bl = remaining.single;

  return Quad(tl: tl, tr: tr, br: br, bl: bl);
}

/// Scores a candidate quad within a [w] x [h] frame.
/// Returns a negative value when rejected (non-convex, < 15% area, or acute/obtuse outside 45°–135°).
double scoreQuad(Quad quad, double w, double h) {
  if (w <= 0 || h <= 0 || !quad.isConvex) return -1.0;

  final frameArea = w * h;
  final areaRatio = (quad.area / frameArea).clamp(0.0, 1.0);
  if (areaRatio < 0.15) return -1.0;

  final angles = quad.interiorAngles;
  var sumDeviation = 0.0;
  for (final angle in angles) {
    if (angle < 45.0 || angle > 135.0) return -1.0;
    sumDeviation += (angle - 90.0).abs();
  }
  final angleScore = (1.0 - (sumDeviation / 4.0) / 45.0).clamp(0.0, 1.0);

  final marginX = 0.01 * w;
  final marginY = 0.01 * h;
  var borderHits = 0;
  for (final pt in quad.points) {
    if (pt.dx <= marginX ||
        pt.dx >= w - marginX ||
        pt.dy <= marginY ||
        pt.dy >= h - marginY) {
      borderHits++;
    }
  }
  if (areaRatio > 0.93 || (borderHits == 4 && areaRatio > 0.85)) {
    return -1.0;
  }
  final borderPenalty = borderHits / 4.0;

  return 0.5 * areaRatio + 0.3 * angleScore + 0.2 * (1.0 - borderPenalty);
}
