import 'dart:math' as math;

import 'board.dart';

/// A shape of a Mermaid flowchart.
class MermaidNode {
  MermaidNode(this.id, {this.label, this.shape = 'rect', this.parent});

  final String id;

  /// Its words; null: its id.
  String? label;

  /// A board shape: `rect`, `ellipse`, `diamond`, `triangle` or `hexagon`.
  String shape;

  /// Drawn as a circle (width and height alike).
  bool round = false;

  /// The subgraph it lies in, if any.
  String? parent;

  /// Given a shape or words somewhere, not only named in a link.
  bool defined = false;

  final classes = <String>[];
  String? fill;
  String? stroke;

  String get text => label ?? id;
}

/// A link of a Mermaid flowchart.
class MermaidEdge {
  MermaidEdge(this.from, this.to, {this.label, this.heads = 'end', this.dash = 'solid', this.thick = false, this.hidden = false});

  String from;
  String to;
  final String? label;

  /// [BoardEdge.headKinds].
  final String heads;

  /// `solid` or `dotted`.
  final String dash;
  final bool thick;

  /// `~~~`: a link that only places things, drawn as nothing.
  final bool hidden;
  String? color;
}

/// A subgraph of a Mermaid flowchart: a frame on a board.
class MermaidSubgraph {
  MermaidSubgraph(this.id, this.title, {this.parent});
  final String id;
  final String title;
  final String? parent;

  /// Its own direction (`direction LR` inside it), if any.
  String? direction;
}

/// A Mermaid flowchart (`flowchart TD`, `graph LR`…), read with [parse],
/// laid out as board shapes, drawn lines and frames with [toBoard].
class MermaidChart {
  MermaidChart._();

  /// TB, BT, LR or RL.
  String direction = 'TB';

  /// The title in its front matter, if any.
  String? title;

  final nodes = <String, MermaidNode>{};
  final edges = <MermaidEdge>[];
  final subgraphs = <String, MermaidSubgraph>{};

  /// Statements it could not read (left out of the board).
  final skipped = <String>[];

  /// What each level (null: the top) holds, in the order things first
  /// appear: `n:<node>` and `s:<subgraph>`.
  final _levels = <String?, List<String>>{};

  /// Whether [text] starts like a Mermaid flowchart.
  static bool looksLike(String text) => _header.hasMatch(_strip(text).$1);

  static final _header = RegExp(r'^\s*(flowchart|graph)(?:[ \t]+(TB|TD|BT|LR|RL))?[ \t]*(?:;|\r?\n|$)', caseSensitive: false);

  /// [text] without front matter and `%%` comments; and its title.
  static (String, String?) _strip(String text) {
    var body = text.replaceAll('\r\n', '\n').trimLeft();
    String? title;
    final front = RegExp(r'^---\n([\s\S]*?)\n---[ \t]*\n').firstMatch(body);
    if (front != null) {
      title = RegExp(r'^title:\s*(.+)$', multiLine: true).firstMatch(front[1]!)?[1]?.trim();
      if (title != null && title.length > 1 && (title.startsWith('"') && title.endsWith('"') || title.startsWith("'") && title.endsWith("'"))) {
        title = title.substring(1, title.length - 1);
      }
      body = body.substring(front.end);
    }
    body = body.split('\n').where((l) => !l.trimLeft().startsWith('%%')).join('\n');
    return (body, title);
  }

  /// Reads flowchart [source]. Throws a [FormatException] when it is not
  /// a flowchart. What it cannot read lands in [skipped].
  static MermaidChart parse(String source) {
    final (body, title) = _strip(source);
    final head = _header.firstMatch(body);
    if (head == null) {
      final kind = RegExp(r'^\s*(\w+)').firstMatch(body)?[1];
      throw FormatException(
        kind == null ? 'Not a Mermaid diagram' : 'Only flowcharts ("flowchart" or "graph") can be read, not "$kind"',
      );
    }
    final chart = MermaidChart._()
      ..title = title
      ..direction = _direction(head[2]) ?? 'TB';
    chart._read(body.substring(head.end));
    chart._finish();
    return chart;
  }

