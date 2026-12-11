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
    this.shape,
    this.color,
    this.view,
    this.members,
  });

  final String id;
  BoardNodeType type;
  double x;
  double y;
  double w;
  double h;
  String? artifact;
  String? text;

  /// `rect`, `ellipse`, `diamond` for shape nodes.
  String? shape;
  String? color;

  /// Inner viewport when this node renders another board.
  BoardViewport? view;

  /// The nodes a frame holds (frames only; other frames among them hold
  /// their own). Null on a frame read from a board saved before frames
  /// recorded them: [Board.fromJson] then works them out from where things
  /// lie.
  List<String>? members;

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
    color: json['color'] as String?,
    view: json['view'] == null
        ? null
        : BoardViewport.fromJson((json['view'] as Map).cast()),
    members: (json['members'] as List?)?.cast<String>().toList(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    if (artifact != null) 'artifact': artifact,
    if (text != null) 'text': text,
    if (shape != null) 'shape': shape,
    if (color != null) 'color': color,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    if (view != null) 'view': view!.toJson(),
    if (type == BoardNodeType.frame) 'members': members ?? const <String>[],
  };
}

class BoardEdge {
  BoardEdge({
    required this.id,
    required this.from,
    required this.to,
    this.label,
    this.relation,
  });

  final String id;
  String from;
  String to;
  String? label;

  /// Id of the relation this connector stands for, if any.
  String? relation;

  factory BoardEdge.fromJson(Map<String, Object?> json) => BoardEdge(
    id: json['id'] as String,
    from: json['from'] as String,
    to: json['to'] as String,
    label: json['label'] as String?,
    relation: json['relation'] as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from,
    'to': to,
    if (label != null) 'label': label,
    if (relation != null) 'relation': relation,
  };
}

class Board {
  Board({
    BoardViewport? viewport,
    List<BoardNode>? nodes,
    List<BoardEdge>? edges,
    this.foldAnswered = false,
  }) : viewport = viewport ?? const BoardViewport(),
       nodes = nodes ?? [],
       edges = edges ?? [];

  static const formatVersion = 1;

  BoardViewport viewport;

  /// Answered questions are not shown as cards: the card of what answers
  /// them stands for them (see [Project.foldAnswered]).
  bool foldAnswered;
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

  /// A frame's place, as `(left, top, right, bottom)`.
  static Box boxOf(BoardNode n) => (left: n.x, top: n.y, right: n.x + n.w, bottom: n.y + n.h);

  /// Where a node counts as lying: the middle of its top (a card taller
  /// than its frame still lies in it).
  static (double, double) anchorOf(BoardNode n) => (n.x + n.w / 2, n.y + (n.h < 120 ? n.h / 2 : 60));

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
    'nodes': [for (final n in nodes) n.toJson()],
    'edges': [for (final e in edges) e.toJson()],
  };
}

double _num(Object? value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;

/// A rectangle as its edges.
typedef Box = ({double left, double top, double right, double bottom});
