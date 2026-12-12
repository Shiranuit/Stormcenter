import 'dart:convert';
import 'dart:math' as math;

import 'connector_route.dart';

class BoardViewport {
  const BoardViewport({this.x = 0, this.y = 0, this.zoom = 1});

  final double x;
  final double y;
  final double zoom;

  factory BoardViewport.fromJson(Map<String, Object?> json) => BoardViewport(
    x: _num(json['x']),
    y: _num(json['y']),
    zoom: _num(json['zoom'], 1),
  );

  Map<String, Object?> toJson() => {'x': x, 'y': y, 'zoom': zoom};
}

/// `artifact` renders an artifact (including another board); `text`, `shape`
/// and `sticky` are board-only drawing. A `frame` is a titled area (its
/// `text`) drawn under everything else: what lies inside it moves with it.
enum BoardNodeType {
  artifact,
  text,
  shape,
  sticky,
  frame;

  static BoardNodeType parse(Object? value) => BoardNodeType.values.firstWhere(
    (t) => t.name == value,
    orElse: () => BoardNodeType.text,
  );
}

class BoardNode {
  BoardNode({
    required this.id,
    required this.type,
    this.x = 0,
    this.y = 0,
    this.w = 240,
    this.h = 160,
    this.artifact,
    this.text,
    String? shape,
    int? sides,
    this.color,
    this.stroke,
    this.fontSize,
    this.strokeWidth,
    this.dash,
    this.view,
    this.members,
    this.group,
    this.compact = false,
    this.kanbanView,
  }) : shape = shapeName(shape),
       sides = shapeSides(shape, sides);

  final String id;
  BoardNodeType type;
  double x;
  double y;
  double w;
  double h;
  String? artifact;
  String? text;

  /// `rect`, `ellipse` or `polygon` for shape nodes.
  String? shape;

  /// A polygon's number of sides ([minSides] to [maxSides]): a regular
  /// polygon with a corner at the top middle, stretched to fill the box
  /// (3, a triangle on its base; 4, a diamond). Null for other shapes.
  int? sides;

  static const minSides = 3;
  static const maxSides = 12;
  static const defaultSides = 6;

  /// Shape [name] as kept: `diamond` and `triangle` (older names, still
  /// taken) are polygons.
  static String? shapeName(String? name) => name == 'diamond' || name == 'triangle' ? 'polygon' : name;

  /// The sides a shape named [name] has: 4 for a diamond, 3 for a
  /// triangle, [sides] for a polygon (kept to [minSides]–[maxSides];
  /// [defaultSides] when missing), null for any other shape.
  static int? shapeSides(String? name, int? sides) => switch (name) {
    'diamond' => 4,
    'triangle' => 3,
    'polygon' => (sides ?? defaultSides).clamp(minSides, maxSides),
    _ => null,
  };

  /// The fill of a shape, sticky or card: a colour name ([boardColors]),
  /// `#rrggbb`, or [noFill] (a shape drawn as an outline only). Null: the
  /// node's usual fill.
  String? color;

  /// A shape's outline, or a text's colour: a colour name or `#rrggbb`.
  /// Null: the usual ink.
  String? stroke;

  /// The size of a text's, shape's or sticky's words, in board units.
  /// Null: the usual size for the node.
  double? fontSize;

  /// How a shape's outline is drawn: one of [BoardEdge.dashKinds]. Null:
  /// solid.
  String? dash;

  /// How thick a shape's outline is, in board units. Null: 1.6.
  double? strokeWidth;

  /// [color] for a shape with no fill.
  static const noFill = 'none';

  /// Inner viewport when this node renders another board.
  BoardViewport? view;

  /// The nodes a frame holds (frames only; other frames among them hold
  /// their own). Null on a frame read from a board saved before frames
  /// recorded them: [Board.fromJson] then works them out from where things
  /// lie.
  List<String>? members;

  /// The group this node is in: nodes and drawn lines that share it are
  /// picked, moved and scaled as one in the app. Unlike a frame, a group
  /// draws nothing and holds no place of its own. Null: in no group.
  String? group;

  /// A document card sized on purpose to its title and opening only (fit
  /// with lead): not reported as cut. A Kanban card: only its groups'
  /// counts.
  bool compact;

  /// A Kanban card: the view it shows (an id of the Kanban's views); null
  /// for its first.
  String? kanbanView;

