import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart' show BoardNode, polygonCorners, routeMiddle;

/// Dotted background that moves and scales with the board.
class GridPainter extends CustomPainter {
  GridPainter({required this.pan, required this.zoom, required this.color});

  final Offset pan;
  final double zoom;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    var step = 24 * zoom;
    while (step < 12) {
      step *= 4;
    }
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.max(1, 1.4 * math.min(zoom, 1.2))
      ..strokeCap = StrokeCap.round;
    final startX = pan.dx % step;
    final startY = pan.dy % step;
    final points = <Offset>[];
    for (var x = startX; x < size.width; x += step) {
      for (var y = startY; y < size.height; y += step) {
        points.add(Offset(x, y));
      }
    }
    canvas.drawPoints(PointMode.points, points, paint);
  }

  @override
  bool shouldRepaint(GridPainter old) =>
      old.pan != pan || old.zoom != zoom || old.color != color;
}

class EdgeGeometry {
  const EdgeGeometry({
    required this.id,
    required this.route,
    required this.label,
    required this.isRelation,
    required this.selected,
    this.color,
    this.faded = false,
    this.highlighted = false,
    this.labelAt,
    this.count = 1,
    this.dash,
    this.heads = (false, true),
    this.lineWidth,
  });

  /// One of [BoardEdge.dashKinds]; null: solid for a relation, dashed for
  /// any other.
  final String? dash;

  /// Arrowheads at its start and at its end.
  final (bool, bool) heads;

  /// Its own thickness at 100%, in board units; null: the usual.
  final double? lineWidth;

  /// Where its label goes, when not halfway along it (a stretch clear of
  /// the cards).
  final Offset? labelAt;

  final String id;

  /// It touches what is in focus (the card hovered or selected): drawn
  /// stronger, its label over the cards.
  final bool highlighted;

  /// The way it runs, on screen, from its start to the arrowhead.
  final List<Offset> route;
  final String? label;
  final bool isRelation;
  final bool selected;

  /// Its own colour, or its relation type's; null: the default.
  final Color? color;

  /// Drawn faint: it leads away from what is in focus.
  final bool faded;

  /// How many connectors it stands for: more than one when the connectors
  /// between two groups shown as tiles are drawn as one.
  final int count;

  /// How far [p] is from the connector.
  double distanceTo(Offset p) {
    var best = double.infinity;
    for (var i = 1; i < route.length; i++) {
      best = math.min(best, distanceToSegment(p, route[i - 1], route[i]));
    }
    return best;
  }

  Rect get bounds {
    var r = Rect.fromPoints(route.first, route.first);
    for (final p in route) {
      r = r.expandToInclude(Rect.fromPoints(p, p));
    }
    return r;
  }

  /// The point halfway along it.
  Offset get middle {
    final (x, y) = routeMiddle([for (final p in route) (p.dx, p.dy)]);
    return Offset(x, y);
  }
}

/// Point where the ray from [r]'s centre towards [toward] leaves [r].
Offset clipToRect(Rect r, Offset toward) {
  final c = r.center;
  final d = toward - c;
  if (d.distance < 0.001) return c;
  final sx = d.dx.abs() < 0.001 ? double.infinity : (r.width / 2) / d.dx.abs();
  final sy = d.dy.abs() < 0.001 ? double.infinity : (r.height / 2) / d.dy.abs();
  final s = math.min(sx, sy);
  return s >= 1 ? toward : c + d * s;
}

double distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (len2 == 0) return (p - a).distance;
  final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

class EdgePainter extends CustomPainter {
  EdgePainter({
    required this.edges,
    required this.zoom,
    required this.relationColor,
    required this.drawingColor,
    required this.selectedColor,
    required this.labelBackground,
    required this.labelStyle,
    this.casing,
    this.over = false,
    this.fadedAlpha = 0.3,
  });

  /// How much of its colour a faded connector keeps.
  final double fadedAlpha;

  /// The layer over the cards: only the labels of highlighted connectors.
  /// Otherwise the lines, and the labels of the rest where they fit.
  final bool over;