  static String? _direction(String? d) => switch (d?.toUpperCase()) {
    'TD' || 'TB' => 'TB',
    'BT' => 'BT',
    'LR' => 'LR',
    'RL' => 'RL',
    _ => null,
  };

  // ---------------------------------------------------------------- reading

  final _stack = <String>[];
  final _classStyles = <String, Map<String, String>>{};
  final _linkStyles = <Object, Map<String, String>>{};
  var _anonymous = 0;

  void _read(String body) {
    for (final line in body.split('\n')) {
      for (final statement in _statements(line)) {
        final s = statement.trim();
        if (s.isEmpty) continue;
        // A statement read halfway leaves nothing behind.
        final nodesBefore = Map.of(nodes);
        final parentsBefore = {for (final n in nodes.values) n.id: n.parent};
        final levelsBefore = {for (final e in _levels.entries) e.key: [...e.value]};
        final edgesBefore = edges.length;
        var ok = false;
        try {
          ok = _statement(s);
        } on FormatException {
          ok = false;
        }
        if (ok) continue;
        skipped.add(s);
        nodes
          ..clear()
          ..addAll(nodesBefore);
        for (final n in nodes.values) {
          n.parent = parentsBefore[n.id];
        }
        _levels
          ..clear()
          ..addAll(levelsBefore);
        edges.removeRange(edgesBefore, edges.length);
      }
    }
  }