  factory BoardNode.fromJson(Map<String, Object?> json) => BoardNode(
    id: json['id'] as String,
    type: BoardNodeType.parse(json['type']),
    x: _num(json['x']),
    y: _num(json['y']),
    w: _num(json['w'], 240),
    h: _num(json['h'], 160),
    artifact: json['artifact'] as String?,
    text: json['text'] as String?,
    shape: json['shape'] as String?,
    sides: (json['sides'] as num?)?.toInt(),
    color: json['color'] as String?,
    stroke: json['stroke'] as String?,
    fontSize: (json['fontSize'] as num?)?.toDouble(),
    strokeWidth: (json['strokeWidth'] as num?)?.toDouble(),
    dash: json['dash'] as String?,
    view: json['view'] == null
        ? null
        : BoardViewport.fromJson((json['view'] as Map).cast()),
    members: (json['members'] as List?)?.cast<String>().toList(),
    group: json['group'] as String?,
    compact: json['compact'] == true,
    kanbanView: json['kanbanView'] as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    if (artifact != null) 'artifact': artifact,
    if (text != null) 'text': text,
    if (shape != null) 'shape': shape,
    if (sides != null) 'sides': sides,
    if (color != null) 'color': color,
    if (stroke != null) 'stroke': stroke,
    if (fontSize != null) 'fontSize': fontSize,
    if (strokeWidth != null) 'strokeWidth': strokeWidth,
    if (dash != null) 'dash': dash,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    if (view != null) 'view': view!.toJson(),
    if (type == BoardNodeType.frame) 'members': members ?? const <String>[],
    if (group != null) 'group': group,
    if (compact) 'compact': true,
    'kanbanView': ?kanbanView,
  };
}

/// A point on a board, in board units.
typedef BoardPoint = (double, double);

class BoardEdge {
  BoardEdge({
    required this.id,
    required this.from,
    required this.to,
    this.label,
    this.relation,
    this.color,
    this.style,
    List<BoardPoint>? points,
    this.kind,
    this.heads,
    this.dash,
    this.width,
    this.fromAt,
    this.toAt,
    this.group,
  }) : points = points ?? [];

  /// [kind] of a line drawn with the Line or Arrow tool: a drawing, which
  /// stands for no relation, between any nodes or free points.
  static const line = 'line';

  /// Where a connector has arrowheads ([heads]).
  static const headKinds = ['none', 'end', 'start', 'both'];

  /// How a connector's line is drawn ([dash]).
  static const dashKinds = ['solid', 'dashed', 'dotted'];

  /// How a connector runs: a [straight] line (or one bent at its points),
  /// or a [curved] one (smooth through its points).
  static const straight = 'straight';
  static const curved = 'curved';
  static const styles = [straight, curved];

  final String id;
  String from;
  String to;
  String? label;

  /// Id of the relation this connector stands for, if any.
  String? relation;

  /// A colour name ([boardColors]) or `#rrggbb`. Null: a relation's
  /// connector takes its type's colour, any other the drawing colour.
  String? color;

  /// One of [styles]; null: the board's [Board.edgeStyle].
  String? style;

  /// Where the connector bends, in order from [from] to [to].
  List<BoardPoint> points;

  /// Null for a connector between nodes (a relation's, or a plain one);
  /// [line] for a drawn line, whose ends may be free points.
  String? kind;

  /// One of [headKinds]. Null: an arrowhead at the end, except on a drawn
  /// line made with the Line tool ('none' is stored for those).
  String? heads;

  /// One of [dashKinds]. Null: solid for a relation or a drawn line,
  /// dashed for a plain connector.
  String? dash;

  /// The line's thickness at 100%, in board units. Null: the usual.
  double? width;

  /// A free end, where [from] (or [to]) is empty: a point on the board.
  BoardPoint? fromAt;
  BoardPoint? toAt;

  /// The group this connector or line is in, as [BoardNode.group].
  String? group;

  /// Whether this is a drawn line rather than a connector.
  bool get isLine => kind == line;

  /// The arrowheads it shows: at its start, at its end.
  (bool, bool) get arrowheads => switch (heads) {
    'none' => (false, false),
    'start' => (true, false),
    'both' => (true, true),
    _ => (false, true),
  };