  final List<EdgeGeometry> edges;
  final double zoom;
  final Color relationColor;
  final Color drawingColor;
  final Color selectedColor;
  final Color labelBackground;
  final TextStyle labelStyle;

  /// Drawn under each line, a little wider, so crossing lines stay apart.
  final Color? casing;

  @override
  void paint(Canvas canvas, Size size) {
    // Lines and dashes are gathered per style and drawn in one call each:
    // a board with a hundred dashed connectors would otherwise issue
    // thousands of separate draws per frame.
    final view = (Offset.zero & size).inflate(40);
    final segments = <(Color, double), List<Offset>>{};
    final heads = <Color, Path>{};
    final labels = <(Offset, String, Color)>[];
    final scale = math.max(0.6, math.min(zoom, 1.4));
    // Faded ones first, so those in focus are drawn over them.
    final ordered = [...edges.where((e) => e.faded && !e.selected), ...edges.where((e) => !e.faded || e.selected)];
    for (final e in ordered) {
      final route = e.route;
      if (route.length < 2 || !e.bounds.inflate(12).overlaps(view)) continue;
      if (over && !(e.highlighted || e.selected)) continue;
      final base = e.selected
          ? selectedColor
          : e.color ??
                (e.isRelation ? relationColor : drawingColor);
      final color = e.faded && !e.selected
          ? base.withValues(alpha: base.a * fadedAlpha)
          : e.id.startsWith('bundle:')
          ? base.withValues(alpha: base.a * 0.55)
          : base;
      final own = e.lineWidth;
      final width = own != null
          ? math.max(1.0, own * zoom) + (e.selected ? 1.2 : e.highlighted ? 0.6 : 0)
          : (e.selected ? 3.4 : e.highlighted ? 3.0 : 2.3) * scale * (1 + math.log(e.count) / math.ln2 * 0.9);
      if (over) {
        if (e.label != null && e.label!.isNotEmpty) {
          labels.add((e.labelAt ?? e.middle, e.label!, e.selected ? selectedColor : base));
        }
        continue;
      }
      final points = segments.putIfAbsent((color, width), () => []);
      switch (e.dash ?? (e.isRelation ? 'solid' : 'dashed')) {
        case 'dashed':
          _dashed(points, route, 8 * zoom.clamp(0.5, 1.5), 6 * zoom.clamp(0.5, 1.5), view);
        case 'dotted':
          // Round caps turn very short dashes into dots.
          _dashed(points, route, 0.01, width * 2.2, view);
        default:
          for (var i = 1; i < route.length; i++) {
            points
              ..add(route[i - 1])
              ..add(route[i]);
          }
      }
      // A bundle of connectors has no one direction.
      if (e.count == 1) {
        final (atStart, atEnd) = e.heads;
        if (atEnd) _arrow(heads.putIfAbsent(color, Path.new), route, width);
        if (atStart) _arrow(heads.putIfAbsent(color, Path.new), route.reversed.toList(), width);
      }
      // A label goes where its line has room for it; those of the
      // connectors in focus are drawn over the cards instead.
      if (e.label != null &&
          e.label!.isNotEmpty &&
          (zoom > 0.3 || e.count > 1) &&
          !e.faded &&
          !e.highlighted &&
          !e.selected &&
          _gap(e) >= e.label!.length * 6.5 * scale + 28) {
        labels.add((e.middle, e.label!, base));
      }
    }
    if (casing case final under?) {
      for (final MapEntry(key: (color, width), value: points) in segments.entries) {
        if (color.a < 0.5) continue;
        canvas.drawPoints(
          PointMode.lines,
          points,
          Paint()
            ..color = under
            ..strokeWidth = width + 3 * scale
            ..strokeCap = StrokeCap.round,
        );
      }
    }
    for (final MapEntry(key: (color, width), value: points) in segments.entries) {
      canvas.drawPoints(
        PointMode.lines,
        points,
        Paint()
          ..color = color
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }
    for (final MapEntry(key: color, value: path) in heads.entries) {
      canvas.drawPath(path, Paint()..color = color);
    }
    for (final (at, text, color) in labels) {
      _label(canvas, at, text, color);
    }
  }

  /// How long [e]'s line is on screen, end to end.
  static double _gap(EdgeGeometry e) {
    var total = 0.0;
    for (var i = 1; i < e.route.length; i++) {
      total += (e.route[i] - e.route[i - 1]).distance;
    }
    return total;
  }

  /// Adds the dashes of [route] that fall within [view] to [points], as
  /// pairs of ends, the pattern running on across its bends.
  void _dashed(List<Offset> points, List<Offset> route, double dash, double gap, Rect view) =>
      dashRoute(points, route, dash, gap, view);

  /// The part of segment [a]–[b] inside [r], as fractions along it.
  static (double, double) _clip(Offset a, Offset b, Rect r) {
    var t0 = 0.0, t1 = 1.0;
    final d = b - a;
    bool edge(double p, double q) {
      if (p == 0) return q >= 0;
      final t = q / p;
      if (p < 0) {
        if (t > t1) return false;
        if (t > t0) t0 = t;
      } else {
        if (t < t0) return false;
        if (t < t1) t1 = t;
      }
      return true;
    }

    if (edge(-d.dx, a.dx - r.left) && edge(d.dx, r.right - a.dx) && edge(-d.dy, a.dy - r.top) && edge(d.dy, r.bottom - a.dy)) {
      return (t0, t1);
    }
    return (1, 0);
  }

  /// An arrowhead at the end of [route], pointing the way the route
  /// arrives (judged over its last stretch, so a curve's last short piece
  /// does not tilt it).
  void _arrow(Path path, List<Offset> route, double width) {
    final tip = route.last;
    final size = 11 * math.max(0.7, math.min(zoom, 1.4)) + width * 1.4;
    var from = route[route.length - 2];
    for (var i = route.length - 2; i >= 0; i--) {
      from = route[i];
      if ((tip - from).distance >= size) break;
    }
    final d = tip - from;
    if (d.distance < 2) return;
    final angle = math.atan2(d.dy, d.dx);
    path
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - size * math.cos(angle - 0.4), tip.dy - size * math.sin(angle - 0.4))
      ..lineTo(tip.dx - size * 0.72 * math.cos(angle), tip.dy - size * 0.72 * math.sin(angle))
      ..lineTo(tip.dx - size * math.cos(angle + 0.4), tip.dy - size * math.sin(angle + 0.4))
      ..close();
  }

