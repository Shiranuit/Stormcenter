import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:material_ui/material_ui.dart';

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
    required this.from,
    required this.to,
    required this.label,
    required this.isRelation,
    required this.selected,
    this.faded = false,
    this.count = 1,
  });

  final String id;
  final Rect from;
  final Rect to;
  final String? label;
  final bool isRelation;
  final bool selected;

  /// Drawn faint: it leads away from what is in focus.
  final bool faded;

  /// How many connectors it stands for: more than one when the connectors
  /// between two groups shown as tiles are drawn as one.
  final int count;

  /// Segment between the two rectangles' borders, along their centres.
  (Offset, Offset) get segment =>
      (clipToRect(from, to.center), clipToRect(to, from.center));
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
  });

  final List<EdgeGeometry> edges;
  final double zoom;
  final Color relationColor;
  final Color drawingColor;
  final Color selectedColor;
  final Color labelBackground;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    // Lines and dashes are gathered per style and drawn in one call each:
    // a board with a hundred dashed connectors would otherwise issue
    // thousands of separate draws per frame.
    final view = (Offset.zero & size).inflate(40);
    final segments = <(Color, double), List<Offset>>{};
    final heads = <Color, Path>{};
    final labels = <(Offset, String, Color)>[];
    for (final e in edges) {
      final (a, b) = e.segment;
      if (!Rect.fromPoints(a, b).inflate(12).overlaps(view)) continue;
      final base = e.selected
          ? selectedColor
          : e.isRelation
          ? relationColor
          : drawingColor;
      final color = e.faded && !e.selected
          ? base.withValues(alpha: base.a * 0.22)
          : e.id.startsWith('bundle:')
          ? base.withValues(alpha: base.a * 0.5)
          : base;
      final width = (e.selected ? 2.6 : 1.8) * math.max(0.6, math.min(zoom, 1.4)) * (1 + math.log(e.count) / math.ln2 * 0.9);
      final points = segments.putIfAbsent((color, width), () => []);
      if (e.isRelation) {
        points
          ..add(a)
          ..add(b);
      } else {
        _dashed(points, a, b, 7 * zoom.clamp(0.5, 1.5), 5 * zoom.clamp(0.5, 1.5), view);
      }
      // A bundle of connectors has no one direction.
      if (e.count == 1) _arrow(heads.putIfAbsent(color, Path.new), a, b);
      if (e.label != null && e.label!.isNotEmpty && (zoom > 0.3 || e.count > 1) && !e.faded) {
        labels.add(((a + b) / 2, e.label!, color));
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

  /// Adds the dashes of the line from [a] to [b] that fall within [view]
  /// to [points], as pairs of ends.
  void _dashed(List<Offset> points, Offset a, Offset b, double dash, double gap, Rect view) {
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    // Only the stretch of the line inside the view gets dashes.
    var from = 0.0, to = total;
    if (!view.contains(a) || !view.contains(b)) {
      final (t0, t1) = _clip(a, b, view);
      if (t0 >= t1) return;
      from = (t0 * total / (dash + gap)).floor() * (dash + gap);
      to = t1 * total;
    }
    for (var d = from; d < to; d += dash + gap) {
      points
        ..add(a + dir * d)
        ..add(a + dir * math.min(d + dash, total));
    }
  }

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

  void _arrow(Path path, Offset a, Offset b) {
    final d = b - a;
    if (d.distance < 4) return;
    final angle = math.atan2(d.dy, d.dx);
    final size = 9 * math.max(0.7, math.min(zoom, 1.4));
    path
      ..moveTo(b.dx, b.dy)
      ..lineTo(b.dx - size * math.cos(angle - 0.42), b.dy - size * math.sin(angle - 0.42))
      ..lineTo(b.dx - size * math.cos(angle + 0.42), b.dy - size * math.sin(angle + 0.42))
      ..close();
  }

  /// Laid-out labels, by text, colour and scale: a board shows the same
  /// few relation types many times, on every frame of a zoom.
  static final _labels = <(String, Color, double), TextPainter>{};

  void _label(Canvas canvas, Offset at, String text, Color color) {
    // Scale in steps of 0.05, so labels are laid out again only when it
    // shows.
    final scale = (zoom.clamp(0.6, 1.4) * 20).round() / 20;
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
    final rect = Rect.fromCenter(center: at, width: tp.width + 10, height: tp.height + 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      Paint()..color = labelBackground,
    );
    tp.paint(canvas, rect.topLeft + const Offset(5, 2));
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
  });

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

  static Rect resizeHandle(Rect r) =>
      Rect.fromCenter(center: r.bottomRight, width: handleSize + 4, height: handleSize + 4);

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
    final h = handlesFor;
    if (h != null) {
      final fill = Paint()..color = surface;
      final handle = Rect.fromCenter(center: h.bottomRight, width: handleSize, height: handleSize);
      canvas.drawRect(handle, fill);
      canvas.drawRect(handle, outline);
      final c = connectHandle(h);
      canvas.drawCircle(c, 6, fill);
      canvas.drawCircle(c, 6, outline);
      canvas.drawLine(c - const Offset(3, 0), c + const Offset(3, 0), outline..strokeWidth = 1.4);
      canvas.drawLine(c - const Offset(0, 3), c + const Offset(0, 3), outline);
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
  ShapePainter({required this.shape, required this.fill, required this.stroke});

  final String shape;
  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final fillPaint = Paint()..color = fill;
    final strokePaint = Paint()
      ..color = stroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    switch (shape) {
      case 'ellipse':
        canvas.drawOval(rect.deflate(1), fillPaint);
        canvas.drawOval(rect.deflate(1), strokePaint);
      case 'diamond':
        final path = Path()
          ..moveTo(rect.center.dx, rect.top + 1)
          ..lineTo(rect.right - 1, rect.center.dy)
          ..lineTo(rect.center.dx, rect.bottom - 1)
          ..lineTo(rect.left + 1, rect.center.dy)
          ..close();
        canvas.drawPath(path, fillPaint);
        canvas.drawPath(path, strokePaint);
      default:
        final r = RRect.fromRectAndRadius(rect.deflate(1), const Radius.circular(8));
        canvas.drawRRect(r, fillPaint);
        canvas.drawRRect(r, strokePaint);
    }
  }

  @override
  bool shouldRepaint(ShapePainter old) =>
      old.shape != shape || old.fill != fill || old.stroke != stroke;
}