  factory BoardEdge.fromJson(Map<String, Object?> json) => BoardEdge(
    id: json['id'] as String,
    from: json['from'] as String,
    to: json['to'] as String,
    label: json['label'] as String?,
    relation: json['relation'] as String?,
    color: json['color'] as String?,
    style: json['style'] as String?,
    points: [
      for (final p in json['points'] as List? ?? const [])
        if (p is List && p.length == 2) (_num(p[0]), _num(p[1])),
    ],
    kind: json['kind'] as String?,
    heads: json['heads'] as String?,
    dash: json['dash'] as String?,
    width: (json['width'] as num?)?.toDouble(),
    fromAt: _point(json['fromAt']),
    toAt: _point(json['toAt']),
    group: json['group'] as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from,
    'to': to,
    if (label != null) 'label': label,
    if (relation != null) 'relation': relation,
    if (color != null) 'color': color,
    if (style != null) 'style': style,
    if (points.isNotEmpty) 'points': [for (final (x, y) in points) [x, y]],
    if (kind != null) 'kind': kind,
    if (heads != null) 'heads': heads,
    if (dash != null) 'dash': dash,
    if (width != null) 'width': width,
    if (fromAt case (final x, final y)) 'fromAt': [x, y],
    if (toAt case (final x, final y)) 'toAt': [x, y],
    if (group != null) 'group': group,
  };
}

BoardPoint? _point(Object? json) => json is List && json.length == 2 && json[0] is num && json[1] is num
    ? ((json[0] as num).toDouble(), (json[1] as num).toDouble())
    : null;

/// Colour names a node or connector can take.
const boardColors = ['yellow', 'orange', 'pink', 'purple', 'blue', 'green', 'gray'];

/// Whether [color] is a colour a node or connector can take: one of
/// [boardColors] or `#rrggbb`.
bool isBoardColor(String color) => boardColors.contains(color) || RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color);

class Board {
  Board({
    BoardViewport? viewport,
    List<BoardNode>? nodes,
    List<BoardEdge>? edges,
    this.foldAnswered = false,
    this.edgeStyle = BoardEdge.curved,
    this.hide,
    List<Map<String, Object?>>? hidden,
  }) : viewport = viewport ?? const BoardViewport(),
       nodes = nodes ?? [],
       edges = edges ?? [],
       hidden = hidden ?? [];

  static const formatVersion = 1;

  BoardViewport viewport;

  /// Answered questions are not shown as cards: the card of what they
  /// shaped stands for them (see [Project.foldAnswered]).
  bool foldAnswered;

  /// How connectors without a style of their own run ([BoardEdge.styles]).
  String edgeStyle;

  /// The cards this board hides, as the search syntax: those of the
  /// documents it matches (`status:dropped,parked`) are taken off and kept
  /// in [hidden] (see [Project.setBoardHide]).
  String? hide;

  /// Cards taken off by [hide], each as `node` (its JSON), `frame` (the
  /// frame that held it) and `edges` (the connectors it had), to come back
  /// when their document no longer matches.
  final List<Map<String, Object?>> hidden;

  final List<BoardNode> nodes;
  final List<BoardEdge> edges;

