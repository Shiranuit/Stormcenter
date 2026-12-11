import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'board.dart';
import 'connector_route.dart';
import 'model.dart';
import 'project.dart';
import 'schema.dart';

/// A picture of part of a whiteboard, drawn without the app: where its
/// cards, frames and connectors lie, their titles, and a coordinate grid.
/// [left], [top] and [scale] (pixels per board unit) map it back to the
/// board.
class BoardSnapshot {
  const BoardSnapshot({
    required this.png,
    required this.left,
    required this.top,
    required this.scale,
    required this.width,
    required this.height,
    required this.gridStep,
  });

  final Uint8List png;
  final double left;
  final double top;
  final double scale;
  final int width;
  final int height;

  /// Board units between grid lines.
  final double gridStep;

  double get right => left + width / scale;
  double get bottom => top + height / scale;
}

/// Stroke colours of the [boardColors] names, for connectors.
const boardStrokeColors = {
  'yellow': '#D4A017',
  'orange': '#E8833A',
  'pink': '#D8578C',
  'purple': '#7E57C2',
  'blue': '#3A9AD9',
  'green': '#2E9A5C',
  'gray': '#8A8A85',
};

/// The colour a connector of relation [type] is drawn in, as `#rrggbb`.
String relationTypeColor(String type) => switch (type) {
  'related' => '#8A94A6',
  'expands' => '#3A9AD9',
  'questions' => '#D4A017',
  'shapes' => '#2E9A5C',
  'contradicts' => '#D9534F',
  'depends-on' => '#7E57C2',
  'alternative-to' => '#E8833A',
  'example-of' => '#26A69A',
  'highlights' => '#D8578C',
  _ => _hashed(type),
};