  /// [line] split at the semicolons outside quotes and brackets.
  static List<String> _statements(String line) {
    final out = <String>[];
    var depth = 0;
    var quoted = false;
    var start = 0;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (c == '"') quoted = !quoted;
      if (quoted) continue;
      if ('[({'.contains(c)) depth++;
      if ('])}'.contains(c) && depth > 0) depth--;
      if (c == ';' && depth == 0) {
        out.add(line.substring(start, i));
        start = i + 1;
      }
    }
    out.add(line.substring(start));
    return out;
  }

  bool _statement(String s) {
    final word = RegExp(r'^(\w+)\b\s*(.*)$').firstMatch(s);
    switch (word?[1]) {
      case 'end' when word![2]!.isEmpty:
        if (_stack.isNotEmpty) _stack.removeLast();
        return true;
      case 'subgraph':
        _subgraph(word![2]!.trim());
        return true;
      case 'direction':
        final d = _direction(word![2]!.trim());
        if (d == null) return false;
        if (_stack.isEmpty) {
          direction = d;
        } else {
          subgraphs[_stack.last]!.direction = d;
        }
        return true;
      case 'classDef':
        final m = RegExp(r'^(\S+)\s+(.+)$').firstMatch(word![2]!);
        if (m == null) return false;
        for (final c in m[1]!.split(',')) {
          _classStyles[c.trim()] = _styles(m[2]!);
        }
        return true;
      case 'class':
        final m = RegExp(r'^(\S+)\s+(\S+)$').firstMatch(word![2]!);
        if (m == null) return false;
        for (final id in m[1]!.split(',')) {
          _node(id.trim()).classes.add(m[2]!);
        }
        return true;
      case 'style':
        final m = RegExp(r'^(\S+)\s+(.+)$').firstMatch(word![2]!);
        if (m == null) return false;
        final styles = _styles(m[2]!);
        final n = _node(m[1]!);
        n.fill = _color(styles['fill']) ?? n.fill;
        n.stroke = _color(styles['stroke']) ?? n.stroke;
        return true;
      case 'linkStyle':
        final m = RegExp(r'^(\S+)\s+(.+)$').firstMatch(word![2]!);
        if (m == null) return false;
        for (final i in m[1]!.split(',')) {
          _linkStyles[int.tryParse(i.trim()) ?? i.trim()] = _styles(m[2]!);
        }
        return true;
      case 'click' || 'accTitle' || 'accDescr':
        return true;
    }
    return _chain(s);
  }

  void _subgraph(String rest) {
    String id;
    String title;
    if (rest.isEmpty) {
      id = 'subgraph-${++_anonymous}';
      title = '';
    } else {
      final named = RegExp(r'^([^\s\[\]"]+)\s*\[(.*)\]$').firstMatch(rest);
      if (rest.startsWith('"')) {
        title = _clean(_quoted(_Scan(rest)));
        id = title;
      } else if (named != null) {
        id = named[1]!;
        final words = named[2]!.trim();
        title = _clean(words.startsWith('"') ? _quoted(_Scan(words)) : words);
      } else {
        id = rest;
        title = rest;
      }
    }
    final parent = _stack.isEmpty ? null : _stack.last;
    if (!subgraphs.containsKey(id)) {
      subgraphs[id] = MermaidSubgraph(id, title, parent: parent);
      _levels.putIfAbsent(parent, () => []).add('s:$id');
    }
    _stack.add(id);
  }

  /// `A --> B`, `A & B -- label --> C --> D`, or a lone node.
  bool _chain(String s) {
    final scan = _Scan(s);
    var group = _group(scan);
    if (group == null) return false;
    while (true) {
      scan.skipSpace();
      if (scan.done) return true;
      final link = _link(scan);
      if (link == null) return false;
      final next = _group(scan);
      if (next == null) return false;
      for (final a in group!) {
        for (final b in next) {
          edges.add(
            MermaidEdge(a, b, label: link.label, heads: link.heads, dash: link.dash, thick: link.thick, hidden: link.hidden),
          );
        }
      }
      group = next;
    }
  }

  List<String>? _group(_Scan scan) {
    final out = <String>[];
    while (true) {
      scan.skipSpace();
      final id = _nodeRef(scan);
      if (id == null) return null;
      out.add(id);
      scan.skipSpace();
      if (!scan.take('&')) return out;
    }
  }

  static final _id = RegExp(r'[\p{L}\p{N}_$]+(?:[-.][\p{L}\p{N}_$]+)*', unicode: true);

  /// The openers of a node's shape, longest first, with their closers and
  /// the board shape they become.
  static const _shapes = [
    ('(((', ')))', 'circle'),
    ('((', '))', 'circle'),
    ('([', '])', 'ellipse'),
    ('[[', ']]', 'rect'),
    ('[(', ')]', 'rect'),
    ('[/', null, 'rect'),
    ('[\\', null, 'rect'),
    ('{{', '}}', 'hexagon'),
    ('[', ']', 'rect'),
    ('(', ')', 'rect'),
    ('{', '}', 'diamond'),
    ('>', ']', 'rect'),
  ];

  /// A node: its id, then maybe its shape and words, then maybe
  /// `:::class`. Returns its id.
  String? _nodeRef(_Scan scan) {
    final m = _id.matchAsPrefix(scan.s, scan.i);
    if (m == null) return null;
    final id = m[0]!;
    scan.i = m.end;
    final n = _node(id);
    if (scan.rest.startsWith('@{')) {
      scan.i += 2;
      final props = _until(scan, '}');
      final label = RegExp(r'''label:\s*(?:"([^"]*)"|'([^']*)'|([^,]+))''').firstMatch(props);
      if (label != null) n.label = _clean(label[1] ?? label[2] ?? label[3]!.trim());
      final shape = RegExp(r'shape:\s*([\w-]+)').firstMatch(props)?[1];
      if (shape != null) _setShape(n, _namedShape(shape));
      n.defined = true;
    } else {
      for (final (open, close, shape) in _shapes) {
        if (!scan.rest.startsWith(open)) continue;
        scan.i += open.length;
        final String text;
        if (close == null) {
          // Parallelograms and trapezoids: [/…/], [\…\], [/…\], [\…/].
          final end = RegExp(r'[/\\]\]').firstMatch(scan.rest);
          if (end == null) throw const FormatException('unclosed shape');
          text = scan.rest.substring(0, end.start);
          scan.i += end.end;
        } else {
          text = _until(scan, close);
        }
        n.label = _clean(text.trim().startsWith('"') ? _quoted(_Scan(text.trim())) : text);
        _setShape(n, shape);
        n.defined = true;
        break;
      }
    }
    if (scan.take(':::')) {
      final c = RegExp(r'[\w-]+').matchAsPrefix(scan.s, scan.i);
      if (c != null) {
        n.classes.add(c[0]!);
        scan.i = c.end;
      }
    }
    return id;
  }

  static void _setShape(MermaidNode n, String shape) {
    n.round = shape == 'circle';
    n.shape = shape == 'circle' ? 'ellipse' : shape;
  }

  static String _namedShape(String name) => switch (name) {
    'circle' || 'circ' || 'dbl-circ' || 'double-circle' || 'sm-circ' || 'small-circle' || 'fr-circ' => 'circle',
    'diam' || 'diamond' || 'decision' || 'question' => 'diamond',
    'tri' || 'triangle' || 'extract' => 'triangle',
    'stadium' || 'pill' || 'terminal' => 'ellipse',
    'hex' || 'hexagon' || 'prepare' => 'hexagon',
    _ => 'rect',
  };

  MermaidNode _node(String id) {
    final parent = _stack.isEmpty ? null : _stack.last;
    final n = nodes[id];
    if (n == null) {
      _levels.putIfAbsent(parent, () => []).add('n:$id');
      return nodes[id] = MermaidNode(id, parent: parent);
    }
    // Named first outside any subgraph, then inside one: it moves in.
    if (n.parent == null && parent != null) {
      _levels[null]?.remove('n:$id');
      _levels.putIfAbsent(parent, () => []).add('n:$id');
      n.parent = parent;
    }
    return n;
  }

  static final _fullLink = RegExp(r'([<ox])?(-\.+-|-{2,}|={2,})(>|[ox](?![\p{L}\p{N}_]))', unicode: true);
  static final _plainLink = RegExp(r'([<ox])?(-\.+-|-{3,}|={3,})');
  static final _openLink = RegExp(r'([<ox])?(--|==|-\.)(?=\s|")');

  ({String? label, String heads, String dash, bool thick, bool hidden})? _link(_Scan scan) {
    if (RegExp(r'~{3,}').matchAsPrefix(scan.s, scan.i) case final m?) {
      scan.i = m.end;
      return (label: null, heads: 'none', dash: 'solid', thick: false, hidden: true);
    }
    String? start, body, end, label;
    if (_fullLink.matchAsPrefix(scan.s, scan.i) case final m?) {
      (start, body, end) = (m[1], m[2], m[3]);
      scan.i = m.end;
    } else if (_plainLink.matchAsPrefix(scan.s, scan.i) case final m?) {
      (start, body) = (m[1], m[2]);
      scan.i = m.end;
    } else if (_openLink.matchAsPrefix(scan.s, scan.i) case final m?) {
      // A -- words --> B
      (start, body) = (m[1], m[2]);
      final close = switch (body) {
        '--' => RegExp(r'-{2,}(>|[ox](?![\p{L}\p{N}_]))|-{3,}', unicode: true),
        '==' => RegExp(r'={2,}(>|[ox](?![\p{L}\p{N}_]))|={3,}', unicode: true),
        _ => RegExp(r'\.-+(>|[ox](?![\p{L}\p{N}_]))?', unicode: true),
      };
      final rest = scan.s.substring(m.end);
      final found = close.firstMatch(rest);
      if (found == null) return null;
      final words = rest.substring(0, found.start).trim();
      label = _clean(words.startsWith('"') ? _quoted(_Scan(words)) : words);
      end = found[1];
      scan.i = m.end + found.end;
    } else {
      return null;
    }
    scan.skipSpace();
    if (scan.take('|')) {
      final words = _until(scan, '|').trim();
      label = _clean(words.startsWith('"') ? _quoted(_Scan(words)) : words);
    }
    final atStart = start != null;
    final atEnd = end != null;
    return (
      label: label == null || label.isEmpty ? null : label,
      heads: atStart && atEnd ? 'both' : (atStart ? 'start' : (atEnd ? 'end' : 'none')),
      dash: body!.contains('.') ? 'dotted' : 'solid',
      thick: body.contains('='),
      hidden: false,
    );
  }

  static String _until(_Scan scan, String close) {
    final at = scan.s.indexOf(close, scan.i);
    if (at < 0) throw const FormatException('unclosed');
    final text = scan.s.substring(scan.i, at);
    scan.i = at + close.length;
    return text;
  }

  static String _quoted(_Scan scan) {
    scan.skipSpace();
    if (!scan.take('"')) return scan.rest;
    return _until(scan, '"');
  }

  /// Words as shown: `<br>` breaks lines, other tags, markdown-string
  /// backticks and icons go, entities become their characters.
  static String _clean(String text) {
    var t = text.trim();
    if (t.length > 1 && t.startsWith('`') && t.endsWith('`')) t = t.substring(1, t.length - 1).replaceAll('**', '');
    t = t
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'fa[bklrs]?:fa-[\w-]+\s*'), '')
        .replaceAll(RegExp(r'\\n'), '\n');
    t = t.replaceAllMapped(RegExp(r'#(\w+);'), (m) {
      final code = int.tryParse(m[1]!);
      if (code != null) return String.fromCharCode(code);
      return switch (m[1]) {
        'quot' => '"',
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'nbsp' => ' ',
        _ => m[0]!,
      };
    });
    return t.split('\n').map((l) => l.trim()).join('\n').trim();
  }

  static Map<String, String> _styles(String text) => {
    for (final part in text.split(RegExp(r'[,;]')))
      if (part.contains(':')) part.substring(0, part.indexOf(':')).trim(): part.substring(part.indexOf(':') + 1).trim(),
  };

  static const _named = {
    'red': '#e5534b',
    'white': '#ffffff',
    'black': '#000000',
    'grey': 'gray',
    'lightblue': '#add8e6',
    'lightgreen': '#90ee90',
    'lightgray': '#d3d3d3',
    'lightgrey': '#d3d3d3',
  };

  /// A Mermaid colour as a board colour, or null.
  static String? _color(String? c) {
    if (c == null) return null;
    final v = c.trim().toLowerCase();
    final hex = RegExp(r'^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$').firstMatch(v)?[1];
    if (hex != null) {
      return hex.length == 3 ? '#${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}' : '#${hex.substring(0, 6)}';
    }
    if (boardColors.contains(v)) return v;
    return _named[v];
  }

  /// Ties up what reading left open: classes become colours, names of
  /// subgraphs used in links become those subgraphs.
  void _finish() {
    for (final n in nodes.values) {
      for (final c in ['default', ...n.classes]) {
        final s = _classStyles[c];
        if (s == null) continue;
        n.fill ??= _color(s['fill']);
        n.stroke ??= _color(s['stroke']);
      }
    }
    for (final (i, e) in edges.where((e) => !e.hidden).indexed) {
      e.color = _color((_linkStyles[i] ?? _linkStyles['default'])?['stroke']);
    }
    for (final id in subgraphs.keys) {
      final n = nodes[id];
      if (n == null || n.defined) continue;
      nodes.remove(id);
      _levels[n.parent]?.remove('n:$id');
    }
  }

  // ---------------------------------------------------------------- layout

  static const _charWidth = 8.2;
  static const _lineHeight = 20.0;
  static const _wrapAt = 260.0;

  /// A node's size on a board, from its words and shape.
  static (double, double) _size(MermaidNode n) {
    final lines = n.text.split('\n');
    var rows = 0;
    var widest = 0.0;
    for (final l in lines) {
      final w = l.length * _charWidth;
      rows += math.max(1, (w / _wrapAt).ceil());
      widest = math.max(widest, math.min(w, _wrapAt));
    }
    var w = math.max(120.0, widest + 40);
    var h = math.max(60.0, rows * _lineHeight + 30);
    switch (n.shape) {
      case 'diamond':
        w *= 1.45;
        h *= 1.6;
      case 'triangle':
        w *= 1.5;
        h *= 1.7;
      case 'ellipse':
        w *= 1.2;
        h *= 1.25;
      case 'hexagon':
        w *= 1.25;
    }
    if (n.round) w = h = math.max(w, h);
    return (w.roundToDouble(), h.roundToDouble());
  }

  /// The chart as board nodes and lines, laid out from (0, 0): shapes in
  /// layers along its direction, subgraphs as frames around what they hold.
  BoardClip toBoard() {
    final size = <String, (double, double)>{};
    final rel = <String, (double, double)>{};
    final parentOf = <String, String?>{
      for (final n in nodes.values) 'n:${n.id}': n.parent,
      for (final s in subgraphs.values) 's:${s.id}': s.parent,
    };
    for (final n in nodes.values) {
      size['n:${n.id}'] = _size(n);
    }

    /// The item at level [sg] that holds [key], if [key] lies under it.
    String? itemAt(String? sg, String key) {
      var k = key;
      for (var guard = 0; guard < 100; guard++) {
        final p = parentOf[k];
        if (p == sg) return k;
        if (p == null) return null;
        k = 's:$p';
      }
      return null;
    }

    String keyOf(String id) => subgraphs.containsKey(id) && !nodes.containsKey(id) ? 's:$id' : 'n:$id';

    void lay(String? sg, String dir) {
      final items = [..._levels[sg] ?? const <String>[]];
      for (final k in items) {
        if (k.startsWith('s:')) {
          final s = subgraphs[k.substring(2)]!;
          lay(s.id, s.direction ?? dir);
        }
      }
      final links = <(String, String, bool)>[];
      for (final e in edges) {
        final a = itemAt(sg, keyOf(e.from));
        final b = itemAt(sg, keyOf(e.to));
        if (a == null || b == null || a == b) continue;
        links.add((a, b, e.label != null));
      }
      final laid = _layered(items, size, links, dir);
      rel.addAll(laid.at);
      if (sg != null) {
        final empty = items.isEmpty;
        size['s:$sg'] = empty
            ? (300, 200)
            : (laid.w + 2 * Board.framePadding, laid.h + 2 * Board.framePadding + Board.frameTitleBand);
      }
    }

    lay(null, direction);

    // Positions from relative to absolute, outside in.
    final at = <String, (double, double)>{};
    void place(String? sg, double ox, double oy) {
      for (final k in _levels[sg] ?? const <String>[]) {
        final (x, y) = rel[k] ?? (0, 0);
        at[k] = (ox + x, oy + y);
        if (k.startsWith('s:')) {
          place(k.substring(2), ox + x + Board.framePadding, oy + y + Board.framePadding + Board.frameTitleBand);
        }
      }
    }

    place(null, 0, 0);

    final frames = <BoardNode>[];
    void frame(String? sg) {
      for (final k in _levels[sg] ?? const <String>[]) {
        if (!k.startsWith('s:')) continue;
        final s = subgraphs[k.substring(2)]!;
        final (x, y) = at[k]!;
        final (w, h) = size[k]!;
        frames.add(
          BoardNode(
            id: k,
            type: BoardNodeType.frame,
            text: s.title,
            x: x,
            y: y,
            w: w,
            h: h,
            members: [..._levels[s.id] ?? const <String>[]],
          ),
        );
        frame(s.id);
      }
    }

    frame(null);
    final shapes = [
      for (final n in nodes.values)
        BoardNode(
          id: 'n:${n.id}',
          type: BoardNodeType.shape,
          // A hexagon is the board's polygon of six sides.
          shape: n.shape == 'hexagon' ? 'polygon' : n.shape,
          sides: n.shape == 'hexagon' ? 6 : null,
          text: n.text,
          color: n.fill,
          stroke: n.stroke,
          x: at['n:${n.id}']!.$1,
          y: at['n:${n.id}']!.$2,
          w: size['n:${n.id}']!.$1,
          h: size['n:${n.id}']!.$2,
        ),
    ];
    final lines = <BoardEdge>[];
    for (final e in edges) {
      if (e.hidden) continue;
      final a = keyOf(e.from), b = keyOf(e.to);
      if (a == b) continue;
      lines.add(
        BoardEdge(
          id: 'e${lines.length}',
          from: a,
          to: b,
          kind: BoardEdge.line,
          label: e.label,
          heads: e.heads,
          dash: e.dash,
          width: e.thick ? 3.5 : null,
          color: e.color,
          style: BoardEdge.curved,
        ),
      );
    }
    return BoardClip(nodes: [...frames, ...shapes], edges: lines);
  }

  /// Lays [items] out in layers along [dir], following [links] (from,
  /// to, labelled): positions of their top-left corners from (0, 0), and
  /// the room they take.
  static ({Map<String, (double, double)> at, double w, double h}) _layered(
    List<String> items,
    Map<String, (double, double)> size,
    List<(String, String, bool)> links,
    String dir,
  ) {
    if (items.isEmpty) return (at: const {}, w: 0, h: 0);
    final across = dir == 'LR' || dir == 'RL';
    double along(String k) => across ? size[k]!.$1 : size[k]!.$2;
    double wide(String k) => across ? size[k]!.$2 : size[k]!.$1;

    // Cycles broken: a link back up the depth-first path is turned round.
    final out = {for (final k in items) k: <String>[]};
    for (final (a, b, _) in links) {
      out[a]!.add(b);
    }
    final state = <String, int>{};
    final succ = {for (final k in items) k: <String>{}};
    final pred = {for (final k in items) k: <String>{}};
    void visit(String k) {
      state[k] = 1;
      for (final t in out[k]!) {
        if (state[t] == 1) {
          succ[t]!.add(k);
          pred[k]!.add(t);
        } else {
          succ[k]!.add(t);
          pred[t]!.add(k);
          if (state[t] == null) visit(t);
        }
      }
      state[k] = 2;
    }

    for (final k in items) {
      if (state[k] == null) visit(k);
    }

    // Layers: the longest path from a start; a start leading somewhere
    // comes down to just above where it leads.
    final rank = <String, int>{};
    int rankOf(String k) => rank[k] ??= pred[k]!.isEmpty ? 0 : pred[k]!.map((p) => rankOf(p) + 1).reduce(math.max);
    for (final k in items) {
      rankOf(k);
    }
    for (final k in items) {
      if (pred[k]!.isEmpty && succ[k]!.isNotEmpty) rank[k] = succ[k]!.map((s) => rank[s]! - 1).reduce(math.min);
    }
    final top = rank.values.reduce(math.max);
    final layers = [for (var r = 0; r <= top; r++) <String>[]];
    for (final k in items) {
      layers[rank[k]!].add(k);
    }

    // Order inside layers: a few sweeps putting each at the mean place of
    // what it joins in the layers before (down) or after (up).
    final index = <String, double>{};
    void number() {
      for (final layer in layers) {
        for (final (i, k) in layer.indexed) {
          index[k] = i.toDouble();
        }
      }
    }

    number();
    for (var sweep = 0; sweep < 8; sweep++) {
      final down = sweep.isEven;
      for (final layer in down ? layers.skip(1) : layers.reversed.skip(1)) {
        final bc = <String, double>{};
        for (final k in layer) {
          final ns = [
            for (final n in {...pred[k]!, ...succ[k]!})
              if (down ? rank[n]! < rank[k]! : rank[n]! > rank[k]!) index[n]!,
          ];
          bc[k] = ns.isEmpty ? index[k]! : ns.reduce((a, b) => a + b) / ns.length;
        }
        _stableSort(layer, (a, b) => bc[a]!.compareTo(bc[b]!));
        for (final (i, k) in layer.indexed) {
          index[k] = i.toDouble();
        }
      }
    }

    // Along: each layer as thick as its thickest; more room under a
    // layer that labelled links leave.
    final gapAlong = across ? 100.0 : 70.0;
    final labelRoom = across ? 90.0 : 30.0;
    final start = <double>[];
    var pos = 0.0;
    for (var r = 0; r <= top; r++) {
      start.add(pos);
      final thick = layers[r].map(along).reduce(math.max);
      final labelled = links.any((l) => l.$3 && {rank[l.$1]!, rank[l.$2]!}.reduce(math.min) <= r && {rank[l.$1]!, rank[l.$2]!}.reduce(math.max) > r);
      pos += thick + gapAlong + (labelled ? labelRoom : 0);
    }
    final length = pos - gapAlong;

    // Across: packed, then pulled towards what each joins, keeping order.
    const gap = 50.0;
    final centre = <String, double>{};
    for (final layer in layers) {
      var x = 0.0;
      for (final k in layer) {
        centre[k] = x + wide(k) / 2;
        x += wide(k) + gap;
      }
    }
    for (var round = 0; round < 6; round++) {
      final down = round.isEven;
      for (final layer in down ? layers.skip(1) : layers.reversed.skip(1)) {
        final want = <String, double>{};
        for (final k in layer) {
          final ns = [
            for (final n in {...pred[k]!, ...succ[k]!})
              if (down ? rank[n]! < rank[k]! : rank[n]! > rank[k]!) centre[n]!,
          ];
          want[k] = ns.isEmpty ? centre[k]! : ns.reduce((a, b) => a + b) / ns.length;
        }
        final left = <double>[];
        var edge = double.negativeInfinity;
        for (final k in layer) {
          final c = math.max(want[k]!, edge + wide(k) / 2);
          left.add(c);
          edge = c + wide(k) / 2 + gap;
        }
        final right = List<double>.filled(layer.length, 0);
        edge = double.infinity;
        for (var i = layer.length - 1; i >= 0; i--) {
          final k = layer[i];
          final c = math.min(want[k]!, edge - wide(k) / 2);
          right[i] = c;
          edge = c - wide(k) / 2 - gap;
        }
        for (final (i, k) in layer.indexed) {
          centre[k] = (left[i] + right[i]) / 2;
        }
      }
    }
    final low = items.map((k) => centre[k]! - wide(k) / 2).reduce(math.min);
    final high = items.map((k) => centre[k]! + wide(k) / 2).reduce(math.max);

    final at = <String, (double, double)>{};
    for (final k in items) {
      final r = rank[k]!;
      final thick = layers[r].map(along).reduce(math.max);
      var a = start[r] + (thick - along(k)) / 2;
      if (dir == 'BT' || dir == 'RL') a = length - a - along(k);
      final c = (centre[k]! - wide(k) / 2 - low).roundToDouble();
      at[k] = across ? (a.roundToDouble(), c) : (c, a.roundToDouble());
    }
    final breadth = high - low;
    return (at: at, w: across ? length : breadth, h: across ? breadth : length);
  }
}