  BoardNode? node(String id) {
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// The frame that has [id] as a member, if any.
  BoardNode? frameOf(String id) {
    for (final f in nodes) {
      if (f.type == BoardNodeType.frame && (f.members?.contains(id) ?? false)) return f;
    }
    return null;
  }

  /// Everything frame [frame] holds: its members, and what the frames
  /// among them hold.
  List<BoardNode> inside(BoardNode frame) {
    final out = <BoardNode>[];
    final seen = {frame.id};
    void add(BoardNode f) {
      for (final id in f.members ?? const <String>[]) {
        final n = node(id);
        if (n == null || !seen.add(id)) continue;
        out.add(n);
        if (n.type == BoardNodeType.frame) add(n);
      }
    }

    add(frame);
    return out;
  }

  /// The frames that hold [n], innermost first.
  List<BoardNode> framesOf(BoardNode n) {
    final out = <BoardNode>[];
    for (var f = frameOf(n.id); f != null && !out.contains(f); f = frameOf(f.id)) {
      out.add(f);
    }
    return out;
  }

  /// Room at the top of a frame for its title, and around what it holds.
  static const frameTitleBand = 80.0;
  static const framePadding = 40.0;

  /// Fits each frame that holds something around it, [framePadding]
  /// clear, below its title band; inner frames first. An empty frame
  /// keeps its size.
  void fitFrames() {
    final done = <String>{};
    void fit(BoardNode f, Set<String> path) {
      if (done.contains(f.id) || !path.add(f.id)) return;
      final held = [
        for (final id in f.members ?? const <String>[])
          ?node(id),
      ];
      for (final m in held) {
        if (m.type == BoardNodeType.frame) fit(m, path);
      }
      if (held.isNotEmpty) {
        var left = double.infinity, top = double.infinity;
        var right = double.negativeInfinity, bottom = double.negativeInfinity;
        for (final n in held) {
          if (n.x < left) left = n.x;
          if (n.y < top) top = n.y;
          if (n.x + n.w > right) right = n.x + n.w;
          if (n.y + n.h > bottom) bottom = n.y + n.h;
        }
        f
          ..x = (left - framePadding).roundToDouble()
          ..y = (top - framePadding - frameTitleBand).roundToDouble()
          ..w = (right - left + 2 * framePadding).roundToDouble()
          ..h = (bottom - top + 2 * framePadding + frameTitleBand).roundToDouble();
      }
      done.add(f.id);
    }

    for (final f in nodes) {
      if (f.type == BoardNodeType.frame) fit(f, {});
    }
  }

  /// Moves aside what frames grew into since [before]. A frame that holds
  /// something and grew taller (wider) pushes down (right) what lay below
  /// (to the right of) it at its level, in the same frame or loose with
  /// it, as far as it takes to keep the gap they had (80 at most). What
  /// moves pushes in turn, a group as one, a frame with all it holds, and
  /// the frames around then fit, which may push at their level.
  void makeRoom(Board before) {
    final handled = <String, Box>{};
    for (var round = 0; round < 12; round++) {
      var changed = false;
      final frames = [
        for (final f in nodes)
          if (f.type == BoardNodeType.frame && (f.members?.isNotEmpty ?? false)) f,
      ]..sort((a, b) => framesOf(b).length.compareTo(framesOf(a).length));
      for (final f in frames) {
        final old = before.node(f.id);
        final was = handled[f.id] ?? (old == null ? null : boxOf(old));
        if (was == null) continue;
        final now = boxOf(f);
        handled[f.id] = now;
        final down = math.min(now.bottom - was.bottom, (now.bottom - now.top) - (was.bottom - was.top));
        final right = math.min(now.right - was.right, (now.right - now.left) - (was.right - was.left));
        if (down <= 0.5 && right <= 0.5) continue;
        _pushFrom(f, was);
        changed = true;
      }
      if (!changed) break;
      fitFrames();
    }
  }

  void _pushFrom(BoardNode grown, Box was) {
    const keep = 80.0;
    final level = frameOf(grown.id);
    final peers = [
      for (final n in nodes)
        if (n != grown && frameOf(n.id) == level) n,
    ];
    bool across(double a0, double a1, double b0, double b1) => a0 < b1 - 0.5 && b0 < a1 - 0.5;
    final queue = [(grown, was)];
    var budget = peers.length * 4 + 4;
    while (queue.isNotEmpty && budget-- > 0) {
      final (n, old) = queue.removeAt(0);
      final now = boxOf(n);
      final span = (
        left: math.min(now.left, old.left),
        top: math.min(now.top, old.top),
        right: math.max(now.right, old.right),
        bottom: math.max(now.bottom, old.bottom),
      );
      for (final p in peers) {
        if (p == n || (n.group != null && p.group == n.group)) continue;
        final b = boxOf(p);
        var dx = 0.0, dy = 0.0;
        if (now.bottom > old.bottom + 0.5 && b.top >= old.bottom - 0.5 && across(b.left, b.right, span.left, span.right)) {
          dy = now.bottom + math.min(b.top - old.bottom, keep) - b.top;
        } else if (now.right > old.right + 0.5 && b.left >= old.right - 0.5 && across(b.top, b.bottom, span.top, span.bottom)) {
          dx = now.right + math.min(b.left - old.right, keep) - b.left;
        }
        if (dx <= 0.5 && dy <= 0.5) continue;
        dx = math.max(dx, 0);
        dy = math.max(dy, 0);
        // A group moves as one, a frame with all it holds.
        final unit = [
          p,
          if (p.group != null)
            for (final m in peers)
              if (m != p && m.group == p.group) m,
        ];
        for (final u in unit) {
          final before = boxOf(u);
          for (final m in [u, if (u.type == BoardNodeType.frame) ...inside(u)]) {
            m
              ..x = (m.x + dx).roundToDouble()
              ..y = (m.y + dy).roundToDouble();
          }
          queue.add((u, before));
        }
      }
    }
  }

  /// Closes the holes [holes] (the places of cards just taken out of frame
  /// [frame]) leave: what stood after a hole in its row moves left into it,
  /// keeping the gaps between them, and a row left empty closes up, what
  /// lay below moving up. Frames still need fitting.
  void closeGaps(BoardNode frame, List<Box> holes) {
    final members = [
      for (final id in frame.members ?? const <String>[])
        ?node(id),
    ];
    void move(BoardNode n, double dx, double dy) {
      for (final m in [n, if (n.type == BoardNodeType.frame) ...inside(n)]) {
        m
          ..x = (m.x + dx).roundToDouble()
          ..y = (m.y + dy).roundToDouble();
      }
    }

    bool sameRow(BoardNode n, Box h) => (n.y - h.top).abs() <= 60;
    // Right to left within a row, so each shift sees the ones after it done.
    final byRow = [...holes]..sort((a, b) => a.top != b.top ? a.top.compareTo(b.top) : b.left.compareTo(a.left));
    for (final h in byRow) {
      final after = [for (final n in members) if (sameRow(n, h) && n.x >= h.right - 0.5) n];
      if (after.isEmpty) continue;
      final shift = after.map((n) => n.x).reduce(math.min) - h.left;
      if (shift <= 0) continue;
      for (final n in after) {
        move(n, -shift, 0);
      }
    }
    // Bottom up, so a row closing up doesn't move a hole still to close.
    final byHeight = [...holes]..sort((a, b) => b.top.compareTo(a.top));
    for (final h in byHeight) {
      if (members.any((n) => n.y < h.bottom - 0.5 && n.y + n.h > h.top + 0.5)) continue;
      final below = [for (final n in members) if (n.y >= h.bottom - 0.5) n];
      if (below.isEmpty) continue;
      final shift = below.map((n) => n.y).reduce(math.min) - h.top;
      if (shift <= 0) continue;
      for (final n in below) {
        move(n, 0, -shift);
      }
    }
  }

  /// Drops members that are gone, and any node held twice beyond the first
  /// frame that holds it.
  void pruneFrames() {
    final ids = {for (final n in nodes) n.id};
    final held = <String>{};
    for (final f in nodes) {
      if (f.type != BoardNodeType.frame) continue;
      f.members = [
        for (final id in f.members ?? const <String>[])
          if (ids.contains(id) && id != f.id && held.add(id)) id,
      ];
    }
  }

  /// Takes everything out of a group that has fewer than two things left
  /// in it.
  void pruneGroups() {
    final count = <String, int>{};
    for (final g in [for (final n in nodes) n.group, for (final e in edges) e.group]) {
      if (g != null) count[g] = (count[g] ?? 0) + 1;
    }
    for (final n in nodes) {
      if ((count[n.group] ?? 0) < 2) n.group = null;
    }
    for (final e in edges) {
      if ((count[e.group] ?? 0) < 2) e.group = null;
    }
  }

  /// A frame's place, as `(left, top, right, bottom)`.
  static Box boxOf(BoardNode n) => (left: n.x, top: n.y, right: n.x + n.w, bottom: n.y + n.h);

  /// The box connector [e] runs from ([start]) or to: its node's, or a
  /// point for a free end. Null when that end is gone.
  Box? endOf(BoardEdge e, {required bool start}) {
    final id = start ? e.from : e.to;
    if (id.isNotEmpty) {
      final n = node(id);
      return n == null ? null : boxOf(n);
    }
    final p = start ? e.fromAt : e.toAt;
    return p == null ? null : (left: p.$1, top: p.$2, right: p.$1, bottom: p.$2);
  }

  /// The way connector [e] runs, as drawn: a drawn line straight unless
  /// it says otherwise, any other connector as the board's style. Null
  /// when an end is gone.
  List<BoardPoint>? routeOf(BoardEdge e) {
    final a = endOf(e, start: true), b = endOf(e, start: false);
    if (a == null || b == null) return null;
    final from = node(e.from), to = node(e.to);
    return connectorRoute(
      a,
      b,
      points: e.points,
      curved: (e.style ?? (e.isLine ? BoardEdge.straight : edgeStyle)) == BoardEdge.curved,
      fromShape: from == null ? null : outlineOf(from),
      toShape: to == null ? null : outlineOf(to),
    );
  }

  /// Takes nodes [gone] away from the connectors, before the nodes go: a
  /// drawn line keeps its end where it met the node, as a free point; any
  /// other connector touching one is removed. Returns the removed ones.
  List<BoardEdge> dropEnds(Set<String> gone) {
    final removed = <BoardEdge>[];
    for (final e in edges) {
      final a = gone.contains(e.from), b = gone.contains(e.to);
      if (!a && !b) continue;
      final route = e.isLine ? routeOf(e) : null;
      if (route == null) {
        removed.add(e);
        continue;
      }
      if (a) {
        e
          ..fromAt = route.first
          ..from = '';
      }
      if (b) {
        e
          ..toAt = route.last
          ..to = '';
      }
    }
    edges.removeWhere(removed.contains);
    return removed;
  }

  /// The outline drawn in [n]'s box, for connectors to stop at: a shape's
  /// own (`ellipse`, `diamond`, `triangle`, `rect`); null for the box.
  static String? outlineOf(BoardNode n) => n.type != BoardNodeType.shape
      ? null
      : n.shape == 'polygon'
      ? 'polygon:${n.sides ?? BoardNode.defaultSides}'
      : n.shape ?? 'rect';

  /// Where a node counts as lying: the middle of its top (a card taller
  /// than its frame still lies in it).
  static (double, double) anchorOf(BoardNode n) => (n.x + n.w / 2, n.y + (n.h < 120 ? n.h / 2 : 60));

  /// Keeps connectors' bends where they belong after nodes moved from
  /// where they were on [before]: a connector whose two ends moved
  /// together has its bends moved with them; one with an end moved on its
  /// own loses them, as they no longer fit its way.
  void keepRoutes(Board before) {
    for (final e in edges) {
      if (e.points.isEmpty) continue;
      final a0 = before.node(e.from), b0 = before.node(e.to);
      final a1 = node(e.from), b1 = node(e.to);
      if (a0 == null || b0 == null || a1 == null || b1 == null) continue;
      final (dx, dy) = (a1.x - a0.x, a1.y - a0.y);
      if (dx == 0 && dy == 0 && b1.x == b0.x && b1.y == b0.y) continue;
      if ((b1.x - b0.x - dx).abs() < 0.5 && (b1.y - b0.y - dy).abs() < 0.5) {
        e.points = [for (final (x, y) in e.points) (x + dx, y + dy)];
      } else {
        e.points = [];
      }
    }
  }

  /// Puts each of [ids] in the innermost frame its anchor lies in, as the
  /// frames lay at [frames] (their place before a move; by default where
  /// they are), or in none: dropping a node on a frame makes it a member,
  /// and dropping it outside takes it out.
  void regroup(Iterable<String> ids, {Map<String, Box>? frames}) {
    for (final id in ids) {
      final n = node(id);
      if (n == null) continue;
      final (ax, ay) = anchorOf(n);
      final own = n.type == BoardNodeType.frame ? {n.id, ...inside(n).map((c) => c.id)} : {n.id};
      BoardNode? best;
      double bestArea = double.infinity;
      for (final f in nodes) {
        if (f.type != BoardNodeType.frame || own.contains(f.id)) continue;
        final b = frames?[f.id] ?? boxOf(f);
        if (ax < b.left || ax > b.right || ay < b.top || ay > b.bottom) continue;
        final area = (b.right - b.left) * (b.bottom - b.top);
        if (area < bestArea) {
          best = f;
          bestArea = area;
        }
      }
      final had = frameOf(id);
      if (had == best) continue;
      had?.members!.remove(id);
      if (best != null) (best.members ??= []).add(id);
    }
  }

  factory Board.fromJson(Map<String, Object?> json) {
    final board = Board(
      viewport: json['viewport'] == null
          ? null
          : BoardViewport.fromJson((json['viewport'] as Map).cast()),
      nodes: [
        for (final n in (json['nodes'] as List? ?? const []))
          BoardNode.fromJson((n as Map).cast()),
      ],
      edges: [
        for (final e in (json['edges'] as List? ?? const []))
          BoardEdge.fromJson((e as Map).cast()),
      ],
      foldAnswered: json['foldAnswered'] == true,
      edgeStyle: BoardEdge.styles.contains(json['edgeStyle']) ? json['edgeStyle'] as String : BoardEdge.curved,
      hide: json['hide'] is String && (json['hide'] as String).trim().isNotEmpty ? json['hide'] as String : null,
      hidden: [
        for (final h in (json['hidden'] as List? ?? const []))
          if (h is Map && h['node'] is Map) h.cast<String, Object?>(),
      ],
    );
    // Frames saved before they recorded their members hold what lies in
    // them.
    final older = [
      for (final f in board.nodes)
        if (f.type == BoardNodeType.frame && f.members == null) f,
    ];
    if (older.isNotEmpty) {
      for (final f in older) {
        f.members = [];
      }
      board.regroup([
        for (final n in board.nodes)
          if (board.frameOf(n.id) == null) n.id,
      ]);
    }
    return board;
  }

  Map<String, Object?> toJson() => {
    'version': formatVersion,
    'viewport': viewport.toJson(),
    if (foldAnswered) 'foldAnswered': true,
    if (edgeStyle != BoardEdge.curved) 'edgeStyle': edgeStyle,
    'hide': ?hide,
    if (hidden.isNotEmpty) 'hidden': hidden,
    'nodes': [for (final n in nodes) n.toJson()],
    'edges': [for (final e in edges) e.toJson()],
  };
}

double _num(Object? value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;

/// A rectangle as its edges.
typedef Box = ({double left, double top, double right, double bottom});

/// Part of a board, copied to be pasted on a board (this one or another,
/// in this project or another): its nodes and the connectors among them,
/// as text for the clipboard.
class BoardClip {
  BoardClip({required this.nodes, required this.edges});

  final List<BoardNode> nodes;
  final List<BoardEdge> edges;

  static const _marker = 'stormcenter/board-clip';

  /// The clip as clipboard text.
  String encode() => jsonEncode({
    'kind': _marker,
    'version': 1,
    'nodes': [for (final n in nodes) n.toJson()],
    'edges': [for (final e in edges) e.toJson()],
  });

  /// The clip in clipboard [text], or null when it holds none.
  static BoardClip? decode(String? text) {
    if (text == null || !text.contains(_marker)) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map || json['kind'] != _marker) return null;
      return BoardClip(
        nodes: [for (final n in json['nodes'] as List? ?? const []) BoardNode.fromJson((n as Map).cast())],
        edges: [for (final e in json['edges'] as List? ?? const []) BoardEdge.fromJson((e as Map).cast())],
      );
    } on Object {
      return null;
    }
  }