String _hashed(String s) {
  const palette = ['#B85BB5', '#3F6FD8', '#7CB342', '#8D7B6B', '#26A69A', '#D9534F'];
  var hash = 0x811c9dc5;
  for (final unit in s.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return palette[hash % palette.length];
}

/// The colour connector [e] is drawn in, as `#rrggbb`, or null for the
/// plain drawing colour: its own, else its relation's type's.
String? connectorColor(Project project, BoardEdge e) {
  if (e.color case final c?) return boardStrokeColors[c] ?? c;
  final r = e.relation == null ? null : project.relation(e.relation!);
  return r == null ? null : relationTypeColor(r.type);
}

const _tagPalette = [
  '#D9534F', '#E8833A', '#D4A017', '#7CB342', '#2E9A5C', '#26A69A',
  '#3A9AD9', '#3F6FD8', '#7E57C2', '#B85BB5', '#D8578C', '#8D7B6B',
];

/// The colour of [a]'s card accent, as the app picks it: its first tag's,
/// else that of its first choice value with a colour.
String? _accent(Project project, Artifact a) {
  if (a.tags.firstOrNull case final t?) {
    if (project.tagColors[t] case final c?) return c;
    var hash = 0x811c9dc5;
    for (final unit in t.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return _tagPalette[hash % _tagPalette.length];
  }
  for (final f in project.schema.fieldsFor(a.type)) {
    final v = a.fields[f.key];
    for (final value in v is List ? v : [?v]) {
      if (f.options.where((o) => o.value == '$value').firstOrNull?.color case final c?) return c;
    }
  }
  return null;
}

/// Draws board [boardId]: the part around nodes [around] (frames with
/// what they hold), else [region], else all of it, [width] pixels wide (a
/// tall part is made narrower to stay under [maxHeight]). With [ids], each
/// node and connector is marked with its id.
/// Below this many pixels a board unit, a snapshot is an overview: a card's
/// text would not be readable, so cards are drawn as blocks and frames are
/// labelled with what they hold.
const overviewScale = 0.3;

BoardSnapshot renderBoardSnapshot(
  Project project,
  String boardId, {
  Iterable<String>? around,
  Box? region,
  int width = 1400,
  int maxHeight = 2000,
  bool ids = true,
}) {
  _addMissingGlyphs();
  final board = project.readBoard(boardId);
  Box? bounds(Iterable<BoardNode> nodes) {
    Box? b;
    for (final n in nodes) {
      b = b == null
          ? Board.boxOf(n)
          : (
              left: math.min(b.left, n.x),
              top: math.min(b.top, n.y),
              right: math.max(b.right, n.x + n.w),
              bottom: math.max(b.bottom, n.y + n.h),
            );
    }
    return b;
  }

  Box? area = region;
  if (around != null && around.isNotEmpty) {
    final picked = <BoardNode>[];
    for (final id in around) {
      final n = board.node(id) ?? (throw ProjectException('No node "$id" on this board'));
      picked.add(n);
      if (n.type == BoardNodeType.frame) picked.addAll(board.inside(n));
    }
    area = _grow(bounds(picked)!, 80);
  }
  area ??= board.nodes.isEmpty ? (left: 0.0, top: 0.0, right: 1600.0, bottom: 1000.0) : _grow(bounds(board.nodes)!, 80);
  final aw = math.max(area.right - area.left, 50.0), ah = math.max(area.bottom - area.top, 50.0);
  width = width.clamp(200, 2400);
  var scale = width / aw;
  if (ah * scale > maxHeight) scale = maxHeight / ah;
  final pw = math.max(1, (aw * scale).round()), ph = math.max(1, (ah * scale).round());
  final canvas = _Canvas(img.Image(width: pw, height: ph, numChannels: 4), area.left, area.top, scale);
  // Too far out to read a card: an overview. Cards are blocks of their
  // colour, and each frame is labelled with its title and what it holds.
  final overview = scale < overviewScale;
  img.fill(canvas.image, color: _rgb('#F4F1EA'));

  // Grid: about eight lines across.
  const steps = [50.0, 100.0, 200.0, 250.0, 500.0, 1000.0, 2000.0, 2500.0, 5000.0, 10000.0, 20000.0];
  final step = steps.firstWhere((s) => aw / s <= 10, orElse: () => steps.last);
  final gridColor = _rgb('#E2DDD2');
  final gridText = _rgb('#9A9285');
  for (var x = (area.left / step).ceil() * step; x <= area.right; x += step) {
    final px = canvas.x(x);
    img.drawLine(canvas.image, x1: px, y1: 0, x2: px, y2: ph, color: gridColor);
    canvas.text('${x.round()}', px + 3, 2, gridText, img.arial14);
  }
  for (var y = (area.top / step).ceil() * step; y <= area.bottom; y += step) {
    final py = canvas.y(y);
    img.drawLine(canvas.image, x1: 0, y1: py, x2: pw, y2: py, color: gridColor);
    canvas.text('${y.round()}', 3, py + 2, gridText, img.arial14);
  }

  // Frames, outermost (largest) first.
  final frames = [
    for (final n in board.nodes)
      if (n.type == BoardNodeType.frame) n,
  ]..sort((a, b) => (b.w * b.h).compareTo(a.w * a.h));
  for (final f in frames) {
    final hex = _frameColor(project, board, f) ?? '#8A8A85';
    final (x1, y1, x2, y2) = canvas.box(f);
    img.fillRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb(hex, 28), radius: 6);
    img.drawRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb(hex, 200), thickness: 2, radius: 6);
    if (overview) continue;
    final font = Board.frameTitleBand * scale >= 34 ? img.arial24 : img.arial14;
    canvas.text(
      _ascii('${f.text ?? 'Frame'}${ids ? '  [${f.id}]' : ''}'),
      x1 + 8,
      y1 + 6,
      _rgb(_darken(hex)),
      font,
      maxWidth: x2 - x1 - 16,
    );
  }

  // Connectors.
  final defaultStroke = _rgb('#6E6A63');
  final labels = <(int, int, String, img.Color)>[];
  for (final e in board.edges) {
    final route = board.routeOf(e);
    if (route == null || route.length < 2) continue;
    final hex = connectorColor(project, e);
    final color = hex == null ? defaultStroke : _rgb(hex);
    final thick = (2.2 * scale).clamp(1.5, 4.0);
    for (var i = 1; i < route.length; i++) {
      img.drawLine(
        canvas.image,
        x1: canvas.x(route[i - 1].$1),
        y1: canvas.y(route[i - 1].$2),
        x2: canvas.x(route[i].$1),
        y2: canvas.y(route[i].$2),
        color: color,
        thickness: thick,
        antialias: true,
      );
    }
    // Arrowheads.
    final (atStart, atEnd) = e.arrowheads;
    for (final (tipAt, before) in [
      if (atEnd) (route.last, route[route.length - 2]),
      if (atStart) (route.first, route[1]),
    ]) {
      final (ex, ey) = tipAt;
      final (bx, by) = before;
      final angle = math.atan2(ey - by, ex - bx);
      final size = (14 * scale).clamp(8.0, 18.0);
      final tip = (canvas.xd(ex), canvas.yd(ey));
      img.fillPolygon(
        canvas.image,
        vertices: [
          img.Point(tip.$1, tip.$2),
          img.Point(tip.$1 - size * math.cos(angle - 0.45), tip.$2 - size * math.sin(angle - 0.45)),
          img.Point(tip.$1 - size * math.cos(angle + 0.45), tip.$2 - size * math.sin(angle + 0.45)),
        ],
        color: color,
      );
    }
    for (final (px, py) in e.points) {
      img.fillCircle(canvas.image, x: canvas.x(px), y: canvas.y(py), radius: 3, color: color);
    }
    final relation = e.relation == null ? null : project.relation(e.relation!);
    final text = [?(e.label ?? relation?.type), if (ids) e.id].join(' · ');
    // Zoomed far out, labels would hide the cards.
    if (text.isNotEmpty && scale >= 0.3) {
      final (mx, my) = _clearOf(board, route) ?? routeMiddle(route);
      labels.add((canvas.x(mx), canvas.y(my), text, color));
    }
  }

  // Nodes, frames aside.
  for (final n in board.nodes) {
    if (n.type == BoardNodeType.frame) continue;
    final (x1, y1, x2, y2) = canvas.box(n);
    final w = x2 - x1, h = y2 - y1;
    switch (n.type) {
      case BoardNodeType.artifact when overview:
        final a = project.artifact(n.artifact ?? '');
        final hex = (a == null ? null : _accent(project, a)) ?? '#B9B2A6';
        img.fillRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb(hex, 110), radius: 3);
        img.drawRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb(hex, 220), radius: 3);
      case BoardNodeType.artifact:
        final a = project.artifact(n.artifact ?? '');
        img.fillRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb('#FFFFFF'), radius: 5);
        img.drawRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb('#B9B2A6'), radius: 5);
        if (a == null ? null : _accent(project, a) case final accent?) {
          img.fillRect(canvas.image, x1: x1, y1: y1, x2: x1 + math.max(3, (5 * scale).round()), y2: y2, color: _rgb(accent));
        }
        if (w < 30 || h < 14) break;
        final kind = switch (a?.kind) {
          null => 'missing',
          ArtifactKind.document => null,
          final k => k.name,
        };
        final def = project.schema.type(a?.type);
        final about = [
          ?kind,
          if (def != null) def.status(a!.status)?.name ?? def.name,
          if (ids) n.id,
        ].join(' · ');
        var y = y1 + 5;
        y = canvas.paragraph(_ascii(a?.title ?? n.artifact ?? '?'), x1 + 9, y, w - 14, y2 - 4, _rgb('#1F1D1A'), bold: true);
        if (about.isNotEmpty && y + 14 <= y2 - 4) {
          y = canvas.paragraph(_ascii(about), x1 + 9, y, w - 14, y2 - 4, _rgb('#8A8275'));
        }
        if (a != null && a.kind == ArtifactKind.image && y + 12 <= y2 - 3) {
          if (!_drawPicture(canvas.image, project, a, x1 + 1, y + 2, x2 - 1, y2 - 1) &&
              p.extension(a.file ?? '').toLowerCase() == '.svg') {
            // Drawn in the app, but not here: say so rather than show a blank.
            canvas.paragraph('(SVG: drawn in the app, not here; read_artifact gives its source)', x1 + 9, y + 3,
                w - 14, y2 - 4, _rgb('#8A8275'));
          }
        }
        if (a != null && a.kind == ArtifactKind.document && scale >= 0.35 && y + 16 <= y2 - 4) {
          canvas.paragraph(_ascii(_plain(project, a.body)), x1 + 9, y + 3, w - 14, y2 - 4, _rgb('#55504A'));
        }
      case BoardNodeType.sticky:
        img.fillRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: _rgb(_stickyFill[n.color] ?? '#FFF0A3'), radius: 3);
        canvas.paragraph(_ascii([n.text ?? '', if (ids) '[${n.id}]'].join('  ')), x1 + 6, y1 + 5, w - 10, y2 - 4, _rgb('#2A2720'));
      case BoardNodeType.shape:
        final ink = n.stroke ?? n.color;
        final c = _rgb(boardStrokeColors[ink] ?? (ink != null && ink.startsWith('#') ? ink : '#6E6A63'));
        if (n.shape == 'polygon') {
          final box = (left: x1.toDouble(), top: y1.toDouble(), right: x2.toDouble(), bottom: y2.toDouble());
          final corners = polygonCorners(box, n.sides ?? BoardNode.defaultSides);
          final pts = [...corners, corners.first];
          for (var i = 1; i < pts.length; i++) {
            img.drawLine(canvas.image, x1: pts[i - 1].$1.round(), y1: pts[i - 1].$2.round(), x2: pts[i].$1.round(), y2: pts[i].$2.round(), color: c, thickness: 2);
          }
        } else {
          img.drawRect(canvas.image, x1: x1, y1: y1, x2: x2, y2: y2, color: c, thickness: 2, radius: n.shape == 'ellipse' ? math.min(w, h) / 2 : 2);
        }
        canvas.paragraph(_ascii([n.text ?? '', if (ids) '[${n.id}]'].join('  ')), x1 + 8, y1 + math.max(4, h ~/ 2 - 8), w - 14, y2 - 2, _rgb('#2A2720'));
      case BoardNodeType.text:
        canvas.paragraph(_ascii([n.text ?? '', if (ids) '[${n.id}]'].join('  ')), x1, y1, w, y2, _rgb('#2A2720'));
      case BoardNodeType.frame:
        break;
    }
  }

  // In an overview, the outer frames' labels over everything (inner ones
  // would sit under them, so they go unlabelled).
  if (overview) {
    for (final f in frames.where((f) => board.frameOf(f.id) == null)) {
      final held = board.inside(f).where((n) => n.type == BoardNodeType.artifact).toList();
      final open = held.where((n) {
        final a = project.artifact(n.artifact ?? '');
        return a != null && a.isQuestion && a.status == ProjectSchema.open;
      }).length;
      final font = img.arial24;
      final (x1, y1, x2, _) = canvas.box(f);
      final title = _ascii('${f.text ?? 'Frame'}${ids ? '  [${f.id}]' : ''}');
      final count = '${held.length} card${held.length == 1 ? '' : 's'}${open == 0 ? '' : ' · $open open'}';
      final tw = math.min(math.max(canvas.measure(title, font), canvas.measure(count, img.arial14)), x2 - x1 - 8);
      const th = 42;
      final hex = _frameColor(project, board, f) ?? '#8A8A85';
      img.fillRect(canvas.image, x1: x1 + 4, y1: y1 + 4, x2: x1 + 12 + tw, y2: y1 + 6 + th, color: _rgb('#FFFFFF', 225), radius: 4);
      canvas.text(title, x1 + 8, y1 + 5, _rgb(_darken(hex)), font, maxWidth: x2 - x1 - 16);
      canvas.text(_ascii(count), x1 + 8, y1 + 31, _rgb('#55504A'), img.arial14, maxWidth: x2 - x1 - 16);
    }
  }

  // Connector labels last, over the cards.
  for (final (x, y, text, color) in labels) {
    final t = _ascii(text);
    final tw = canvas.measure(t, img.arial14);
    img.fillRect(canvas.image, x1: x - tw ~/ 2 - 4, y1: y - 9, x2: x + tw ~/ 2 + 4, y2: y + 9, color: _rgb('#FFFFFF', 235), radius: 4);
    img.drawRect(canvas.image, x1: x - tw ~/ 2 - 4, y1: y - 9, x2: x + tw ~/ 2 + 4, y2: y + 9, color: color, radius: 4);
    canvas.text(t, x - tw ~/ 2, y - 8, color, img.arial14);
  }

  return BoardSnapshot(
    png: img.encodePng(canvas.image),
    left: area.left,
    top: area.top,
    scale: scale,
    width: pw,
    height: ph,
    gridStep: step,
  );
}

