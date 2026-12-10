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
/// and `sticky` are board-only drawing.
enum BoardNodeType {
  artifact,
  text,
  shape,
  sticky;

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
  }) : viewport = viewport ?? const BoardViewport(),
       nodes = nodes ?? [],
       edges = edges ?? [];

  static const formatVersion = 1;

  BoardViewport viewport;
  final List<BoardNode> nodes;
  final List<BoardEdge> edges;

  BoardNode? node(String id) {
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  factory Board.fromJson(Map<String, Object?> json) => Board(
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
  );

  Map<String, Object?> toJson() => {
    'version': formatVersion,
    'viewport': viewport.toJson(),
    'nodes': [for (final n in nodes) n.toJson()],
    'edges': [for (final e in edges) e.toJson()],
  };
}

double _num(Object? value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;
