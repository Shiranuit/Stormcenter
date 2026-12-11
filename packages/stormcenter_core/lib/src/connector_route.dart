import 'dart:math' as math;

import 'board.dart';

/// The way a connector runs from box [from] to box [to], as a polyline in
/// the boxes' units: from [from]'s border to [to]'s, through [points].
/// [curved]: a smooth curve (leaving and entering square to the sides it
/// crosses, or through the points as a Catmull-Rom spline); else straight
/// lines. Curves are sampled finely enough to draw as lines.
List<BoardPoint> connectorRoute(Box from, Box to, {List<BoardPoint> points = const [], bool curved = true}) {
  final start = clipToBox(from, points.isEmpty ? centreOf(to) : points.first);
  final end = clipToBox(to, points.isEmpty ? centreOf(from) : points.last);
  if (!curved) return [start, ...points, end];
  if (points.isEmpty) {
    final d = _dist(start, end);
    if (d < 1) return [start, end];
    final k = (d * 0.4).clamp(24.0, 320.0);
    final (nx0, ny0) = _sideNormal(from, start);
    final (nx1, ny1) = _sideNormal(to, end);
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