const _stickyFill = {
  'yellow': '#FFF0A3',
  'orange': '#FFDDB5',
  'pink': '#FFD2E0',
  'purple': '#E3D6FF',
  'blue': '#CDE4FF',
  'green': '#CFEFC6',
  'gray': '#E6E6E1',
};

/// A frame's colour: its own, else that most of its cards' accents share.
String? _frameColor(Project project, Board board, BoardNode f) {
  if (f.color case final c?) return _stickyFill[c] == null ? c : boardStrokeColors[c];
  final tally = <String, int>{};
  for (final n in board.inside(f)) {
    final a = project.artifact(n.artifact ?? '');
    if (a == null) continue;
    if (_accent(project, a) case final c?) tally.update(c, (v) => v + 1, ifAbsent: () => 1);
  }
  if (tally.isEmpty) return null;
  return (tally.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
}

/// The point of [route] nearest its middle that lies on no card, if any.
BoardPoint? _clearOf(Board board, List<BoardPoint> route) {
  final along = <double>[0];
  for (var i = 1; i < route.length; i++) {
    along.add(along.last + math.sqrt(math.pow(route[i].$1 - route[i - 1].$1, 2) + math.pow(route[i].$2 - route[i - 1].$2, 2)));
  }
  final half = along.last / 2;
  final order = [for (var i = 0; i < route.length; i++) i]
    ..sort((a, b) => (along[a] - half).abs().compareTo((along[b] - half).abs()));
  bool onCard(BoardPoint p) => board.nodes.any(
    (n) => n.type != BoardNodeType.frame && p.$1 > n.x - 8 && p.$1 < n.x + n.w + 8 && p.$2 > n.y - 8 && p.$2 < n.y + n.h + 8,
  );
  for (final i in order) {
    if (!onCard(route[i])) return route[i];
  }
  return null;
}

Box _grow(Box b, double by) => (left: b.left - by, top: b.top - by, right: b.right + by, bottom: b.bottom + by);

img.Color _rgb(String hex, [int alpha = 255]) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0x888888;
  return img.ColorRgba8((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff, alpha);
}

String _darken(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0x888888;
  int d(int c) => (c * 0.6).round();
  final r = d((v >> 16) & 0xff), g = d((v >> 8) & 0xff), b = d(v & 0xff);
  return '#${((r << 16) | (g << 8) | b).toRadixString(16).padLeft(6, '0')}';
}

/// [s] in the characters the bitmap font has.
/// The bundled fonts have no "<" or ">": without them "a >= b" would read
/// "a = b". Draws them in, once, in the style of their "=".
void _addMissingGlyphs() {
  const less = ['      #', '    ## ', '  ##   ', '##     ', '  ##   ', '    ## ', '      #'];
  for (final (font, scale) in [(img.arial14, 1), (img.arial24, 2)]) {
    final equals = font.characters['='.codeUnitAt(0)];
    if (equals == null) continue;
    for (final (char, mirror) in [('<', false), ('>', true)]) {
      final code = char.codeUnitAt(0);
      if (font.characters.containsKey(code)) continue;
      final size = 7 * scale;
      final glyph = img.BitmapFontCharacter(
        code,
        size,
        size,
        equals.xOffset,
        equals.yOffset - scale,
        equals.xAdvance,
        0,
        15,
      );
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          final col = mirror ? 6 - x ~/ scale : x ~/ scale;
          final on = less[y ~/ scale][col] == '#';
          glyph.image.setPixelRgba(x, y, 255, 255, 255, on ? 255 : 0);
        }
      }
      font.characters[code] = glyph;
    }
  }
}

