import 'dart:math' as math;

import 'board.dart';

/// The way a connector runs from box [from] to box [to], as a polyline in
/// the boxes' units: from [from]'s border to [to]'s, through [points].
/// [fromShape] and [toShape] name the outline drawn in each box (`ellipse`,
/// `polygon:N` for N sides, or `diamond` and `triangle`, polygons of 4 and
/// 3; anything else is the box itself, see [Board.outlineOf]), so the
/// connector stops where the outline is, not at the box around it.
/// [curved]: a smooth curve (leaving and entering square to the outline
/// it crosses, or through the points as a Catmull-Rom spline); else
/// straight lines. Curves are sampled finely enough to draw as lines.
List<BoardPoint> connectorRoute(
  Box from,
  Box to, {
  List<BoardPoint> points = const [],
  bool curved = true,
  String? fromShape,
  String? toShape,
}) {
  final start = clipToOutline(from, points.isEmpty ? centreOf(to) : points.first, fromShape);
  final end = clipToOutline(to, points.isEmpty ? centreOf(from) : points.last, toShape);
  if (!curved) return [start, ...points, end];
  if (points.isEmpty) {
    final d = _dist(start, end);
    if (d < 1) return [start, end];
    final k = (d * 0.4).clamp(24.0, 320.0);
    // A free end (a point) has no side to leave square to: it heads for
    // the other end.
    final toward = ((end.$1 - start.$1) / d, (end.$2 - start.$2) / d);
    final (nx0, ny0) = _isPoint(from) ? toward : _outlineNormal(from, start, fromShape);
    final (nx1, ny1) = _isPoint(to) ? (-toward.$1, -toward.$2) : _outlineNormal(to, end, toShape);
    final c0 = (start.$1 + nx0 * k, start.$2 + ny0 * k);
    final c1 = (end.$1 + nx1 * k, end.$2 + ny1 * k);
    return _bezier(start, c0, c1, end, _steps(d));
  }
  // Through the points: a Catmull-Rom spline, with the ends mirrored.
  final all = [start, ...points, end];
  final out = <BoardPoint>[start];
  for (var i = 0; i < all.length - 1; i++) {
    final p0 = i == 0 ? _mirror(all[1], all[0]) : all[i - 1];
    final p1 = all[i], p2 = all[i + 1];
    final p3 = i + 2 < all.length ? all[i + 2] : _mirror(all[i], all[i + 1]);
    final n = _steps(_dist(p1, p2));
    for (var s = 1; s <= n; s++) {
      final t = s / n, t2 = t * t, t3 = t2 * t;
      double at(double a, double b, double c, double d) =>
          0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3);
      out.add((at(p0.$1, p1.$1, p2.$1, p3.$1), at(p0.$2, p1.$2, p2.$2, p3.$2)));
    }
  }
  return out;
}

/// The point halfway along [route], by length.
BoardPoint routeMiddle(List<BoardPoint> route) {
  if (route.length == 1) return route.first;
  var total = 0.0;
  for (var i = 1; i < route.length; i++) {
    total += _dist(route[i - 1], route[i]);
  }
  var left = total / 2;
  for (var i = 1; i < route.length; i++) {
    final d = _dist(route[i - 1], route[i]);
    if (d >= left && d > 0) {
      final t = left / d;
      return (route[i - 1].$1 + (route[i].$1 - route[i - 1].$1) * t, route[i - 1].$2 + (route[i].$2 - route[i - 1].$2) * t);
    }
    left -= d;
  }
  return route.last;
}

bool _isPoint(Box b) => b.right - b.left < 0.001 && b.bottom - b.top < 0.001;

BoardPoint centreOf(Box b) => ((b.left + b.right) / 2, (b.top + b.bottom) / 2);

/// Where the ray from [b]'s centre towards [toward] leaves [b] ([toward]
/// itself when it is inside).
BoardPoint clipToBox(Box b, BoardPoint toward) {
  final (cx, cy) = centreOf(b);
  final dx = toward.$1 - cx, dy = toward.$2 - cy;
  if (dx.abs() < 0.001 && dy.abs() < 0.001) return (cx, cy);
  final sx = dx.abs() < 0.001 ? double.infinity : ((b.right - b.left) / 2) / dx.abs();
  final sy = dy.abs() < 0.001 ? double.infinity : ((b.bottom - b.top) / 2) / dy.abs();
  final s = math.min(sx, sy);
  return s >= 1 ? toward : (cx + dx * s, cy + dy * s);
}