  /// What [ids] are on [board], with what frames among them hold, and the
  /// connectors whose ends all lie among them (a drawn line's free end
  /// counts as among them); plus connector [edge], when given, with its
  /// ends; and drawn lines [lines], with what they end on.
  static BoardClip of(Board board, Iterable<String> ids, {String? edge, Iterable<String> lines = const []}) {
    final take = <String>{};
    void add(String id) {
      final n = board.node(id);
      if (n == null || !take.add(id)) return;
      for (final m in n.members ?? const <String>[]) {
        add(m);
      }
    }

    ids.forEach(add);
    final asked = {?edge, ...lines};
    for (final e in board.edges) {
      if (!asked.contains(e.id)) continue;
      for (final end in [e.from, e.to]) {
        if (end.isNotEmpty) add(end);
      }
    }
    // A connector comes along when it touches what is taken and nothing
    // else (a free end touches nothing); those asked for always do.
    bool comes(BoardEdge x) {
      if (asked.contains(x.id)) return true;
      final ends = [x.from, x.to].where((end) => end.isNotEmpty);
      return ends.isNotEmpty && ends.every(take.contains);
    }

    return BoardClip(
      nodes: [for (final n in board.nodes) if (take.contains(n.id)) n],
      edges: [for (final x in board.edges) if (comes(x)) x],
    );
  }

  /// The box around what it holds, in board units.
  Box? get bounds {
    double? l, t, r, b;
    void take(double x0, double y0, double x1, double y1) {
      l = l == null ? x0 : math.min(l!, x0);
      t = t == null ? y0 : math.min(t!, y0);
      r = r == null ? x1 : math.max(r!, x1);
      b = b == null ? y1 : math.max(b!, y1);
    }

    for (final n in nodes) {
      take(n.x, n.y, n.x + n.w, n.y + n.h);
    }
    for (final e in edges) {
      for (final p in [?e.fromAt, ?e.toAt, ...e.points]) {
        take(p.$1, p.$2, p.$1, p.$2);
      }
    }
    return l == null ? null : (left: l!, top: t!, right: r!, bottom: b!);
  }
}