  /// Laid-out labels, by text, colour and scale: a board shows the same
  /// few relation types many times, on every frame of a zoom.
  static final _labels = <(String, Color, double), TextPainter>{};

  void _label(Canvas canvas, Offset at, String text, Color color) {
    // Scale in steps of 0.05, so labels are laid out again only when it
    // shows.
    // Those in focus stay readable zoomed out.
    final scale = ((over ? zoom.clamp(0.9, 1.4) : zoom.clamp(0.6, 1.4)) * 20).round() / 20;
    if (_labels.length > 400) {
      for (final tp in _labels.values) {
        tp.dispose();
      }
      _labels.clear();
    }
    final tp = _labels.putIfAbsent(
      (text, color, scale),
      () => TextPainter(
        text: TextSpan(
          text: text,
          style: labelStyle.copyWith(fontSize: (labelStyle.fontSize ?? 12) * scale, color: color),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: 220 * scale),
    );
    final rect = Rect.fromCenter(center: at, width: tp.width + 12, height: tp.height + 6);
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2));
    canvas.drawRRect(shape, Paint()..color = labelBackground);
    canvas.drawRRect(
      shape,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    tp.paint(canvas, rect.topLeft + const Offset(6, 3));
  }

  @override
  bool shouldRepaint(EdgePainter old) => true;
}

/// Selection outlines, handles, marquee and the connector being drawn.
class OverlayPainter extends CustomPainter {
  OverlayPainter({
    required this.selected,
    required this.handlesFor,
    required this.marquee,
    required this.connectFrom,
    required this.connectTo,
    required this.connectTarget,
    required this.color,
    required this.surface,
    this.bends = const [],
    this.addBends = const [],
    this.ends = const [],
    this.groupBox,
    this.groupHandles = true,
  });