/// Where the ray from [b]'s centre towards [toward] leaves the outline
/// [shape] drawn in [b] ([toward] itself when it is inside).
BoardPoint clipToOutline(Box b, BoardPoint toward, String? shape) {
  final corners = _corners(b, shape);
  if (corners == null && shape != 'ellipse') return clipToBox(b, toward);
  final (cx, cy) = centreOf(b);
  final dx = toward.$1 - cx, dy = toward.$2 - cy;
  if (dx.abs() < 0.001 && dy.abs() < 0.001) return (cx, cy);
  double s;
  if (corners == null) {
    // An ellipse: (x/a)² + (y/b)² = 1 along the ray.
    final a = (b.right - b.left) / 2, h = (b.bottom - b.top) / 2;
    if (a <= 0 || h <= 0) return clipToBox(b, toward);
    s = 1 / math.sqrt(math.pow(dx / a, 2) + math.pow(dy / h, 2));
  } else {
    s = double.infinity;
    for (var i = 0; i < corners.length; i++) {
      final p = corners[i], q = corners[(i + 1) % corners.length];
      // Centre + s·d = p + t·(q − p), with 0 ≤ t ≤ 1.
      final ex = q.$1 - p.$1, ey = q.$2 - p.$2;
      final den = dx * ey - dy * ex;
      if (den.abs() < 1e-9) continue;
      final t = ((p.$1 - cx) * dy - (p.$2 - cy) * dx) / den;
      final u = ((p.$1 - cx) * ey - (p.$2 - cy) * ex) / den;
      if (t >= -1e-9 && t <= 1 + 1e-9 && u > 0) s = math.min(s, u);
    }
    if (!s.isFinite) return clipToBox(b, toward);
  }
  return s >= 1 ? toward : (cx + dx * s, cy + dy * s);
}

/// The corners of polygon outline [shape] in [b], clockwise; null for a
/// box or an ellipse.
List<BoardPoint>? _corners(Box b, String? shape) {
  final sides = switch (shape) {
    'diamond' => 4,
    'triangle' => 3,
    final String s when s.startsWith('polygon:') => int.tryParse(s.substring(8)),
    _ => null,
  };
  return sides == null ? null : polygonCorners(b, sides);
}

/// The corners of a polygon of [sides] sides drawn in [b], clockwise from
/// the top middle: a regular polygon stretched to fill [b] (3, a triangle
/// on its base; 4, a diamond).
List<BoardPoint> polygonCorners(Box b, int sides) {
  final n = sides.clamp(BoardNode.minSides, BoardNode.maxSides);
  final unit = [
    for (var i = 0; i < n; i++) (math.cos(-math.pi / 2 + 2 * math.pi * i / n), math.sin(-math.pi / 2 + 2 * math.pi * i / n)),
  ];
  final xs = unit.map((p) => p.$1), ys = unit.map((p) => p.$2);
  final left = xs.reduce(math.min), right = xs.reduce(math.max);
  final top = ys.reduce(math.min), bottom = ys.reduce(math.max);
  // Rounded off float noise: the top corner is exactly the middle.
  double lerp(double a, double b, double t) => ((a + (b - a) * t) * 1e9).roundToDouble() / 1e9;
  return [
    for (final (x, y) in unit)
      (lerp(b.left, b.right, (x - left) / (right - left)), lerp(b.top, b.bottom, (y - top) / (bottom - top))),
  ];
}

/// The outward direction of outline [shape] in [b] at [p], a point on it.
BoardPoint _outlineNormal(Box b, BoardPoint p, String? shape) {
  if (shape == 'ellipse') {
    final (cx, cy) = centreOf(b);
    final a = (b.right - b.left) / 2, h = (b.bottom - b.top) / 2;
    if (a > 0 && h > 0) {
      final nx = (p.$1 - cx) / (a * a), ny = (p.$2 - cy) / (h * h);
      final l = math.sqrt(nx * nx + ny * ny);
      if (l > 0) return (nx / l, ny / l);
    }
  }
  final corners = _corners(b, shape);
  if (corners == null) return _sideNormal(b, p);
  // The side nearest to [p], turned outward (the corners run clockwise).
  var best = double.infinity;
  var normal = (0.0, -1.0);
  for (var i = 0; i < corners.length; i++) {
    final a = corners[i], c = corners[(i + 1) % corners.length];
    final ex = c.$1 - a.$1, ey = c.$2 - a.$2;
    final l = math.sqrt(ex * ex + ey * ey);
    if (l == 0) continue;
    final t = (((p.$1 - a.$1) * ex + (p.$2 - a.$2) * ey) / (l * l)).clamp(0.0, 1.0);
    final d = _dist(p, (a.$1 + ex * t, a.$2 + ey * t));
    if (d < best) {
      best = d;
      normal = (ey / l, -ex / l);
    }
  }
  return normal;
}

/// The outward direction of the side of [b] that [p] lies on.
BoardPoint _sideNormal(Box b, BoardPoint p) {
  final d = [
    ((p.$1 - b.left).abs(), (-1.0, 0.0)),
    ((p.$1 - b.right).abs(), (1.0, 0.0)),
    ((p.$2 - b.top).abs(), (0.0, -1.0)),
    ((p.$2 - b.bottom).abs(), (0.0, 1.0)),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return d.first.$2;
}

List<BoardPoint> _bezier(BoardPoint a, BoardPoint b, BoardPoint c, BoardPoint d, int n) => [
  for (var s = 0; s <= n; s++)
    () {
      final t = s / n, u = 1 - t;
      final w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t;
      return (
        w0 * a.$1 + w1 * b.$1 + w2 * c.$1 + w3 * d.$1,
        w0 * a.$2 + w1 * b.$2 + w2 * c.$2 + w3 * d.$2,
      );
    }(),
];

int _steps(double length) => (length / 24).clamp(6, 40).round();

BoardPoint _mirror(BoardPoint about, BoardPoint p) => (2 * p.$1 - about.$1, 2 * p.$2 - about.$2);

double _dist(BoardPoint a, BoardPoint b) => math.sqrt(math.pow(a.$1 - b.$1, 2) + math.pow(a.$2 - b.$2, 2));