String _ascii(String s) => s
    .replaceAll(RegExp('[‘’]'), "'")
    .replaceAll(RegExp('[“”]'), '"')
    .replaceAll(RegExp('[–—]'), '-')
    .replaceAll('…', '...')
    .replaceAll('·', '-')
    .replaceAll('→', '->')
    .replaceAll('←', '<-')
    .replaceAll(RegExp(r'[^\x20-\x7E\n]'), '?');

/// A document's text without markdown marks, links read as their label or
/// title.
String _plain(Project project, String body) => body
    .replaceAllMapped(RegExp(r'\[\[([^\]|]+)(?:\|([^\]]*))?\]\]'), (m) => m[2] ?? project.artifact(m[1]!)?.title ?? m[1]!)
    .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
    .replaceAll(RegExp(r'\^[a-z0-9-]+\s*$', multiLine: true), '')
    .replaceAll(RegExp(r'[*_`]'), '')
    .replaceAll(RegExp(r'\n{2,}'), '\n');

class _Canvas {
  _Canvas(this.image, this.left, this.top, this.scale);
  final img.Image image;
  final double left, top, scale;

  double xd(double bx) => (bx - left) * scale;
  double yd(double by) => (by - top) * scale;
  int x(double bx) => xd(bx).round();
  int y(double by) => yd(by).round();
  (int, int, int, int) box(BoardNode n) => (x(n.x), y(n.y), x(n.x + n.w), y(n.y + n.h));