  /// A whole group picked: a dashed outline around it, with corners that
  /// scale it when [groupHandles].
  final Rect? groupBox;
  final bool groupHandles;

  /// A selected drawn line's two ends, which can be dragged.
  final List<Offset> ends;

  /// A selected connector's bends, and where a new one can be pulled out.
  final List<Offset> bends;
  final List<Offset> addBends;

  final List<Rect> selected;
  final Rect? handlesFor;
  final Rect? marquee;
  final Offset? connectFrom;
  final Offset? connectTo;
  final Rect? connectTarget;
  final Color color;
  final Color surface;

  static const handleSize = 9.0;
  static const connectOffset = 16.0;

  /// The corners a selected node resizes from: top left, top right,
  /// bottom right, bottom left.
  static List<Offset> corners(Rect r) => [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];

  /// The index in [corners] of the resize handle under [p], if any.
  static int? cornerAt(Rect r, Offset p) {
    final all = corners(r);
    for (var i = 0; i < all.length; i++) {
      if (Rect.fromCenter(center: all[i], width: handleSize + 6, height: handleSize + 6).contains(p)) return i;
    }
    return null;
  }

  static Offset connectHandle(Rect r) => r.centerRight + const Offset(connectOffset, 0);

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (final r in selected) {
      canvas.drawRRect(RRect.fromRectAndRadius(r.inflate(3), const Radius.circular(6)), outline);
    }
    if (groupBox case final g?) {
      canvas.drawPath(ShapePainter._dashedPath(Path()..addRect(g), 6, 4), outline);
      if (groupHandles) {
        final fill = Paint()..color = surface;
        for (final corner in corners(g)) {
          final handle = Rect.fromCenter(center: corner, width: handleSize, height: handleSize);
          canvas.drawRect(handle, fill);
          canvas.drawRect(handle, outline);
        }
      }
    }
    final h = handlesFor;
    if (h != null) {
      final fill = Paint()..color = surface;
      for (final corner in corners(h)) {
        final handle = Rect.fromCenter(center: corner, width: handleSize, height: handleSize);
        canvas.drawRect(handle, fill);
        canvas.drawRect(handle, outline);
      }
      final c = connectHandle(h);
      canvas.drawCircle(c, 6, fill);
      canvas.drawCircle(c, 6, outline);
      canvas.drawLine(c - const Offset(3, 0), c + const Offset(3, 0), outline..strokeWidth = 1.4);
      canvas.drawLine(c - const Offset(0, 3), c + const Offset(0, 3), outline);
    }
    if (bends.isNotEmpty || addBends.isNotEmpty) {
      final fill = Paint()..color = surface;
      final ring = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      for (final b in addBends) {
        canvas.drawCircle(b, 5, fill);
        canvas.drawCircle(b, 5, ring..color = color.withValues(alpha: 0.75));
        canvas.drawLine(b - const Offset(2.5, 0), b + const Offset(2.5, 0), ring);
        canvas.drawLine(b - const Offset(0, 2.5), b + const Offset(0, 2.5), ring);
      }
      for (final b in bends) {
        canvas.drawCircle(b, 6, Paint()..color = color);
        canvas.drawCircle(b, 6, ring..color = surface);
      }
    }
    for (final end in ends) {
      canvas.drawCircle(end, 6.5, Paint()..color = surface);
      canvas.drawCircle(
        end,
        6.5,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final m = marquee;
    if (m != null) {
      canvas.drawRect(m, Paint()..color = color.withValues(alpha: 0.08));
      canvas.drawRect(m, outline..strokeWidth = 1);
    }
    final from = connectFrom;
    final to = connectTo;
    if (from != null && to != null) {
      final target = connectTarget;
      if (target != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(target.inflate(4), const Radius.circular(7)),
          outline..strokeWidth = 2.2,
        );
      }
      canvas.drawLine(from, target == null ? to : clipToRect(target, from), outline..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(OverlayPainter old) => true;
}

/// Outline of a shape node, painted at world size.
class ShapePainter extends CustomPainter {
  ShapePainter({required this.shape, required this.fill, required this.stroke, this.width = 1.6, this.sides, this.dash});

  /// How the outline is drawn: `dashed`, `dotted`, or solid.
  final String? dash;

  /// A polygon's sides.
  final int? sides;

  /// The outline's thickness.
  final double width;

  final String shape;
  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    // The outline lies inside the box, whatever its thickness.
    final rect = (Offset.zero & size).deflate(width / 2);
    final fillPaint = Paint()..color = fill;
    final strokePaint = Paint()
      ..color = stroke
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width;
    final path = switch (shape) {
      'ellipse' => Path()..addOval(rect),
      'polygon' => Path()
        ..addPolygon([
          for (final (x, y) in polygonCorners(
            (left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom),
            sides ?? BoardNode.defaultSides,
          ))
            Offset(x, y),
        ], true),
      _ => Path()..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8))),
    };
    if (fill.a > 0) canvas.drawPath(path, fillPaint);
    switch (dash) {
      case 'dashed':
        canvas.drawPath(_dashedPath(path, math.max(6, width * 4), math.max(4, width * 2.5)), strokePaint);
      case 'dotted':
        // Round caps turn very short dashes into dots.
        strokePaint.strokeCap = StrokeCap.round;
        canvas.drawPath(_dashedPath(path, 0.01, math.max(4, width * 2.4)), strokePaint);
      default:
        canvas.drawPath(path, strokePaint);
    }
  }

  /// [path] as dashes [dash] long with [gap] between them, the pattern
  /// spread evenly round each closed outline.
  static Path _dashedPath(Path path, double dash, double gap) {
    final out = Path();
    for (final metric in path.computeMetrics()) {
      final cycles = math.max(1, (metric.length / (dash + gap)).round());
      final step = metric.length / cycles;
      final on = step * dash / (dash + gap);
      for (var i = 0; i < cycles; i++) {
        final start = i * step;
        out.addPath(metric.extractPath(start, start + math.max(on, 0.01)), Offset.zero);
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(ShapePainter old) =>
      old.shape != shape ||
      old.sides != sides ||
      old.dash != dash ||
      old.fill != fill ||
      old.stroke != stroke ||
      old.width != width;
}

/// Adds the dashes of [route] that fall within [view] to [points], as pairs
/// of ends, the pattern ([dash] on, [gap] off) running on across its bends.
/// Each dash is found from its index in the pattern, never by stepping
/// along in small increments, so rounding can't stall it.
@visibleForTesting
void dashRoute(List<Offset> points, List<Offset> route, double dash, double gap, Rect view) {
  final cycle = dash + gap;
  if (!(dash > 0) || !(gap >= 0) || !cycle.isFinite) return;
  // Where the pattern stands at the start of each stretch.
  var phase = 0.0;
  for (var i = 1; i < route.length; i++) {
    final a = route[i - 1], b = route[i];
    final len = (b - a).distance;
    if (!len.isFinite || len == 0) continue;
    final start = phase;
    phase = (phase + len) % cycle;
    final (t0, t1) = view.contains(a) && view.contains(b) ? (0.0, 1.0) : EdgePainter._clip(a, b, view);
    if (!(t0 < t1)) continue;
    final dir = (b - a) / len;
    // The visible part, in pattern coordinates.
    final s0 = start + t0 * len, s1 = start + t1 * len;
    final first = (s0 / cycle).floor(), last = (s1 / cycle).floor();
    // A screen holds a few hundred dashes; more means bad input.
    if (last - first > 20000) continue;
    for (var k = first; k <= last; k++) {
      final from = math.max(s0, k * cycle), to = math.min(s1, k * cycle + dash);
      if (to <= from) continue;
      points
        ..add(a + dir * (from - start))
        ..add(a + dir * (to - start));
    }
  }
}
