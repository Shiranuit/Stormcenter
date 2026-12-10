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
  });

  final String id;
  final Rect from;
  final Rect to;
  final String? label;
  final bool isRelation;
  final bool selected;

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
    for (final e in edges) {
      final (a, b) = e.segment;
      final color = e.selected
          ? selectedColor
          : e.isRelation
          ? relationColor
          : drawingColor;
      final width = (e.selected ? 2.6 : 1.8) * math.max(0.6, math.min(zoom, 1.4));
      final paint = Paint()
        ..color = color
        ..strokeWidth = width
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      if (e.isRelation) {
        canvas.drawLine(a, b, paint);
      } else {
        _dashed(canvas, a, b, paint, 7 * zoom.clamp(0.5, 1.5), 5 * zoom.clamp(0.5, 1.5));
      }
      _arrow(canvas, a, b, color, width);
      if (e.label != null && e.label!.isNotEmpty && zoom > 0.3) {
        _label(canvas, (a + b) / 2, e.label!, color);
      }
    }
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint paint, double dash, double gap) {
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    var d = 0.0;
    while (d < total) {
      final end = math.min(d + dash, total);
      canvas.drawLine(a + dir * d, a + dir * end, paint);
      d = end + gap;
    }
  }

  void _arrow(Canvas canvas, Offset a, Offset b, Color color, double width) {
    final d = b - a;
    if (d.distance < 4) return;
    final angle = math.atan2(d.dy, d.dx);
    final size = 9 * math.max(0.7, math.min(zoom, 1.4));
    final path = Path()
      ..moveTo(b.dx, b.dy)
      ..lineTo(b.dx - size * math.cos(angle - 0.42), b.dy - size * math.sin(angle - 0.42))
      ..lineTo(b.dx - size * math.cos(angle + 0.42), b.dy - size * math.sin(angle + 0.42))
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _label(Canvas canvas, Offset at, String text, Color color) {
    final style = labelStyle.copyWith(
      fontSize: (labelStyle.fontSize ?? 12) * zoom.clamp(0.6, 1.4),
      color: color,
    );
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: 220 * zoom.clamp(0.6, 1.4));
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