  int measure(String s, img.BitmapFont font) {
    var w = 0;
    for (final ch in s.split('')) {
      w += font.characterXAdvance(ch);
    }
    return w;
  }

  void text(String s, int x, int y, img.Color color, img.BitmapFont font, {int? maxWidth}) {
    var t = s;
    if (maxWidth != null && measure(t, font) > maxWidth) {
      while (t.isNotEmpty && measure('$t...', font) > maxWidth) {
        t = t.substring(0, t.length - 1);
      }
      t = '$t...';
    }
    img.drawString(image, t, font: font, x: x, y: y, color: color);
  }

  /// Draws [s] word-wrapped to [maxWidth] from ([x], [y]), stopping above
  /// [bottom]; returns where the next line would start. [bold] is drawn
  /// twice, a pixel apart.
  /// Draws [s] wrapped to [maxWidth] from ([x], [y]) down to [bottom];
  /// when it doesn't all fit, the last line shown ends with "...", so cut
  /// text reads as cut. Returns where it ended.
  int paragraph(String s, int x, int y, int maxWidth, int bottom, img.Color color, {bool bold = false}) {
    if (maxWidth < 20) return y;
    final f = img.arial14;
    final height = f.lineHeight;
    final lines = <String>[];
    for (final para in s.split('\n')) {
      var current = '';
      for (final word in para.split(' ')) {
        final next = current.isEmpty ? word : '$current $word';
        if (measure(next, f) <= maxWidth || current.isEmpty) {
          current = next;
        } else {
          lines.add(current);
          current = word;
        }
      }
      if (current.isNotEmpty) lines.add(current);
    }
    final fit = math.max(0, (bottom - y) ~/ height);
    if (fit < lines.length && fit > 0) {
      var last = lines[fit - 1];
      while (last.isNotEmpty && measure('$last...', f) > maxWidth) {
        last = last.substring(0, last.length - 1);
      }
      lines[fit - 1] = '${last.trimRight()}...';
    }
    for (final l in lines.take(fit)) {
      img.drawString(image, l, font: f, x: x, y: y, color: color);
      if (bold) img.drawString(image, l, font: f, x: x + 1, y: y, color: color);
      y += height;
    }
    return y;
  }
}

/// Draws picture [a] over the box from ([x1], [y1]) to ([x2], [y2]),
/// covering it as the app does; nothing when it can't be read (an SVG,
/// say). Says whether it drew.
bool _drawPicture(img.Image canvas, Project project, Artifact a, int x1, int y1, int x2, int y2) {
  final w = x2 - x1, h = y2 - y1;
  if (a.file == null || w < 4 || h < 4) return false;
  final img.Image? picture;
  try {
    final file = File(p.join(project.root, a.file!));
    picture = file.existsSync() ? img.decodeImage(file.readAsBytesSync()) : null;
  } on Object {
    return false;
  }
  if (picture == null) return false;
  final cover = math.max(w / picture.width, h / picture.height);
  final scaled = img.copyResize(
    picture,
    width: math.max(w, (picture.width * cover).round()),
    height: math.max(h, (picture.height * cover).round()),
    interpolation: img.Interpolation.average,
  );
  final cropped = img.copyCrop(
    scaled,
    x: (scaled.width - w) ~/ 2,
    y: (scaled.height - h) ~/ 2,
    width: w,
    height: h,
  );
  img.compositeImage(canvas, cropped, dstX: x1, dstY: y1);
  return true;
}