/// A stable sort (insertion; layers are short).
void _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  for (var i = 1; i < list.length; i++) {
    final v = list[i];
    var j = i - 1;
    while (j >= 0 && compare(list[j], v) > 0) {
      list[j + 1] = list[j];
      j--;
    }
    list[j + 1] = v;
  }
}

class _Scan {
  _Scan(this.s);
  final String s;
  int i = 0;

  bool get done => i >= s.length;
  String get rest => s.substring(i);

  void skipSpace() {
    while (i < s.length && (s[i] == ' ' || s[i] == '\t')) {
      i++;
    }
  }

  bool take(String t) {
    if (!s.startsWith(t, i)) return false;
    i += t.length;
    return true;
  }
}

/// Notes for a board drawn from Mermaid [source]: the source, kept as a
/// `mermaid` code block.
String mermaidNotes(String source) {
  final text = source.replaceAll('\r\n', '\n').trim();
  var fence = '```';
  while (text.contains(fence)) {
    fence += '`';
  }
  return 'Drawn from this Mermaid flowchart:\n\n${fence}mermaid\n$text\n$fence\n';
}

/// The Mermaid source in board notes made by [mermaidNotes] (or any
/// markdown's first `mermaid` code block), or null.
String? mermaidIn(String markdown) {
  final m = RegExp(r'^(`{3,})mermaid[ \t]*\r?\n([\s\S]*?)\r?\n\1[ \t]*$', multiLine: true).firstMatch(markdown);
  return m?[2];
}
