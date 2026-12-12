import 'dart:async';
import 'dart:math' as math;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../comments_panel.dart';
import '../dialogs.dart';
import '../filter_editor.dart';
import '../media.dart' show pixelStep;
import '../media_import.dart';
import '../style.dart';
import '../document/document_view.dart';
import 'board_inspector.dart';
import 'board_nodes.dart';
import 'board_painters.dart';
import '../toast.dart';
import '../clipped_text.dart';

enum BoardTool { select, note, frame, sticky, text, rect, ellipse, polygon, line, arrow, comment }

enum _Drag { none, pan, move, resize, scale, connect, marquee, frame, bend, shape, line, lineEnd, lineMove }

const _minZoom = 0.03;

/// Below this zoom, groups are drawn as tiles: their name and what they
/// hold, without their cards.
const _tileZoom = 0.2;
const _maxZoom = 4.0;

/// An interactive whiteboard. The same widget renders nested boards inside
/// artifact nodes ([depth] > 0), each with its own viewport.
///
/// Wheel zooms around the cursor; dragging the background pans (shift-drag
/// selects with a rectangle); double-click edits text, opens an artifact, or
/// enters a nested board; drag the round handle of a selected node onto
/// another node to connect them.
class BoardCanvas extends StatefulWidget {
  const BoardCanvas({
    super.key,
    required this.boardId,
    this.depth = 0,
    this.ancestors = const {},
    this.interactive = true,
    this.initialView,
    this.onViewChanged,
    this.onExit,
    this.onStateChanged,
  });

  final String boardId;
  final int depth;
  final Set<String> ancestors;
  final bool interactive;
  final BoardViewport? initialView;
  final void Function(BoardViewport view)? onViewChanged;
  final VoidCallback? onExit;

  /// Called when zoom, tool or selection change (for an outer toolbar).
  final VoidCallback? onStateChanged;

  @override
  State<BoardCanvas> createState() => BoardCanvasState();
}

class BoardCanvasState extends State<BoardCanvas> {
  Board? _board;
  int _revision = -1;

  Offset _pan = Offset.zero;
  double _zoom = 1;
  bool _viewReady = false;
  Size _size = Size.zero;

  final _selected = <String>{};
  String? _selectedEdge;

  /// Drawn lines selected along with the nodes (taken in an area, or
  /// Shift-clicked): they move, copy and go with them. They count only
  /// while the node selection is the one they were chosen with.
  final _lines = <String>{};
  Set<String> _linesWith = const {};
  Set<String> get _selectedLines =>
      _lines.isNotEmpty && _selectedEdge == null && setEquals(_selected, _linesWith) ? _lines : const {};
  void _setLines(Iterable<String> ids) {
    _lines
      ..clear()
      ..addAll(ids);
    _linesWith = {..._selected};
  }

  /// Where the selected lines' free ends and bends were when a move began.
  final _originLines = <String, (BoardPoint?, BoardPoint?, List<BoardPoint>)>{};
  BoardTool _tool = BoardTool.select;

  _Drag _drag = _Drag.none;
  Offset _dragStart = Offset.zero;
  final _origin = <String, Offset>{};

  /// While nodes move: the bends of the connectors whose two ends move, as
  /// they were, by connector id (they move along).
  final _originBends = <String, List<BoardPoint>>{};

  /// The bend being dragged on the selected connector, and whether the
  /// press pulled it out (a click that does not drag takes it back).
  int _bend = -1;
  bool _bendNew = false;
  /// A resize: the corner dragged (as [OverlayPainter.corners] numbers
  /// them) and the node's box before it, in world units.
  int _resizeCorner = 2;
  Rect _originBox = Rect.zero;
  bool _dragMoved = false;
  String? _connectFrom;
  Offset? _connectTo;
  String? _connectTarget;
  Offset? _marqueeStart;
  Rect? _marquee;

  /// What was selected before a selection box started (Shift adds to it).
  Set<String> _marqueeBase = {};
  Set<String> _marqueeLines = {};

  /// The shape being drawn with a shape tool, on screen.
  Rect? _drawnShape;

  /// Where the mouse last was over the board, on screen: pastes land there.
  Offset? _pointer;

  /// Whether files are being dragged over the board from the desktop.
  bool _filesOver = false;

  /// A line being drawn with the Line or Arrow tool: the node it starts on
  /// (or none), where it starts (world), the cursor (screen) and the node
  /// under it.
  String? _lineFrom;
  Offset _lineFromAt = Offset.zero;
  Offset? _lineCursor;
  String? _lineTarget;

  /// The end of the selected line being dragged: its start, or its end.
  bool _lineEndIsStart = false;

  /// A free line being moved: its ends and bends before the move (world).
  BoardPoint? _lineOriginFrom;
  BoardPoint? _lineOriginTo;
  List<BoardPoint> _lineOriginPoints = const [];

  String? _editing;
  String? _focusedNested;

  /// A short note over the board on going into a card to use it in place:
  /// what it is, and how to come back out. It fades after a few seconds.
  String? _nestedHint;
  Timer? _nestedHintTimer;

  /// The comment thread picked on the board, by its bubble: Delete
  /// deletes it.
  String? _selectedThread;

  /// A press on a member of a group picked whole: unless it drags, it
  /// picks that member (or line) alone, to work on it inside the group.
  String? _enterOnUp;
  bool _enterLine = false;

  /// A group being scaled: each node's box and word size, and each line's
  /// ends and bends, as they were (world units).
  final _scaleNodes = <String, (Rect, double?)>{};
  final _scaleEdges = <String, (BoardPoint?, BoardPoint?, List<BoardPoint>)>{};

  /// The comment card open on the board: a new comment at its pin, or a
  /// thread (from its bubble).
  ({BoardPin pin, String? thread})? _commentCard;

  void _openComment(BoardPin pin, {String? thread}) {
    setState(() => _commentCard = (pin: pin, thread: thread));
    widget.onStateChanged?.call();
  }

  /// The card under the mouse: its connectors stand out, and its title
  /// shows when the card is too small to read.
  String? _hovered;

  /// Zoomed out, the group tile each hidden node is drawn under (see
  /// [_tileZoom]), by node id; set on each build.
  Map<String, BoardNode> _tileOf = const {};

  /// The outermost groups with members, drawn as tiles, by id.
  Set<String> _tiles = const {};

  void _computeTiles(Board board) {
    if (_zoom >= _tileZoom || widget.depth > 0) {
      _tileOf = const {};
      _tiles = const {};
      return;
    }
    final of = <String, BoardNode>{};
    final tiles = <String>{};
    for (final f in board.nodes) {
      if (!_fitted(f) || board.frameOf(f.id) != null) continue;
      tiles.add(f.id);
      for (final n in board.inside(f)) {
        of[n.id] = f;
      }
    }
    _tileOf = of;
    _tiles = tiles;
  }

  /// The frame a drag would drop the moved nodes into, shown outlined.
  String? _dropFrame;

  /// Document cards drawn unseen in full this frame, to measure their text
  /// (see [fitCards]).
  Map<String, BoardNode> _measuring = const {};
  Timer? _nestedViewSave;

  /// The current press is a right-click (a menu unless it pans).
  bool _secondary = false;

  /// The current press landed on a block handle of a document card: the
  /// handle drags the block, so the canvas leaves the press alone.
  bool _blockPress = false;

  Duration? _lastDownTime;
  Offset? _lastDownPos;
  MouseCursor _cursor = SystemMouseCursors.basic;
  final _focus = FocusNode(debugLabel: 'board');

  double get zoom => _zoom;
  BoardTool get tool => _tool;

  /// The ids of the selected nodes.
  Set<String> get selection => Set.unmodifiable(_selected);
  Workspace get _ws => WorkspaceScope.read(context);

  set tool(BoardTool value) {
    setState(() => _tool = value);
    widget.onStateChanged?.call();
  }

  @override
  void dispose() {
    _nestedViewSave?.cancel();
    _nestedHintTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- geometry

  Offset _toWorld(Offset screen) => (screen - _pan) / _zoom;

  Rect _worldRect(BoardNode n) => Rect.fromLTWH(n.x, n.y, n.w, n.h);

  Rect _screenRect(BoardNode n) =>
      Rect.fromLTWH(n.x * _zoom + _pan.dx, n.y * _zoom + _pan.dy, n.w * _zoom, n.h * _zoom);

  BoardNode? _hitNode(Offset world, {String? except}) {
    final nodes = [
      for (final n in _board?.nodes ?? const <BoardNode>[])
        if (!_tileOf.containsKey(n.id)) n,
    ];
    for (var i = nodes.length - 1; i >= 0; i--) {
      final n = nodes[i];
      if (n.type != BoardNodeType.frame && n.id != except && _worldRect(n).contains(world)) return n;
    }
    // A group drawn as a tile is picked up anywhere.
    for (final n in nodes) {
      if (_tiles.contains(n.id) && n.id != except && _worldRect(n).contains(world)) return n;
    }
    // Frames lie under everything, and are picked up by their title or
    // their edge: inside them is free for panning and selecting.
    final frames = [
      for (final n in nodes)
        if (n.type == BoardNodeType.frame && n.id != except && _worldRect(n).contains(world)) n,
    ]..sort((a, b) => (a.w * a.h).compareTo(b.w * b.h));
    final edge = 10 / _zoom;
    for (final f in frames) {
      final r = _worldRect(f);
      if (world.dy < r.top + Project.frameTitleBand || !r.deflate(edge).contains(world)) return f;
    }
    // A title drawn above its frame, zoomed out.
    final screen = world * _zoom + _pan;
    for (var i = nodes.length - 1; i >= 0; i--) {
      final n = nodes[i];
      if (n.type == BoardNodeType.frame && n.id != except && _frameLabel(n).rect.contains(screen)) return n;
    }
    return null;
  }

  /// Where frame [f]'s title goes on screen, and its font size: in the
  /// frame's title band when it fits there, else just above the frame.
  ({Rect rect, double size}) _frameLabel(BoardNode f) {
    final r = _screenRect(f);
    final size = (28 * _zoom).clamp(13.0, 40.0);
    final height = size * 1.2;
    final band = Project.frameTitleBand * _zoom;
    final inside = band >= height + 8;
    final top = inside ? r.top + (band - height) / 2 : r.top - height - 4;
    final left = r.left + (inside ? 28 * _zoom : 2);
    return (rect: Rect.fromLTWH(left, top, math.max(0, r.right - left - 8), height), size: size);
  }

  /// A frame that holds something: it fits its members, not a size of its
  /// own.
  bool _fitted(BoardNode n) => n.type == BoardNodeType.frame && (n.members?.isNotEmpty ?? false);

  /// The frame the dragged selection would join if dropped now: the
  /// innermost one under the first dragged node's anchor, as frames lay
  /// before the drag (null if that is the frame it is already in).
  String? _frameUnder(Board board) {
    final moved = board.nodes.where((n) => _selected.contains(n.id)).firstOrNull;
    if (moved == null) return null;
    final (ax, ay) = Board.anchorOf(moved);
    BoardNode? best;
    for (final f in board.nodes) {
      if (f.type != BoardNodeType.frame || _origin.containsKey(f.id)) continue;
      if (!_worldRect(f).contains(Offset(ax, ay))) continue;
      if (best == null || f.w * f.h < best.w * best.h) best = f;
    }
    return best == null || board.frameOf(moved.id) == best ? null : best.id;
  }

  /// A frame's colour: its own, else that of the topic most of its cards
  /// share.
  Color? _frameTint(Board board, BoardNode f) {
    if (namedColor(f.color) case final c?) return c;
    final counts = <String, int>{};
    final colors = <String, Color>{};
    for (final n in board.inside(f)) {
      final a = _ws.project.artifact(n.artifact ?? '');
      if ((a == null ? null : topicOf(_ws.project, a)) case (final key, final color)) {
        colors[key] = color;
        counts.update(key, (c) => c + 1, ifAbsent: () => 1);
      }
    }
    if (counts.isEmpty) return null;
    return colors[counts.entries.reduce((a, b) => b.value > a.value ? b : a).key];
  }

  /// [nodes] with what the frames among them hold.
  Set<String> _withContents(Iterable<BoardNode> nodes) {
    final board = _board;
    return {
      for (final n in nodes) ...[
        n.id,
        if (n.type == BoardNodeType.frame && board != null) ...board.inside(n).map((c) => c.id),
      ],
    };
  }

  /// With the spotlight on and something selected, what stays lit: the
  /// selected cards (with what selected frames hold, or the two ends of a
  /// selected connector), the cards connected to them, and the frames
  /// around any of those. Null when nothing is dimmed.
  Set<String>? _lit(Board board) {
    if (!_ws.spotlight) return null;
    final focus = _withContents(board.nodes.where((n) => _selected.contains(n.id)));
    if (board.edges.where((e) => e.id == _selectedEdge).firstOrNull case final e?) focus.addAll([e.from, e.to]);
    if (focus.isEmpty) return null;
    final lit = {...focus};
    for (final e in board.edges) {
      if (focus.contains(e.from)) lit.add(e.to);
      if (focus.contains(e.to)) lit.add(e.from);
    }
    for (final f in board.nodes) {
      if (f.type == BoardNodeType.frame && board.inside(f).any((c) => lit.contains(c.id))) lit.add(f.id);
    }
    return lit;
  }

  /// Turns the spotlight on or off (see [_lit]).
  void toggleSpotlight() => _ws.spotlight = !_ws.spotlight;

  List<EdgeGeometry> _edgeGeometry() {
    final board = _board;
    if (board == null) return const [];
    // With a selection, its connectors stand out and the rest fade; without
    // one, connectors between frames fade so each frame's own read.
    final hovered = _hovered == null ? null : board.node(_hovered!);
    final selection = _withContents(board.nodes.where((n) => _selected.contains(n.id)));
    // In the spotlight, the selection's connectors stay in focus while
    // hovering others.
    final spotlight = _ws.spotlight && selection.isNotEmpty;
    final focus = spotlight
        ? {...selection, ?hovered?.id}
        : hovered != null
        ? {hovered.id}
        : selection;
    // Zoomed far out, every connector is faint until a card is in focus.
    final far = _zoom < 0.3;
    final frameOf = <String, BoardNode>{};
    for (final f in board.nodes) {
      if (f.type != BoardNodeType.frame) continue;
      for (final n in board.inside(f)) {
        final had = frameOf[n.id];
        if (had == null || had.w * had.h > f.w * f.h) frameOf[n.id] = f;
      }
    }
    bool faded(BoardEdge e) =>
        focus.isNotEmpty ? !focus.contains(e.from) && !focus.contains(e.to) : far || frameOf[e.from] != frameOf[e.to];
    if (_tileOf.isNotEmpty) {
      // Groups as tiles: the connectors between two of them as one line,
      // and none inside one.
      final bundles = <(String, String), int>{};
      final ends = <String, BoardNode>{};
      for (final e in board.edges) {
        final a = _tileOf[e.from] ?? board.node(e.from);
        final b = _tileOf[e.to] ?? board.node(e.to);
        if (a == null || b == null || a.id == b.id) continue;
        ends[a.id] = a;
        ends[b.id] = b;
        final key = a.id.compareTo(b.id) < 0 ? (a.id, b.id) : (b.id, a.id);
        bundles.update(key, (c) => c + 1, ifAbsent: () => 1);
      }
      return [
        for (final MapEntry(key: (a, b), value: count) in bundles.entries)
          EdgeGeometry(
            id: 'bundle:$a:$b',
            route: _route(ends[a]!, ends[b]!),
            label: count > 1 ? '$count links' : null,
            isRelation: true,
            selected: false,
            faded: focus.isNotEmpty && !focus.contains(a) && !focus.contains(b),
            count: count,
          ),
      ];
    }
    // Cards, to keep the labels of the connectors in focus off them.
    final cards = [
      for (final n in board.nodes)
        if (n.type != BoardNodeType.frame) _screenRect(n).inflate(6),
    ];
    Offset? clear(List<Offset> route) {
      final along = <double>[0];
      for (var i = 1; i < route.length; i++) {
        along.add(along.last + (route[i] - route[i - 1]).distance);
      }
      final half = along.last / 2;
      final order = [for (var i = 0; i < route.length; i++) i]
        ..sort((a, b) => (along[a] - half).abs().compareTo((along[b] - half).abs()));
      for (final i in order) {
        if (!cards.any((r) => r.contains(route[i]))) return route[i];
      }
      return null;
    }

    return [
      for (final e in board.edges)
        if (_screenRoute(e, board) case final route?)
          EdgeGeometry(
            id: e.id,
            route: route,
            labelAt: e.id == _selectedEdge || focus.contains(e.from) || focus.contains(e.to) ? clear(route) : null,
            color: hexColor(connectorColor(_ws.project, e)),
            label: e.label ?? (e.relation == null ? null : _ws.project.relation(e.relation!)?.type),
            isRelation: e.relation != null,
            selected: e.id == _selectedEdge || _selectedLines.contains(e.id),
            faded: e.id != _selectedEdge && faded(e),
            highlighted: focus.contains(e.from) || focus.contains(e.to),
            dash: e.dash ?? (e.isLine ? 'solid' : null),
            heads: e.arrowheads,
            lineWidth: e.width,
          ),
    ];
  }

  /// The way connector [e] runs on screen, free ends and all; null when
  /// an end is gone.
  List<Offset>? _screenRoute(BoardEdge e, Board board) {
    final route = board.routeOf(e);
    if (route == null || route.length < 2) return null;
    return [for (final (x, y) in route) Offset(x * _zoom + _pan.dx, y * _zoom + _pan.dy)];
  }

  /// The way connector [e] (or a bundle, without one) runs from [a] to
  /// [b], on screen.
  List<Offset> _route(BoardNode a, BoardNode b, [BoardEdge? e, Board? board]) {
    final points = connectorRoute(
      Board.boxOf(a),
      Board.boxOf(b),
      points: e?.points ?? const [],
      curved: e != null && (e.style ?? board?.edgeStyle ?? BoardEdge.curved) == BoardEdge.curved,
      fromShape: Board.outlineOf(a),
      toShape: Board.outlineOf(b),
    );
    return [for (final (x, y) in points) Offset(x * _zoom + _pan.dx, y * _zoom + _pan.dy)];
  }

  BoardEdge? _hitEdge(Offset screen) {
    BoardEdge? best;
    var bestDistance = 7.0;
    for (final g in _edgeGeometry().reversed) {
      if (g.count > 1 || g.id.startsWith('bundle:')) continue;
      final d = g.distanceTo(screen);
      if (d < bestDistance) {
        bestDistance = d;
        best = _board!.edges.firstWhere((e) => e.id == g.id);
      }
    }
    return best;
  }

  /// The selected connector's bends on screen, and the places between them
  /// (on the line) where a new bend can be pulled out, before the bend of
  /// the same index.
  (List<Offset>, List<Offset>) _bendHandles() {
    final board = _board;
    final id = _selectedEdge;
    if (board == null || id == null || !widget.interactive) return (const [], const []);
    final e = board.edges.where((e) => e.id == id).firstOrNull;
    final g = _edgeGeometry().where((g) => g.id == id).firstOrNull;
    if (e == null || g == null || g.route.length < 2) return (const [], const []);
    final bends = [for (final (x, y) in e.points) Offset(x * _zoom + _pan.dx, y * _zoom + _pan.dy)];
    final stops = [g.route.first, ...bends, g.route.last];
    final adds = <Offset>[];
    for (var i = 1; i < stops.length; i++) {
      final mid = (stops[i - 1] + stops[i]) / 2;
      // The point of the line nearest the middle of the stretch.
      var best = g.route.first;
      for (var j = 1; j < g.route.length; j++) {
        final a = g.route[j - 1], ab = g.route[j] - a;
        final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
        final t = len2 == 0 ? 0.0 : (((mid - a).dx * ab.dx + (mid - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
        final p = a + ab * t;
        if ((p - mid).distance < (best - mid).distance) best = p;
      }
      if ((best - stops[i - 1]).distance > 18 && (best - stops[i]).distance > 18) adds.add(best);
    }
    return (bends, adds);
  }

  /// Around the selected lines, on screen.
  Rect? _linesBounds() {
    final lines = _selectedLines;
    Rect? r;
    for (final g in _edgeGeometry()) {
      if (!lines.contains(g.id)) continue;
      r = r == null ? g.bounds : r.expandToInclude(g.bounds);
    }
    return r;
  }

  Rect? _selectionBounds() {
    Rect? r;
    for (final n in _board?.nodes ?? const <BoardNode>[]) {
      if (!_selected.contains(n.id)) continue;
      final s = _screenRect(n);
      r = r == null ? s : r.expandToInclude(s);
    }
    return r;
  }

  // ------------------------------------------------------------ viewport

  void _initView(Workspace ws) {
    if (_viewReady || _size.isEmpty || _board == null) return;
    _viewReady = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onStateChanged?.call();
    });
    final saved = widget.initialView ?? (widget.depth == 0 ? ws.boardViews[widget.boardId] : null);
    if (saved != null) {
      _pan = Offset(saved.x, saved.y);
      _zoom = saved.zoom.clamp(_minZoom, _maxZoom);
    } else {
      _fit();
    }
  }

  void _fit() {
    final nodes = _board?.nodes ?? const <BoardNode>[];
    if (nodes.isEmpty || _size.isEmpty) {
      _zoom = 1;
      _pan = Offset(_size.width / 2 - 200, _size.height / 3 - 100);
      return;
    }
    var bounds = _worldRect(nodes.first);
    for (final n in nodes.skip(1)) {
      bounds = bounds.expandToInclude(_worldRect(n));
    }
    bounds = bounds.inflate(40);
    _zoom = math.min(_size.width / bounds.width, _size.height / bounds.height).clamp(_minZoom, 1.2);
    _pan = Offset(_size.width / 2, _size.height / 2) - bounds.center * _zoom;
  }

  void fitToContent() {
    setState(_fit);
    _viewChanged();
  }

  /// Whether a connector is selected (F follows it).
  bool get edgeSelected => _selectedEdge != null;

  /// Follows the selected connector to the card it points to (with [back],
  /// the one it comes from), or, from a single selected card with one
  /// connector, to the card at its other end: centres the view on it and
  /// selects it. Returns whether there was somewhere to go.
  bool followLink({bool back = false}) {
    final board = _board;
    if (board == null) return false;
    String? target;
    if (_selectedEdge case final id?) {
      final e = board.edges.where((e) => e.id == id).firstOrNull;
      target = e == null ? null : (back ? e.from : e.to);
    } else if (_selected.length == 1) {
      final from = _selected.single;
      final ends = [
        for (final e in board.edges)
          if (e.from == from) e.to else if (e.to == from) e.from,
      ];
      if (ends.length == 1) target = ends.single;
    }
    final n = target == null ? null : board.node(target);
    if (n == null) return false;
    setState(() {
      _selectedEdge = null;
      _selected
        ..clear()
        ..add(n.id);
      if (_zoom < 0.35) _zoom = 0.6;
      _pan = Offset(_size.width / 2, _size.height / 2) - _worldRect(n).center * _zoom;
    });
    _viewChanged();
    return true;
  }

  /// Selects the card of artifact [id] (or the node of that id) and centres
  /// the view on it, close enough to read it. False when it isn't here.
  bool revealCard(String id) {
    final board = _board;
    if (board == null) return false;
    final n = board.node(id) ?? board.nodes.where((n) => n.artifact == id).firstOrNull;
    if (n == null) return false;
    if (n.type == BoardNodeType.frame) {
      // A frame: all of it in view.
      setState(() {
        _selectedEdge = null;
        _selected
          ..clear()
          ..add(n.id);
      });
      showRect(_worldRect(n));
      return true;
    }
    setState(() {
      _selectedEdge = null;
      _selected
        ..clear()
        ..add(n.id);
      if (_zoom < 0.5) _zoom = 0.75;
      _pan = Offset(_size.width / 2, _size.height / 2) - _worldRect(n).center * _zoom;
    });
    _viewChanged();
    return true;
  }

  /// Ctrl+F: a search over the cards on this board; the one picked is
  /// selected and shown.
  Future<void> findCard() async {
    final board = _board;
    if (board == null) return;
    final cards = {for (final n in board.nodes) ?n.artifact};
    // Frames, outer ones first, then notes: stickies, shapes and text.
    final frames = [for (final n in board.nodes) if (n.type == BoardNodeType.frame) n]
      ..sort((a, b) => board.framesOf(a).length.compareTo(board.framesOf(b).length));
    final extras = <SearchExtra>[
      for (final f in frames)
        (
          id: f.id,
          title: f.text?.trim().isNotEmpty == true ? f.text!.trim() : 'Frame',
          detail: '${board.inside(f).where((n) => n.type == BoardNodeType.artifact).length} cards',
          text: '',
          icon: Icons.crop_free_rounded,
        ),
      for (final n in board.nodes)
        if (n.type != BoardNodeType.frame && n.type != BoardNodeType.artifact && (n.text?.trim().isNotEmpty ?? false))
          (
            id: n.id,
            title: n.text!.trim().split('\n').first,
            detail: n.type.name,
            text: n.text!,
            icon: n.type == BoardNodeType.sticky ? Icons.sticky_note_2_outlined : Icons.title_rounded,
          ),
    ];
    await showCardSearch(context, cards: cards, onPick: revealCard, extras: extras);
    if (mounted) _focus.requestFocus();
  }

  int? _handledFocus;

  /// A request to show a card here (Workspace.showOnBoard), once.
  void _handleFocus(Workspace ws) {
    final focus = ws.focus;
    if (widget.depth != 0 || focus == null || focus.artifact != widget.boardId || focus.serial == _handledFocus) return;
    _handledFocus = focus.serial;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !revealCard(focus.anchor)) showToast(context, 'It is not on this board.');
    });
  }

  /// Fits the view to world rectangle [r].
  void showRect(Rect r) {
    if (_size.isEmpty) return;
    final b = r.inflate(40);
    setState(() {
      _zoom = math.min(_size.width / b.width, _size.height / b.height).clamp(_minZoom, 1.2);
      _pan = Offset(_size.width / 2, _size.height / 2) - b.center * _zoom;
    });
    _viewChanged();
  }

  /// Centres the view on node [id] at [zoom].
  void showNode(String id, {double zoom = 1}) {
    final n = _board?.node(id);
    if (n == null) return;
    setState(() {
      _zoom = zoom.clamp(_minZoom, _maxZoom);
      _pan = Offset(_size.width / 2, _size.height / 2) - _worldRect(n).center * _zoom;
    });
    _viewChanged();
  }

  void zoomBy(double factor, [Offset? around]) {
    final at = around ?? Offset(_size.width / 2, _size.height / 2);
    final next = (_zoom * factor).clamp(_minZoom, _maxZoom);
    setState(() {
      _pan = at - (at - _pan) * (next / _zoom);
      _zoom = next;
    });
    _viewChanged();
  }

  void _viewChanged() {
    final view = BoardViewport(x: _pan.dx, y: _pan.dy, zoom: _zoom);
    if (widget.depth == 0) _ws.boardViews[widget.boardId] = view;
    widget.onViewChanged?.call(view);
    widget.onStateChanged?.call();
  }

  // --------------------------------------------------------------- data

  void _reload(Workspace ws) {
    if (_revision == ws.revision || _drag != _Drag.none) return;
    _revision = ws.revision;
    final a = ws.project.artifact(widget.boardId);
    if (a == null || a.kind != ArtifactKind.board) {
      _board = null;
      return;
    }
    try {
      _board = ws.project.readBoard(widget.boardId);
    } on ProjectException {
      _board = null;
    }
    final ids = {for (final n in _board?.nodes ?? const <BoardNode>[]) n.id};
    _selected.retainAll(ids);
    _nodeViews.removeWhere((id, _) => !ids.contains(id));
    if (_editing != null && !ids.contains(_editing)) _editing = null;
    if (_focusedNested != null && !ids.contains(_focusedNested)) _focusedNested = null;
    if (_selectedEdge != null && !(_board?.edges.any((e) => e.id == _selectedEdge) ?? false)) {
      _selectedEdge = null;
    }
  }

  /// Writes the given nodes' and edges' in-memory edits onto the board as
  /// it is on disk, so changes made meanwhile by Claude (another process)
  /// are kept instead of being overwritten by a stale copy.
  void _save({
    Iterable<String> nodes = const [],
    Iterable<String> edges = const [],
    Iterable<String> regroup = const [],
    String label = 'Board change',
  }) {
    final local = _board;
    if (local == null) return;
    final ws = _ws;
    ws.mutate(label: label, (p) {
      final disk = p.readBoard(widget.boardId);
      // Where the frames were before the move: dropping is judged on that.
      final frames = {
        for (final f in disk.nodes)
          if (f.type == BoardNodeType.frame) f.id: Board.boxOf(f),
      };
      for (final id in nodes) {
        final from = local.node(id);
        final to = disk.node(id);
        if (from == null || to == null) continue;
        to
          ..x = from.x
          ..y = from.y
          ..w = from.w
          ..h = from.h
          ..text = from.text
          ..color = from.color
          ..stroke = from.stroke
          ..fontSize = from.fontSize
          ..strokeWidth = from.strokeWidth
          ..shape = from.shape
          ..sides = from.sides
          ..dash = from.dash
          ..view = _pendingViews.remove(id) ?? to.view;
      }
      for (final id in edges) {
        final from = local.edges.where((e) => e.id == id).firstOrNull;
        final to = disk.edges.where((e) => e.id == id).firstOrNull;
        if (from != null && to != null) {
          to
            ..label = from.label
            ..color = from.color
            ..style = from.style
            ..heads = from.heads
            ..dash = from.dash
            ..width = from.width
            ..points = [...from.points];
          // A drawn line's ends move; a connector's stay on its cards.
          if (to.isLine) {
            to
              ..from = from.from
              ..fromAt = from.fromAt
              ..to = from.to
              ..toAt = from.toAt;
          }
        }
      }
      disk.regroup(regroup, frames: frames);
      p.writeBoard(widget.boardId, disk);
    });
  }

  /// Nested-board viewports waiting to be saved (kept apart from [_board],
  /// which a reload may replace before the save fires).
  final _pendingViews = <String, BoardViewport>{};

  /// Places nodes centred on [world] (or the view centre) and selects them.
  List<BoardNode> place(List<BoardNode> nodes, {Offset? world}) {
    _lineUp(nodes, world);
    final placed = _ws.mutate(label: 'Add to board', (p) => p.placeOnBoard(widget.boardId, nodes)) ?? const [];
    _selectPlaced(placed);
    return placed;
  }

  /// Puts [nodes] side by side, centred on [world] (else on the view).
  void _lineUp(List<BoardNode> nodes, Offset? world) {
    final at = world ?? _toWorld(Offset(_size.width / 2, _size.height / 2));
    final total = nodes.fold(0.0, (sum, n) => sum + n.w) + 30 * (nodes.length - 1);
    var x = at.dx - total / 2;
    for (final n in nodes) {
      n
        ..x = x.roundToDouble()
        ..y = (at.dy - n.h / 2).roundToDouble();
      x += n.w + 30;
    }
  }

  /// Brings [items] into the project, in the board's folder, and puts a card
  /// for each at [world] (else in the middle of the view): one undo step.
  Future<void> addMedia(List<IncomingMedia> items, {Offset? world}) async {
    if (items.isEmpty) return;
    final sizes = await Future.wait([for (final m in items) m.pixelSize()]);
    if (!mounted) return;
    final folder = _ws.project.artifact(widget.boardId)?.parent;
    final placed = _ws.mutate(label: mediaLabel(items), (p) {
      final nodes = <BoardNode>[];
      for (final (i, m) in items.indexed) {
        final a = m.importInto(p, parent: folder);
        final (w, h) = mediaCardSize(a.kind, sizes[i]);
        nodes.add(BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id, w: w, h: h));
      }
      _lineUp(nodes, world);
      return p.placeOnBoard(widget.boardId, nodes);
    });
    if (placed != null) _selectPlaced(placed);
  }

  /// A web page for [url], beside the board in its folder, its card on the
  /// board at [world].
  void addWebPage(String url, {Offset? world}) {
    final folder = _ws.project.artifact(widget.boardId)?.parent;
    final placed = _ws.mutate(label: 'Add web page', (p) {
      final a = p.createArtifact(title: '', kind: ArtifactKind.web, url: url, parent: folder);
      final nodes = [BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id, w: 480, h: 360)];
      _lineUp(nodes, world);
      return p.placeOnBoard(widget.boardId, nodes);
    });
    if (placed != null) _selectPlaced(placed);
  }

  /// Asks for files and puts them on the board.
  Future<void> addMediaFromDisk() async => addMedia(await pickMedia());

  void _selectPlaced(List<BoardNode> placed) {
    if (!mounted) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(placed.map((n) => n.id));
      _selectedEdge = null;
    });
    widget.onStateChanged?.call();
  }

  void placeArtifact(String artifactId, {Offset? world}) {
    final a = _ws.project.artifact(artifactId);
    if (a == null) return;
    final (w, h) = switch (a.kind) {
      ArtifactKind.board => (420.0, 300.0),
      // All its columns, at board scale.
      ArtifactKind.kanban => _kanbanSize(a.id) ?? (900.0, 500.0),
      ArtifactKind.web => (480.0, 360.0),
      ArtifactKind.image => (320.0, 260.0),
      _ => (300.0, 220.0),
    };
    final placed = place([
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: artifactId, w: w, h: h),
    ], world: world);
    // A document card is as tall as its text.
    if (a.kind == ArtifactKind.document && placed.isNotEmpty) {
      fitCards([placed.first.id], tidy: false, label: 'Fit to content');
    }
  }

  Future<void> _createWithTool(Offset world) async {
    final tool = _tool;
    this.tool = BoardTool.select;
    if (tool == BoardTool.note) {
      final title = await promptText(context, title: 'New document on this board', hint: 'Title', action: 'Create');
      if (title == null || title.trim().isEmpty || !mounted) return;
      // The new document goes in the board's folder.
      final a = _ws.mutate(
        label: 'Create',
        (p) => p.createArtifact(title: title.trim(), parent: p.require(widget.boardId).parent),
      );
      if (a != null) placeArtifact(a.id, world: world);
      return;
    }
    final node = switch (tool) {
      BoardTool.sticky => BoardNode(id: '', type: BoardNodeType.sticky, color: 'yellow', w: 180, h: 180, text: ''),
      BoardTool.text => BoardNode(id: '', type: BoardNodeType.text, w: 240, h: 56, text: ''),
      _ => null,
    };
    if (node == null) return;
    final placed = place([node], world: world);
    if (placed.isNotEmpty) setState(() => _editing = placed.first.id);
  }

  /// Draws a frame around the selection and starts editing its title.
  void frameSelection() {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final frame = _ws.mutate(label: 'Frame', (p) => p.frameNodes(widget.boardId, ids, title: ''));
    if (frame == null) return;
    setState(() {
      _selected
        ..clear()
        ..add(frame.id);
      _editing = frame.id;
    });
    widget.onStateChanged?.call();
  }

  // --------------------------------------------------------------- groups

  /// [nodes] and [lines] with whatever else is in the groups they are in.
  (Set<String>, Set<String>) _grouped(Iterable<String> nodes, Iterable<String> lines) {
    final n = {...nodes}, l = {...lines};
    final board = _board;
    if (board == null) return (n, l);
    final groups = {
      for (final x in board.nodes)
        if (n.contains(x.id)) ?x.group,
      for (final e in board.edges)
        if (l.contains(e.id)) ?e.group,
    };
    if (groups.isEmpty) return (n, l);
    for (final x in board.nodes) {
      if (groups.contains(x.group)) n.add(x.id);
    }
    for (final e in board.edges) {
      if (groups.contains(e.group)) l.add(e.id);
    }
    return (n, l);
  }

  /// Widens the selection to the whole of each group it touches.
  void _selectGrouped() {
    final (nodes, lines) = _grouped(_selected, _selectedLines);
    _selected
      ..clear()
      ..addAll(nodes);
    _setLines(lines);
  }

  /// The group the selection is, when it is one whole group and nothing
  /// else.
  String? _wholeGroup() {
    final board = _board;
    final lines = _selectedLines;
    if (board == null || _selectedEdge != null || _selected.length + lines.length < 2) return null;
    final groups = {
      for (final n in board.nodes)
        if (_selected.contains(n.id)) n.group,
      for (final e in board.edges)
        if (lines.contains(e.id)) e.group,
    };
    if (groups.length != 1 || groups.single == null) return null;
    final (nodes, all) = _grouped(_selected, lines);
    return nodes.length == _selected.length && all.length == lines.length ? groups.single : null;
  }

  /// Where a whole group picked is outlined on screen, its corners
  /// scaling it.
  Rect? _groupBox() {
    if (_wholeGroup() == null) return null;
    final nodes = _selectionBounds(), lines = _linesBounds();
    final box = nodes == null ? lines : (lines == null ? nodes : nodes.expandToInclude(lines));
    return box?.inflate(6);
  }

  /// Whether the selection holds two things or more, not already one group.
  bool get canGroup => _selected.length + _selectedLines.length >= 2 && _wholeGroup() == null;

  /// Whether anything picked is in a group.
  bool get canUngroup {
    final board = _board;
    if (board == null) return false;
    final lines = _selectedLines;
    return board.nodes.any((n) => n.group != null && _selected.contains(n.id)) ||
        board.edges.any((e) => e.group != null && (lines.contains(e.id) || e.id == _selectedEdge));
  }

  /// Groups what is picked (Ctrl+G): it is picked, moved and scaled as one.
  void groupSelection() {
    if (_selected.length + _selectedLines.length < 2) {
      if (_selected.isNotEmpty || _selectedLines.isNotEmpty) {
        showToast(context, 'Pick two things or more to group them');
      }
      return;
    }
    if (_wholeGroup() != null) return;
    final nodes = _selected.toList(), lines = _selectedLines.toList();
    _ws.mutate(label: 'Group', (p) => p.groupOnBoard(widget.boardId, nodes, edgeIds: lines));
    setState(() {
      _selected
        ..clear()
        ..addAll(nodes);
      _setLines(lines);
    });
    widget.onStateChanged?.call();
  }

  /// Breaks up the groups of what is picked (Ctrl+Shift+G), leaving it
  /// picked.
  void ungroupSelection() {
    if (!canUngroup) return;
    final ids = [..._selected, ..._selectedLines, ?_selectedEdge];
    final nodes = {..._selected}, lines = {..._selectedLines};
    _ws.mutate(label: 'Ungroup', (p) => p.ungroupOnBoard(widget.boardId, ids));
    setState(() {
      _selected
        ..clear()
        ..addAll(nodes);
      _setLines(lines);
    });
    widget.onStateChanged?.call();
  }

  /// Starts scaling the group picked from its [corner], pressed at [world].
  void _beginScale(Board board, int corner, Offset world) {
    _drag = _Drag.scale;
    _dragStart = world;
    _resizeCorner = corner;
    final lines = _selectedLines;
    // Frames in it bring what they hold.
    final moving = _withContents(board.nodes.where((n) => _selected.contains(n.id)));
    _scaleNodes
      ..clear()
      ..addAll({
        for (final n in board.nodes)
          if (moving.contains(n.id)) n.id: (Rect.fromLTWH(n.x, n.y, n.w, n.h), n.fontSize),
      });
    _scaleEdges
      ..clear()
      ..addAll({
        for (final e in board.edges)
          if (lines.contains(e.id) || (moving.contains(e.from) && moving.contains(e.to)))
            e.id: (e.fromAt, e.toAt, [...e.points]),
      });
    final box = _groupBox()!.deflate(6);
    _originBox = Rect.fromPoints(_toWorld(box.topLeft), _toWorld(box.bottomRight));
  }

  /// Scales the group picked to [box] (world units), from where it was
  /// when the scaling began: places, sizes, the size of words, and lines.
  void _scaleTo(Board board, Rect box) {
    final from = _originBox;
    if (from.width <= 0 || from.height <= 0) return;
    final sx = box.width / from.width, sy = box.height / from.height;
    double x(double v) => (box.left + (v - from.left) * sx).roundToDouble();
    double y(double v) => (box.top + (v - from.top) * sy).roundToDouble();
    BoardPoint point(BoardPoint p) => (x(p.$1), y(p.$2));
    for (final n in board.nodes) {
      final (r, font) = _scaleNodes[n.id] ?? (null, null);
      if (r == null) continue;
      n
        ..x = x(r.left)
        ..y = y(r.top)
        ..w = math.max(8, r.width * sx).roundToDouble()
        ..h = math.max(8, r.height * sy).roundToDouble();
      if (n.type == BoardNodeType.text || n.type == BoardNodeType.sticky || n.type == BoardNodeType.shape) {
        final size = (font ?? BoardInspector.baseFontSize(n)) * math.min(sx, sy);
        n.fontSize = (size * 10).roundToDouble().clamp(60, 4000) / 10;
      }
    }
    for (final e in board.edges) {
      final o = _scaleEdges[e.id];
      if (o == null) continue;
      final (start, end, points) = o;
      if (e.from.isEmpty && start != null) e.fromAt = point(start);
      if (e.to.isEmpty && end != null) e.toAt = point(end);
      e.points = [for (final p in points) point(p)];
    }
    board.fitFrames();
  }

  /// Lays the selection out in a grid; a single frame lays out what it holds.
  void arrangeSelection() {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    _ws.mutate(label: 'Arrange', (p) => p.arrangeNodes(widget.boardId, ids));
  }

  /// Sizes document cards [ids] to show their whole text (as far as a
  /// card shows): each is drawn once unseen, in full, to measure it. Then,
  /// with [tidy], spreads apart what that made overlap.
  /// Sizes the document cards among [ids] to their text: as tall as it
  /// needs; a card that would be over [fitRatio] times taller than wide
  /// widens instead, to the narrowest of [fitWidths] at which it no longer
  /// is (else the widest). Then tidies the board, if [tidy].
  /// The size a card needs to show Kanban [id] whole, at board scale.
  (double, double)? _kanbanSize(String id, {String? view, bool counts = false}) {
    try {
      return _ws.project.kanbanCardSize(id, view: view, counts: counts);
    } on ProjectException {
      return null;
    }
  }

  Future<void> fitCards(Iterable<String> ids, {bool tidy = true, String label = 'Fit to content'}) async {
    final board = _board;
    if (board == null) return;
    // A Kanban's card is sized from its columns and cards, without drawing.
    final kanbans = <String, (double, double)>{
      for (final id in ids)
        if (board.node(id) case final n? when n.type == BoardNodeType.artifact)
          if (_ws.project.artifact(n.artifact ?? '')?.kind == ArtifactKind.kanban)
            n.id: ?_kanbanSize(n.artifact!, view: n.kanbanView, counts: n.compact),
    };
    final docs = [
      for (final id in ids)
        if (board.node(id) case final n? when n.type == BoardNodeType.artifact)
          if (_ws.project.artifact(n.artifact ?? '')?.kind == ArtifactKind.document) n,
    ];
    if (docs.isEmpty && kanbans.isEmpty) return;
    double clampH(double h) => h.clamp(120.0, 2400.0).roundToDouble();
    final first = await _measure({for (final n in docs) n.id: (n, n.w)});
    final size = <String, (double, double)>{
      for (final n in docs)
        if (first[n.id] case final h?) n.id: (n.w, h),
    };
    final long = [
      for (final n in docs)
        if ((size[n.id]?.$2 ?? 0) > n.w * fitRatio) n,
    ];
    if (long.isNotEmpty) {
      final wide = await _measure({
        for (final n in long)
          for (final w in fitWidths)
            if (w > n.w) '${n.id}@$w': (n, w),
      });
      for (final n in long) {
        final options = [
          for (final w in fitWidths)
            if (wide['${n.id}@$w'] case final h?) (w, h),
        ];
        if (options.isEmpty) continue;
        size[n.id] = options.firstWhere((o) => o.$2 <= o.$1 * fitRatio, orElse: () => options.last);
      }
    }
    if (!mounted) return;
    final live = _board;
    if (live == null) return;
    final changes = [
      for (final MapEntry(key: id, value: (w, h)) in size.entries)
        if (live.node(id) case final n?)
          if ((clampH(h) - n.h).abs() > 2 || w != n.w) {'id': id, 'w': w, 'h': clampH(h)},
      for (final MapEntry(key: id, value: (w, h)) in kanbans.entries)
        if (live.node(id) case final n?)
          if (w != n.w || h != n.h) {'id': id, 'w': w, 'h': h},
    ];
    if (changes.isEmpty) return;
    _ws.mutate(label: label, (p) {
      p.updateBoardNodes(widget.boardId, changes);
      if (tidy) p.tidyBoard(widget.boardId);
    });
  }

  /// Draws the cards of [jobs] unseen, each at its width and in full, and
  /// returns the height each needs, by job key.
  Future<Map<String, double>> _measure(Map<String, (BoardNode, double)> jobs) async {
    final views = {
      for (final MapEntry(key: key, value: (n, w)) in jobs.entries)
        key: BoardNode(id: key, type: n.type, artifact: n.artifact, w: w, h: n.h, color: n.color),
    };
    for (final key in views.keys) {
      contentHeights.remove(key);
    }
    setState(() => _measuring = views);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) setState(() => _measuring = const {});
    return {
      for (final MapEntry(key: key, value: n) in views.entries)
        if (contentHeights.remove(key) case final m? when m.width == n.w) key: m.height,
    };
  }

  void fitSelection() => fitCards(_selected.toList());

  /// Scales [ids] (the whole board when null) as one piece: every card
  /// keeps its aspect ratio and its place in the layout, and what lay to
  /// the right or below moves out of the way (see [Project.scaleNodes]).
  void scaleNodes(List<String>? ids, double factor) {
    final board = _board;
    if (board == null) return;
    final pick = ids ?? [for (final n in board.nodes) if (board.frameOf(n.id) == null) n.id];
    if (pick.isEmpty) return;
    _ws.mutate(label: 'Scale', (p) => p.scaleNodes(widget.boardId, pick, factor));
  }

  Future<double?> _askScale(Offset global) => showMenu<double>(
    context: context,
    position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
    items: [for (final (f, label) in scaleChoices) PopupMenuItem(value: f, height: 34, child: Text(label))],
  );

  /// Group [f] drawn as a tile: its name and what it holds.
  Widget _tile(Board board, BoardNode f, Workspace ws, {required bool text}) {
    final scheme = Theme.of(context).colorScheme;
    final tint = _frameTint(board, f) ?? scheme.outline;
    var cards = 0, open = 0, decided = 0;
    for (final n in board.inside(f)) {
      if (n.type == BoardNodeType.frame) continue;
      cards++;
      final a = ws.project.artifact(n.artifact ?? '');
      if (a == null) continue;
      if (a.isOpenQuestion) open++;
      if (a.isA(ProjectSchema.idea) && a.status == ProjectSchema.decided) decided++;
    }
    if (!text) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: tint.withValues(alpha: 0.30),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: tint.withValues(alpha: 0.9), width: 2),
        ),
      );
    }
    final r = _screenRect(f);
    final title = (f.text ?? '').trim().isEmpty ? 'Untitled frame' : f.text!.trim();
    // As large as fits: the longest word on one line, the title in about
    // three.
    final longest = title.split(RegExp(r'\s+')).map((w) => w.length).reduce(math.max);
    final size = [
      22.0,
      (r.width - 16) / (longest * 0.62 + 0.5),
      (r.width - 16) * 3 / (title.length * 0.6 + 2),
      r.height / 4,
    ].reduce(math.min).clamp(9.0, 22.0);
    // Too small a tile for its longest word: the title spills past its
    // sides rather than break a word.
    final needed = longest * 0.62 * size + 16;
    return OverflowBox(
      maxWidth: math.max(r.width, needed),
      maxHeight: double.infinity,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClippedText(
              title,
              textAlign: TextAlign.center,
              maxLines: 3,
              style: TextStyle(
                fontSize: size,
                height: 1.15,
                fontWeight: FontWeight.w700,
                color: Color.lerp(tint, scheme.onSurface, 0.55),
                shadows: [
                  Shadow(color: scheme.surface, blurRadius: 6),
                  Shadow(color: scheme.surface, blurRadius: 3),
                ],
              ),
            ),
            if (r.height > size * 3)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  ['$cards cards', if (open > 0) '$open open', if (decided > 0) '$decided decided'].join(' · '),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: math.max(10, size * 0.6),
                    color: scheme.onSurfaceVariant,
                    shadows: [Shadow(color: scheme.surface, blurRadius: 4)],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The full title of the card under the mouse, above it, when the card
  /// is too small to read.
  Widget? _hoverTip(Board board, Workspace ws) {
    final h = _hovered == null ? null : board.node(_hovered!);
    if (h == null || CardDetail.of(h.w * _zoom, h.h * _zoom) == CardDetail.full) return null;
    final a = ws.project.artifact(h.artifact ?? '');
    if (a == null) return null;
    final r = _screenRect(h);
    return Positioned(
      left: r.left,
      bottom: _size.height - r.top + 4,
      child: IgnorePointer(child: CardTitleTip(artifact: a)),
    );
  }

  /// Turns the selected rectangles into frames (see Project.shapesToFrames).
  void rectanglesToFrames() {
    final ids = _selected.toList();
    final frames = _ws.mutate(label: 'Turn into frames', (p) => p.shapesToFrames(widget.boardId, ids));
    if (frames == null || frames.isEmpty) return;
    setState(() {
      _selected.clear();
      if (frames.length == 1) _selected.add(frames.single.id);
    });
    widget.onStateChanged?.call();
  }

  /// Spreads apart whatever overlaps on the board.
  void tidy() {
    final moved = _ws.mutate(label: 'Tidy up', (p) => p.tidyBoard(widget.boardId));
    if (!mounted) return;
    showToast(context, moved == null || moved == 0 ? 'Nothing overlaps.' : 'Moved $moved items apart.');
  }

  /// Lays the board, or frame [frameId] alone, out by its connectors.
  void arrangeByLinks([String? frameId]) {
    final moved = _ws.mutate(
      label: 'Arrange by connections',
      (p) => p.arrangeByLinks(widget.boardId, frameId: frameId),
    );
    if (!mounted) return;
    showToast(context, moved == null || moved == 0 ? 'Already arranged.' : 'Moved $moved items. Ctrl+Z puts them back.');
  }

  /// The selection as a clip (with what its frames hold and the
  /// connectors among it), or null when nothing is selected.
  BoardClip? _clipOfSelection() {
    final board = _board;
    final lines = _selectedLines;
    if (board == null || (_selected.isEmpty && _selectedEdge == null && lines.isEmpty)) return null;
    final clip = BoardClip.of(board, _selected, edge: _selectedEdge, lines: lines);
    return clip.nodes.isEmpty && clip.edges.isEmpty ? null : clip;
  }

  /// Copies the selection, to paste on this board or another (also in
  /// another window, through the clipboard). False when nothing is
  /// selected.
  bool copySelection() {
    final clip = _clipOfSelection();
    if (clip == null) return false;
    final text = clip.encode();
    _ws.boardClip = text;
    Clipboard.setData(ClipboardData(text: text)).catchError((_) {});
    final n = clip.nodes.length;
    showToast(context, n == 0 ? 'Copied the line' : 'Copied $n item${n == 1 ? '' : 's'}', duration: const Duration(seconds: 2));
    return true;
  }

  /// Pastes what was copied from a board at [world], else where the mouse
  /// is (else in the middle of the view). Files copied in a file manager
  /// and pictures become documents with their card there, plain text a
  /// text item.
  Future<void> paste({Offset? world}) async {
    String? text;
    var unreadable = false;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Object {
      unreadable = true;
    }
    if (!mounted) return;
    final clip = BoardClip.decode(text) ?? (unreadable ? BoardClip.decode(_ws.boardClip) : null);
    final screen = _pointer != null && (Offset.zero & _size).contains(_pointer!) ? _pointer! : _size.center(Offset.zero);
    final at = world ?? _toWorld(screen);
    if (clip == null) {
      if (text == null || text.trim().isEmpty) {
        // Files copied in a file manager, or a picture.
        await addMedia(await clipboardMedia(), world: at);
        return;
      }
      if (MermaidChart.looksLike(text) && _pasteMermaid(text, at)) return;
      if (RegExp(r'^https?://\S+$').hasMatch(text.trim())) {
        addWebPage(text.trim(), world: at);
        return;
      }
      final node = BoardNode(id: '', type: BoardNodeType.text, w: 320, h: 40, text: text.trim());
      fitTextNode(node);
      place([node], world: at);
      return;
    }
    final b = clip.bounds;
    if (b == null) return;
    _pasteClip(clip, dx: at.dx - (b.left + b.right) / 2, dy: at.dy - (b.top + b.bottom) / 2, label: 'Paste');
  }

  /// Draws Mermaid flowchart [source] centred on [at]; the board's notes
  /// keep the source. False when it can't be read as a flowchart.
  bool _pasteMermaid(String source, Offset at) {
    final MermaidChart chart;
    try {
      chart = MermaidChart.parse(source);
    } on FormatException {
      return false;
    }
    final clip = chart.toBoard();
    final b = clip.bounds;
    if (b == null) return false;
    _pasteClip(
      clip,
      dx: at.dx - (b.left + b.right) / 2,
      dy: at.dy - (b.top + b.bottom) / 2,
      label: 'Paste flowchart',
      also: (p) {
        final notes = p.require(widget.boardId).body.trimRight();
        p.updateArtifact(widget.boardId, body: [if (notes.isNotEmpty) notes, mermaidNotes(source)].join('\n\n'));
      },
    );
    if (chart.skipped.isNotEmpty) {
      showToast(context, 'Left out ${chart.skipped.length} line${chart.skipped.length == 1 ? '' : 's'} not understood: ${chart.skipped.first}');
    }
    return true;
  }

  /// Copies the selection next to itself.
  void duplicateSelection() {
    final clip = _clipOfSelection();
    if (clip != null) _pasteClip(clip, dx: 40, dy: 40, label: 'Duplicate');
  }

  void _pasteClip(
    BoardClip clip, {
    required double dx,
    required double dy,
    required String label,
    void Function(Project p)? also,
  }) {
    final added = _ws.mutate(label: label, (p) {
      final added = p.pasteOnBoard(widget.boardId, clip.nodes, clip.edges, dx: dx.roundToDouble(), dy: dy.roundToDouble());
      also?.call(p);
      return added;
    });
    if (added == null) return;
    final held = {for (final n in added.nodes) ...?n.members};
    setState(() {
      _selected
        ..clear()
        ..addAll([for (final n in added.nodes) if (!held.contains(n.id)) n.id]);
      _selectedEdge = added.nodes.isEmpty && added.edges.length == 1 ? added.edges.single.id : null;
      _setLines([for (final e in added.edges) if (e.isLine) e.id]);
    });
    final missing = clip.nodes.where((n) => n.type == BoardNodeType.artifact).length -
        added.nodes.where((n) => n.type == BoardNodeType.artifact).length;
    if (missing > 0) {
      showToast(context, '$missing card${missing == 1 ? '' : 's'} left out: not in this project (or this board itself)');
    }
    widget.onStateChanged?.call();
  }

  void deleteSelection() {
    if (_selectedThread case final thread? when _ws.project.thread(thread) != null) {
      _ws.mutate(label: 'Delete comment thread', (p) => p.deleteThread(thread));
      setState(() {
        _selectedThread = null;
        _commentCard = null;
      });
      return;
    }
    final ids = [..._selected, ?_selectedEdge, ..._selectedLines];
    if (ids.isEmpty) return;
    _ws.mutate(label: 'Remove from board', (p) => p.removeFromBoard(widget.boardId, ids));
    setState(() {
      _selected.clear();
      _selectedEdge = null;
      _lines.clear();
    });
    widget.onStateChanged?.call();
  }

  void _connect(String from, String to) {
    final edge = _ws.mutate(label: 'Connect', (p) => p.connectOnBoard(widget.boardId, from, to));
    if (edge != null) {
      setState(() {
        _selected.clear();
        _selectedEdge = edge.id;
      });
    }
  }

  void _commitText(BoardNode node, String text) {
    setState(() => _editing = null);
    final board = _board;
    if (board == null) return;
    final live = board.node(node.id);
    if (live == null) return;
    if (live.type == BoardNodeType.text && text.trim().isEmpty) {
      _ws.mutate(label: 'Remove from board', (p) => p.removeFromBoard(widget.boardId, [live.id]));
      return;
    }
    live.text = text;
    // A text's box ends where its words do.
    if (live.type == BoardNodeType.text) fitTextNode(live);
    _save(nodes: [live.id], label: 'Edit text');
  }

  /// Makes text node [n]'s box as tall as its words.
  void fitTextNode(BoardNode n) {
    n.h = math.max(24, boardTextHeight(n, DefaultTextStyle.of(context).style) + 4).ceilToDouble();
  }

  void _activate(BoardNode node) {
    if (node.type != BoardNodeType.artifact) {
      setState(() {
        _selected
          ..clear()
          ..add(node.id);
        _editing = node.id;
      });
      return;
    }
    final a = _ws.project.artifact(node.artifact ?? '');
    if (a == null) return;
    // A nested board, a Kanban or a web page is used in place until Esc
    // or a click outside it.
    if (_usableInPlace(a)) {
      enterNested(node.id);
    } else if (a.kind == ArtifactKind.board || a.kind == ArtifactKind.folder) {
      _ws.open(a.id);
    } else {
      // Read or edit it over the board, and click outside to come back.
      showArtifactWindow(context, a.id);
    }
  }

  /// Whether [a] is used in place on the board when double-clicked: a
  /// board (not too deep, and not one holding this one), a Kanban or a web
  /// page.
  bool _usableInPlace(Artifact a) => switch (a.kind) {
    ArtifactKind.board => widget.depth < 3 && !widget.ancestors.contains(a.id),
    ArtifactKind.kanban => true,
    ArtifactKind.web => a.url != null,
    _ => false,
  };

  /// Goes into card [nodeId] to use it in place, saying for a few seconds
  /// how to come back out.
  void enterNested(String nodeId) {
    final a = _ws.project.artifact(_board?.node(nodeId)?.artifact ?? '');
    final what = switch (a?.kind) {
      ArtifactKind.web => 'Using the web page here',
      ArtifactKind.kanban => 'Working in the Kanban here',
      _ => 'Working in the board here',
    };
    _nestedHintTimer?.cancel();
    _nestedHintTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _nestedHint = null);
    });
    setState(() {
      _focusedNested = nodeId;
      _selected.clear();
      _nestedHint = '$what. Press Esc or click outside it to leave.';
    });
  }

  void _exitNested() {
    _nestedHintTimer?.cancel();
    setState(() {
      _focusedNested = null;
      _nestedHint = null;
    });
    _focus.requestFocus();
  }

  /// The note shown on going into a card, at the top of the board.
  Widget _nestedHintView(ColorScheme scheme) => Positioned(
    top: widget.depth == 0 ? 64 : 8,
    left: 0,
    right: 0,
    child: IgnorePointer(
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: _nestedHint == null
              ? const SizedBox.shrink()
              : Material(
                  key: ValueKey(_nestedHint),
                  color: scheme.inverseSurface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(8),
                  elevation: 3,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Text(_nestedHint!, style: TextStyle(fontSize: 13, color: scheme.onInverseSurface)),
                  ),
                ),
        ),
      ),
    ),
  );

  void _nestedViewChanged(String nodeId, BoardViewport view) {
    _pendingViews[nodeId] = view;
    _board?.node(nodeId)?.view = view;
    _nestedViewSave?.cancel();
    _nestedViewSave = Timer(const Duration(milliseconds: 600), () => _saveView(nodeId));
  }

  /// Saves only a nested board's viewport (no geometry from a stale copy).
  void _saveView(String nodeId) {
    final view = _pendingViews.remove(nodeId);
    if (view == null || !mounted) return;
    _ws.mutate(label: 'Pan inside board', (p) {
      final disk = p.readBoard(widget.boardId);
      final node = disk.node(nodeId);
      if (node == null) return;
      node.view = view;
      p.writeBoard(widget.boardId, disk);
    });
  }

  Future<void> _editEdgeLabel(BoardEdge edge) async {
    final label = await promptText(context, title: 'Connector label', initial: edge.label, action: 'Save');
    if (label == null || !mounted) return;
    final live = _board?.edges.where((e) => e.id == edge.id).firstOrNull;
    if (live == null) return;
    live.label = label.trim().isEmpty ? null : label.trim();
    _save(edges: [live.id], label: 'Label connector');
  }

  // --------------------------------------------------------- card actions

  Future<void> _contextMenu(Offset global, Offset local) async {
    final world = _toWorld(local);
    final node = _hitNode(world);
    final a = node?.artifact == null ? null : _ws.project.artifact(node!.artifact!);
    if (node != null && !_selected.contains(node.id)) {
      setState(() {
        _selected
          ..clear()
          ..add(node.id);
        _lines.clear();
        _selectedEdge = null;
        _selectGrouped();
      });
      widget.onStateChanged?.call();
    }
    final scheme = Theme.of(context).colorScheme;
    PopupMenuItem<String> item(String value, IconData icon, String label, {Color? color}) => PopupMenuItem(
      value: value,
      height: 34,
      child: Row(
        children: [
          Icon(icon, size: 17, color: color ?? scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
    final threads = a == null ? 0 : _ws.project.threadsFor(a.id).length;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
      items: [
        if (a != null) ...[
          item('open', Icons.open_in_new_rounded, 'Open'),
          if (a.kind == ArtifactKind.kanban && node != null) ...[
            for (final v in _kanbanViews(a.id))
              item(
                'kview:${v.id}',
                (node.kanbanView ?? _kanbanViews(a.id).first.id) == v.id ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                'Show the view ${v.name}',
              ),
            node.compact
                ? item('kcards', Icons.view_column_outlined, 'Show its cards')
                : item('kcounts', Icons.pin_outlined, 'Show only the counts'),
            const PopupMenuDivider(),
          ],
          item('ask', Icons.help_outline_rounded, 'Ask a question about it'),
          item('comment', Icons.add_comment_outlined, 'Comment on it…'),
          if (threads > 0) item('comments', Icons.mode_comment_outlined, 'Show its comments ($threads)'),
          const PopupMenuDivider(),
          item('tag', Icons.sell_outlined, 'Add a tag…'),
          for (final m in statusMoves(_ws.project.schema, a))
            item(m.value, statusMoveIcon(m), m.label, color: statusMoveColor(m, Theme.of(context).colorScheme)),
          const PopupMenuDivider(),
          if (canGroup) item('group', Icons.group_work_outlined, 'Group (Ctrl+G)'),
          if (canUngroup) item('ungroup', Icons.layers_clear_outlined, 'Ungroup (Ctrl+Shift+G)'),
          item('copy', Icons.copy_rounded, 'Copy'),
          item('duplicate', Icons.control_point_duplicate_rounded, 'Duplicate'),
          item('scale', Icons.open_in_full_rounded, 'Scale, keeping the layout...'),
          item('remove', Icons.delete_outline_rounded, 'Remove from board'),
        ] else if (node != null) ...[
          if (node.type == BoardNodeType.shape && (node.shape ?? 'rect') == 'rect')
            item('toFrame', Icons.crop_free_rounded, 'Turn into a frame'),
          item('pin', Icons.add_comment_outlined, 'Comment here'),
          item('edit', Icons.edit_outlined, node.type == BoardNodeType.frame ? 'Rename' : 'Edit text'),
          if (node.type == BoardNodeType.frame && (node.members?.isNotEmpty ?? false))
            item('linksFrame', Icons.hub_outlined, 'Arrange by connections'),
          const PopupMenuDivider(),
          if (canGroup) item('group', Icons.group_work_outlined, 'Group (Ctrl+G)'),
          if (canUngroup) item('ungroup', Icons.layers_clear_outlined, 'Ungroup (Ctrl+Shift+G)'),
          item('copy', Icons.copy_rounded, 'Copy'),
          item('duplicate', Icons.control_point_duplicate_rounded, 'Duplicate'),
          item('scale', Icons.open_in_full_rounded, 'Scale, keeping the layout...'),
          item('remove', Icons.delete_outline_rounded, 'Remove from board'),
        ] else ...[
          item('paste', Icons.content_paste_rounded, 'Paste here'),
          const PopupMenuDivider(),
          item('pinPoint', Icons.add_comment_outlined, 'Comment here'),
          item('document', Icons.note_add_outlined, 'New document here'),
          item('sticky', Icons.sticky_note_2_outlined, 'Sticky note here'),
          item('frame', Icons.crop_free_rounded, 'Frame here'),
          const PopupMenuDivider(),
          item('tidy', Icons.auto_awesome_mosaic_outlined, 'Tidy up: spread out what overlaps'),
          item('links', Icons.hub_outlined, 'Arrange by connections: linked cards side by side'),
          item('fitAll', Icons.height_rounded, 'Fit every card to its text'),
          item('scaleAll', Icons.open_in_full_rounded, 'Scale everything, keeping the layout...'),
          item('hide', Icons.visibility_off_outlined, 'Hide cards…'),
          if (_board?.foldAnswered ?? false)
            item('unfold', Icons.unfold_more_rounded, 'Show answered questions as cards')
          else
            item('fold', Icons.unfold_less_rounded, 'Fold answered questions into their decisions'),
          if (_board?.nodes.any((n) => n.type == BoardNodeType.shape && (n.shape ?? 'rect') == 'rect') ?? false)
            item('allToFrames', Icons.crop_free_rounded, 'Turn every rectangle into a frame'),
        ],
      ],
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'open':
        _ws.open(a!.id);
      case 'ask':
        await _askAbout(node!);
      case 'comment':
        await commentDialog(context, a!);
      case 'comments':
        _ws.open(a!.id);
        _ws.showComments();
      case 'tag':
        final tag = await pickTag(context, exclude: a!.tags.toSet());
        if (tag != null) {
          _ws.mutate(label: 'Tag', (p) => p.updateArtifact(a.id, tags: [...a.tags, tag]));
        }
      case final String c when a != null && applyStatusMove(_ws, a.id, c):
        break;
      case 'remove':
        deleteSelection();
      case 'group':
        groupSelection();
      case 'ungroup':
        ungroupSelection();
      case 'copy':
        copySelection();
      case 'duplicate':
        duplicateSelection();
      case 'paste':
        await paste(world: world);
      case 'pin':
        _openComment(BoardPin.node(node!.id));
      case 'edit':
        _activate(node!);
      case 'pinPoint':
        _openComment(BoardPin.at(world.dx.roundToDouble(), world.dy.roundToDouble()));
      case 'document':
        _tool = BoardTool.note;
        await _createWithTool(world);
      case 'sticky':
        _tool = BoardTool.sticky;
        await _createWithTool(world);
      case 'frame':
        final placed = place([BoardNode(id: '', type: BoardNodeType.frame, w: 900, h: 600, text: '')], world: world);
        if (placed.isNotEmpty) setState(() => _editing = placed.first.id);
      case 'tidy':
        tidy();
      case 'scale' || 'scaleAll':
        final factor = await _askScale(global);
        if (factor != null && mounted) scaleNodes(choice == 'scale' ? _selected.toList() : null, factor);
      case 'links':
        arrangeByLinks();
      case 'fold' || 'unfold':
        final fold = choice == 'fold';
        final n = _ws.mutate(
          label: fold ? 'Fold answered questions' : 'Show answered questions',
          (p) => p.foldAnswered(widget.boardId, fold),
        );
        if (mounted) {
          showToast(
            context,
            fold
                ? 'Answered questions now fold into the decision they shaped${n == 0 ? '' : ' ($n left the board)'}. They stay in the project.'
                : 'Answered questions show as cards${n == 0 ? '' : ' ($n came back)'}.',
            duration: const Duration(seconds: 5),
          );
        }
      case 'hide':
        await _editHide();
      case final String c when c.startsWith('kview:') && node != null:
        _ws.mutate(
          label: 'Show a view',
          (p) => p.updateBoardNodes(widget.boardId, [
            {'id': node.id, 'kanban_view': c.substring(6)},
          ]),
        );
      case 'kcards' || 'kcounts':
        _ws.mutate(
          label: choice == 'kcounts' ? 'Show only the counts' : 'Show the cards',
          (p) => p.updateBoardNodes(widget.boardId, [
            {'id': node!.id, 'counts': choice == 'kcounts'},
          ]),
        );
      case 'linksFrame':
        arrangeByLinks(node!.id);
      case 'fitAll':
        fitCards([for (final n in _board?.nodes ?? const <BoardNode>[]) n.id], label: 'Fit every card');
      case 'toFrame':
        rectanglesToFrames();
      case 'allToFrames':
        setState(() {
          _selected
            ..clear()
            ..addAll([
              for (final n in _board?.nodes ?? const <BoardNode>[])
                if (n.type == BoardNodeType.shape) n.id,
            ]);
        });
        rectanglesToFrames();
    }
  }

  /// Asks a question about the card [node]'s artifact; the question lands
  /// to its right, connected by the `questions` relation.
  Future<void> _askAbout(BoardNode node) async {
    final ws = _ws;
    final about = ws.project.artifact(node.artifact ?? '');
    if (about == null) return;
    final q = await createFlow(
      context,
      idea: ProjectSchema.question,
      about: about.id,
      parent: defaultPlace(ws.project, about),
    );
    if (q == null || !mounted) return;
    final relation = ws.project.relations
        .where((r) => r.type == Project.questionsRelation && r.from.artifact == q.id && r.to.artifact == about.id)
        .firstOrNull;
    final placed = ws.mutate(label: 'Add to board', (p) {
      final placed = p.placeOnBoard(widget.boardId, [
        BoardNode(
          id: '',
          type: BoardNodeType.artifact,
          artifact: q.id,
          x: node.x + node.w + 80,
          y: node.y,
          w: 260,
          h: 140,
        ),
      ]);
      if (relation != null) {
        p.connectOnBoard(widget.boardId, placed.single.id, node.id, relationId: relation.id);
      }
      return placed;
    });
    if (placed != null) {
      setState(() {
        _selected
          ..clear()
          ..add(placed.single.id);
      });
    }
  }

  /// A block dragged out of a document card and dropped at [global]: it
  /// becomes its own document there (dropping it back on its card does
  /// nothing).
  void _dropBlock(BlockDrag drag, Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    final source = _board?.node(drag.nodeId);
    if (box == null || source == null) return;
    final world = _toWorld(box.globalToLocal(global));
    if (_worldRect(source).contains(world)) return;
    if (_ws.project.artifact(drag.artifactId)?.body != drag.body) {
      _ws.onError('The document changed while you were dragging. Try again.');
      return;
    }
    final out = _ws.mutate(
      label: 'Drag a block out',
      (p) => p.promoteOntoBoard(
        widget.boardId,
        drag.nodeId,
        blockIndex: drag.blockIndex,
        x: (world.dx - 140).roundToDouble(),
        y: (world.dy - 30).roundToDouble(),
      ),
    );
    if (out == null) return;
    setState(() {
      _selected
        ..clear()
        ..add(out.node.id);
      _selectedEdge = null;
    });
    widget.onStateChanged?.call();
  }

  /// Where the bubble of a comment at [pin] goes on screen (null when what
  /// it is pinned to is gone).
  Offset? _pinScreen(BoardPin pin, Board board) {
    if (pin.node case final id?) {
      final n = board.node(id);
      return n == null ? null : _screenRect(n).topRight + const Offset(-12, -14);
    }
    return Offset(pin.x! * _zoom + _pan.dx, pin.y! * _zoom + _pan.dy) + const Offset(-2, -26);
  }

  /// The open comment card, beside its pin and kept in view (drawn over
  /// the canvas, so presses on it are its own).
  Widget? _commentCardView(Board board) {
    final card = _commentCard;
    if (card == null || widget.depth > 0) return null;
    final at = _pinScreen(card.pin, board);
    final artifact = _ws.project.artifact(widget.boardId);
    if (at == null || artifact == null) return null;
    if (card.thread case final id? when !_ws.project.threadsFor(widget.boardId).any((t) => t.id == id)) return null;
    return Positioned.fill(
      child: CustomSingleChildLayout(
        delegate: _BesideDelegate(at),
        child: BoardCommentCard(
          key: ValueKey('comment-${card.thread ?? card.pin.toJson()}'),
          board: artifact,
          pin: card.pin,
          threadId: card.thread,
          onClose: () {
            setState(() => _commentCard = null);
            _focus.requestFocus();
          },
          onPosted: (id) => setState(() => _commentCard = (pin: card.pin, thread: id)),
        ),
      ),
    );
  }

  /// Bubbles for the open threads pinned on this board, in screen space.
  List<Widget> _pins(Board board, ColorScheme scheme) {
    final out = <Widget>[];
    final view = Offset.zero & _size;
    for (final t in _ws.project.threadsFor(widget.boardId)) {
      final pin = t.pin;
      if (pin == null) continue;
      final at = _pinScreen(pin, board);
      if (at == null) continue;
      if (!view.inflate(20).contains(at)) continue;
      final first = t.comments.isEmpty ? '' : t.comments.first.body;
      out.add(
        Positioned(
          left: at.dx,
          top: at.dy,
          child: Tooltip(
            message: first.length > 160 ? '${first.substring(0, 159)}…' : first,
            child: Material(
              color: _ws.focusedThread == t.id || _selectedThread == t.id ? scheme.primary : scheme.tertiary,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: scheme.surface, width: 1.5),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  topRight: Radius.circular(12),
                  bottomRight: Radius.circular(12),
                ),
              ),
              elevation: 2,
              child: InkWell(
                // Picks it (Delete deletes it) and opens it.
                onTap: () {
                  setState(() {
                    _selectedThread = t.id;
                    _selected.clear();
                    _selectedEdge = null;
                    _lines.clear();
                  });
                  _focus.requestFocus();
                  _openComment(pin, thread: t.id);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.mode_comment_rounded, size: 13, color: scheme.onTertiary),
                      const SizedBox(width: 3),
                      Text('${t.comments.length}', style: TextStyle(fontSize: 11.5, color: scheme.onTertiary)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return out;
  }

  // ------------------------------------------------------------- pointer

  bool _insideInteractiveChild(Offset world) {
    for (final id in [_editing, _focusedNested]) {
      final n = id == null ? null : _board?.node(id);
      if (n != null && _worldRect(n).contains(world)) return true;
    }
    return false;
  }

  void _onPointerDown(PointerDownEvent e) {
    final board = _board;
    if (board == null) return;
    if (_blockPress) {
      _blockPress = false;
      return;
    }
    final local = e.localPosition;
    final world = _toWorld(local);
    if (_insideInteractiveChild(world)) return;
    if (_commentCard != null || _selectedThread != null) {
      setState(() {
        _commentCard = null;
        _selectedThread = null;
      });
    }
    _focus.requestFocus();
    if (_editing != null) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _editing = null);
    }
    if (_focusedNested != null) _exitNested();

    final isDouble =
        _lastDownTime != null &&
        e.timeStamp - _lastDownTime! < const Duration(milliseconds: 380) &&
        (local - _lastDownPos!).distance < 6;
    _lastDownTime = isDouble ? null : e.timeStamp;
    _lastDownPos = local;
    _dragMoved = false;

    _secondary = e.buttons & kSecondaryMouseButton != 0;
    _enterOnUp = null;
    // The middle or right button pans, as does the left with Space held.
    if (e.buttons & (kMiddleMouseButton | kSecondaryMouseButton) != 0 ||
        HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space)) {
      _drag = _Drag.pan;
      return;
    }
    // The frame tool: drag around cards to frame them, or click for an
    // empty frame.
    if (_tool == BoardTool.frame) {
      _drag = _Drag.frame;
      _marqueeStart = local;
      setState(() => _marquee = Rect.fromPoints(local, local));
      return;
    }
    // The Line and Arrow tools draw from where the drag starts (on a node,
    // or a free point) to where it ends.
    if (_tool == BoardTool.line || _tool == BoardTool.arrow) {
      _drag = _Drag.line;
      setState(() {
        _lineFrom = _hitNode(world)?.id;
        _lineFromAt = world;
        _lineCursor = local;
        _lineTarget = null;
      });
      return;
    }
    // A shape tool draws the shape as big as the drag.
    if (_shapeTools.contains(_tool)) {
      _drag = _Drag.shape;
      _marqueeStart = local;
      setState(() => _drawnShape = Rect.fromPoints(local, local));
      return;
    }
    // The comment tool pins a new comment to what is clicked, or to the
    // point clicked on the empty board.
    if (_tool == BoardTool.comment) {
      tool = BoardTool.select;
      final node = _hitNode(world);
      setState(() {
        _selected
          ..clear()
          ..addAll([?node?.id]);
        _lines.clear();
        _selectedEdge = null;
      });
      _openComment(node != null ? BoardPin.node(node.id) : BoardPin.at(world.dx.roundToDouble(), world.dy.roundToDouble()));
      return;
    }
    if (_tool != BoardTool.select) {
      _createWithTool(world);
      return;
    }

    if (_selectedEdge case final id?) {
      final edge = board.edges.where((e) => e.id == id).firstOrNull;
      final (bends, adds) = _bendHandles();
      // A drawn line's ends can be dragged to another node or anywhere.
      if (edge != null && edge.isLine) {
        final ends = _lineEnds(edge, board);
        for (final (i, end) in ends.indexed) {
          if ((end - local).distance > 9) continue;
          _drag = _Drag.lineEnd;
          _lineEndIsStart = i == 0;
          return;
        }
      }
      if (edge != null) {
        for (var i = 0; i < bends.length; i++) {
          if ((bends[i] - local).distance > 9) continue;
          if (isDouble) {
            setState(() => edge.points.removeAt(i));
            _save(edges: [id], label: 'Straighten connector');
            return;
          }
          _drag = _Drag.bend;
          _bend = i;
          _bendNew = false;
          return;
        }
        for (var i = 0; i < adds.length; i++) {
          if ((adds[i] - local).distance > 9) continue;
          final at = _toWorld(adds[i]);
          setState(() => edge.points.insert(i, (at.dx.roundToDouble(), at.dy.roundToDouble())));
          _drag = _Drag.bend;
          _bend = i;
          _bendNew = true;
          return;
        }
      }
    }

    // A whole group picked scales from the corners of its outline.
    if (_groupBox() case final box? when widget.interactive) {
      if (OverlayPainter.cornerAt(box, local) case final corner?) {
        _beginScale(board, corner, world);
        return;
      }
    }

    if (_selected.length == 1 && _wholeGroup() == null) {
      final n = board.node(_selected.first);
      if (n != null && !_fitted(n)) {
        final r = _screenRect(n);
        if (OverlayPainter.cornerAt(r, local) case final corner?) {
          _drag = _Drag.resize;
          _dragStart = world;
          _resizeCorner = corner;
          _originBox = Rect.fromLTWH(n.x, n.y, n.w, n.h);
          return;
        }
        if ((OverlayPainter.connectHandle(r) - local).distance < 10) {
          _drag = _Drag.connect;
          _connectFrom = n.id;
          _connectTo = local;
          return;
        }
      }
    }

    final node = _hitNode(world);
    if (node != null) {
      if (isDouble) {
        if (_tiles.contains(node.id)) {
          showRect(_worldRect(node));
        } else {
          _activate(node);
        }
        return;
      }
      // A node in a group picks the group; a second click on it, without
      // a drag, picks the node alone.
      final (members, memberLines) = _grouped([node.id], const []);
      setState(() {
        final lines = {..._selectedLines};
        _selectedEdge = null;
        if (HardwareKeyboard.instance.isShiftPressed) {
          if (_selected.contains(node.id)) {
            _selected.removeAll(members);
            lines.removeAll(memberLines);
          } else {
            _selected.addAll(members);
            lines.addAll(memberLines);
          }
          _setLines(lines);
        } else if (!_selected.contains(node.id)) {
          _selected
            ..clear()
            ..addAll(members);
          _setLines(memberLines);
        } else if (node.group != null && _wholeGroup() == node.group) {
          _enterOnUp = node.id;
          _enterLine = false;
        }
      });
      _beginMove(board, world);
      return;
    }

    final edge = _hitEdge(local);
    if (edge != null && !isDouble && edge.isLine && _selectedLines.contains(edge.id)) {
      // A line of the selection: Shift takes it out, a drag moves it all.
      if (HardwareKeyboard.instance.isShiftPressed) {
        setState(() => _setLines(_selectedLines.where((id) => id != edge.id).toList()));
        widget.onStateChanged?.call();
        return;
      }
      if (edge.group != null && _wholeGroup() == edge.group) {
        _enterOnUp = edge.id;
        _enterLine = true;
      }
      _beginMove(board, world);
      return;
    }
    if (edge != null && edge.group != null && !isDouble) {
      // A line in a group picks the group.
      final adding = HardwareKeyboard.instance.isShiftPressed;
      final keptLines = adding ? {..._selectedLines} : <String>{};
      final (members, memberLines) = _grouped(const [], [edge.id]);
      setState(() {
        _selectedEdge = null;
        if (!adding) _selected.clear();
        _selected.addAll(members);
        _setLines({...keptLines, ...memberLines});
      });
      _beginMove(board, world);
      return;
    }
    if (edge != null && edge.isLine && HardwareKeyboard.instance.isShiftPressed && (_selected.isNotEmpty || _selectedLines.isNotEmpty || _selectedEdge != null)) {
      // Shift-click adds a line to the selection.
      setState(() {
        final lines = {..._selectedLines, ?_selectedEdge, edge.id};
        _selectedEdge = null;
        _setLines(lines);
      });
      widget.onStateChanged?.call();
      return;
    }
    if (edge != null) {
      setState(() {
        _selected.clear();
        _lines.clear();
        _selectedEdge = edge.id;
      });
      if (isDouble) {
        _editEdgeLabel(edge);
      } else if (edge.isLine && (edge.from.isEmpty || edge.to.isEmpty)) {
        // A line with a free end moves when dragged (its free ends and
        // bends; an end on a node stays on it).
        _drag = _Drag.lineMove;
        _dragStart = world;
        _lineOriginFrom = edge.fromAt;
        _lineOriginTo = edge.toAt;
        _lineOriginPoints = [...edge.points];
      }
      widget.onStateChanged?.call();
      return;
    }

    if (isDouble) {
      _tool = BoardTool.sticky;
      _createWithTool(world);
      return;
    }
    // On the background, a drag selects what it is drawn around (with
    // Shift, adding to the selection); a read-only board just pans.
    final adding = HardwareKeyboard.instance.isShiftPressed;
    final keptLines = adding ? {..._selectedLines} : <String>{};
    setState(() {
      if (!adding) _selected.clear();
      _selectedEdge = null;
      _setLines(keptLines);
    });
    widget.onStateChanged?.call();
    if (!widget.interactive) {
      _drag = _Drag.pan;
      return;
    }
    _drag = _Drag.marquee;
    _marqueeBase = {..._selected};
    _marqueeLines = keptLines;
    _marqueeStart = local;
    _marquee = Rect.fromPoints(local, local);
  }

  /// Starts moving the selection (with what its frames hold, and its
  /// lines) from [world].
  void _beginMove(Board board, Offset world) {
    _drag = _Drag.move;
    _dragStart = world;
    // A frame carries what it holds.
    final moving = _withContents(board.nodes.where((n) => _selected.contains(n.id)));
    _origin
      ..clear()
      ..addAll({
        for (final n in board.nodes)
          if (moving.contains(n.id)) n.id: Offset(n.x, n.y),
      });
    _originBends
      ..clear()
      ..addAll({
        for (final e in board.edges)
          if (e.points.isNotEmpty && moving.contains(e.from) && moving.contains(e.to)) e.id: [...e.points],
      });
    final lines = _selectedLines;
    _originLines
      ..clear()
      ..addAll({
        for (final e in board.edges)
          if (lines.contains(e.id)) e.id: (e.fromAt, e.toAt, [...e.points]),
      });
    widget.onStateChanged?.call();
  }

  Set<String> _lineIds(Board board) => {for (final e in board.edges) if (e.isLine) e.id};

  /// Whether a route (on screen) passes through [rect].
  static bool _routeTouches(List<Offset> route, Rect rect) {
    if (route.isEmpty) return false;
    if (route.length == 1) return rect.contains(route.single);
    for (var i = 0; i + 1 < route.length; i++) {
      for (var t = 0; t <= 8; t++) {
        if (rect.contains(Offset.lerp(route[i], route[i + 1], t / 8)!)) return true;
      }
    }
    return false;
  }

  void _onPointerMove(PointerMoveEvent e) {
    final board = _board;
    if (board == null || _drag == _Drag.none) return;
    final world = _toWorld(e.localPosition);
    switch (_drag) {
      case _Drag.pan:
        setState(() => _pan += e.localDelta);
        _dragMoved = true;
      case _Drag.move:
        final delta = world - _dragStart;
        if (delta.distance * _zoom > 2) _dragMoved = true;
        if (!_dragMoved) return;
        setState(() {
          for (final n in board.nodes) {
            final o = _origin[n.id];
            if (o != null) {
              n
                ..x = (o.dx + delta.dx).roundToDouble()
                ..y = (o.dy + delta.dy).roundToDouble();
            }
          }
          BoardPoint shift(BoardPoint p) => ((p.$1 + delta.dx).roundToDouble(), (p.$2 + delta.dy).roundToDouble());
          for (final e in board.edges) {
            if (_originLines[e.id] case (final from, final to, final points)) {
              if (e.from.isEmpty && from != null) e.fromAt = shift(from);
              if (e.to.isEmpty && to != null) e.toAt = shift(to);
              e.points = [for (final p in points) shift(p)];
              continue;
            }
            final o = _originBends[e.id];
            if (o != null) e.points = [for (final p in o) shift(p)];
          }
          _dropFrame = _frameUnder(board);
        });
      case _Drag.resize:
        final n = board.node(_selected.first);
        if (n == null) return;
        final r = resizedBox(
          _originBox,
          _resizeCorner,
          world - _dragStart,
          keepRatio: HardwareKeyboard.instance.isShiftPressed,
        );
        _dragMoved = true;
        setState(() {
          n
            ..x = r.left.roundToDouble()
            ..y = r.top.roundToDouble()
            ..w = r.width.roundToDouble()
            ..h = r.height.roundToDouble();
        });
      case _Drag.scale:
        final r = resizedBox(_originBox, _resizeCorner, world - _dragStart, keepRatio: true, minW: 16, minH: 16);
        _dragMoved = true;
        setState(() => _scaleTo(board, r));
      case _Drag.bend:
        final edge = board.edges.where((x) => x.id == _selectedEdge).firstOrNull;
        if (edge == null || _bend < 0 || _bend >= edge.points.length) return;
        _dragMoved = true;
        setState(() => edge.points[_bend] = (world.dx.roundToDouble(), world.dy.roundToDouble()));
      case _Drag.connect:
        setState(() {
          _connectTo = e.localPosition;
          _connectTarget = _hitNode(world, except: _connectFrom)?.id;
        });
      case _Drag.frame:
        setState(() => _marquee = Rect.fromPoints(_marqueeStart!, e.localPosition));
      case _Drag.shape:
        setState(() => _drawnShape = _shapeRect(_marqueeStart!, e.localPosition));
      case _Drag.line:
        setState(() {
          _lineCursor = e.localPosition;
          _lineTarget = _hitNode(world, except: _lineFrom)?.id;
        });
      case _Drag.lineEnd:
        final edge = board.edges.where((x) => x.id == _selectedEdge).firstOrNull;
        if (edge == null) return;
        _dragMoved = true;
        final other = _lineEndIsStart ? edge.to : edge.from;
        final target = _hitNode(world, except: other.isEmpty ? null : other)?.id;
        final at = (world.dx.roundToDouble(), world.dy.roundToDouble());
        setState(() {
          if (_lineEndIsStart) {
            edge
              ..from = target ?? ''
              ..fromAt = target == null ? at : null;
          } else {
            edge
              ..to = target ?? ''
              ..toAt = target == null ? at : null;
          }
        });
      case _Drag.lineMove:
        final edge = board.edges.where((x) => x.id == _selectedEdge).firstOrNull;
        if (edge == null) return;
        _dragMoved = true;
        final d = world - _dragStart;
        BoardPoint shift(BoardPoint p) => ((p.$1 + d.dx).roundToDouble(), (p.$2 + d.dy).roundToDouble());
        setState(() {
          if (edge.from.isEmpty && _lineOriginFrom != null) edge.fromAt = shift(_lineOriginFrom!);
          if (edge.to.isEmpty && _lineOriginTo != null) edge.toAt = shift(_lineOriginTo!);
          edge.points = [for (final p in _lineOriginPoints) shift(p)];
        });
      case _Drag.marquee:
        final rect = Rect.fromPoints(_marqueeStart!, e.localPosition);
        setState(() {
          _marquee = rect;
          _selected
            ..clear()
            ..addAll(_marqueeBase)
            ..addAll([
              for (final n in board.nodes)
                if (!_tileOf.containsKey(n.id) &&
                    (n.type == BoardNodeType.frame
                        ? rect.contains(_screenRect(n).topLeft) && rect.contains(_screenRect(n).bottomRight)
                        : rect.overlaps(_screenRect(n))))
                  n.id,
            ]);
          // Drawn lines that pass through the area come too.
          _setLines({
            ..._marqueeLines,
            for (final g in _edgeGeometry())
              if (_lineIds(board).contains(g.id) && _routeTouches(g.route, rect)) g.id,
          });
          // What is in a group brings the rest of it.
          _selectGrouped();
        });
      case _Drag.none:
        break;
    }
  }

  void _onPointerUp(PointerEvent e) {
    final drag = _drag;
    _drag = _Drag.none;
    switch (drag) {
      case _Drag.move:
        setState(() => _dropFrame = null);
        // The dragged nodes (not what frames carry) join the frame they are
        // dropped on, or leave theirs.
        if (_dragMoved) {
          _save(nodes: _origin.keys.toList(), edges: _originLines.keys.toList(), regroup: _selected.toList(), label: 'Move on board');
        } else if (_enterOnUp case final id?) {
          // A second click on a group: the member clicked alone.
          setState(() {
            _selected.clear();
            _lines.clear();
            if (_enterLine) {
              _setLines([id]);
            } else {
              _selected.add(id);
            }
          });
          widget.onStateChanged?.call();
        }
        _enterOnUp = null;
      case _Drag.resize:
        if (_dragMoved) _save(nodes: _selected.toList(), label: 'Resize');
      case _Drag.scale:
        if (_dragMoved) _save(nodes: _scaleNodes.keys.toList(), edges: _scaleEdges.keys.toList(), label: 'Scale group');
      case _Drag.bend:
        final id = _selectedEdge;
        final edge = _board?.edges.where((x) => x.id == id).firstOrNull;
        if (id == null || edge == null) break;
        if (_dragMoved) {
          _save(edges: [id], label: 'Bend connector');
        } else if (_bendNew && _bend < edge.points.length) {
          setState(() => edge.points.removeAt(_bend));
        }
      case _Drag.pan:
        if (_dragMoved) {
          _viewChanged();
        } else if (_secondary && e is PointerUpEvent && widget.interactive) {
          _contextMenu(e.position, e.localPosition);
        }
      case _Drag.connect:
        final from = _connectFrom;
        final to = _connectTarget;
        setState(() {
          _connectFrom = null;
          _connectTo = null;
          _connectTarget = null;
        });
        if (from != null && to != null) _connect(from, to);
      case _Drag.marquee:
        setState(() => _marquee = null);
        widget.onStateChanged?.call();
      case _Drag.frame:
        final drawn = _marquee;
        setState(() => _marquee = null);
        tool = BoardTool.select;
        if (drawn != null) _drawFrame(drawn);
      case _Drag.shape:
        final drawn = _drawnShape;
        setState(() => _drawnShape = null);
        if (drawn != null) _drawShape(drawn);
      case _Drag.line:
        _finishLine();
      case _Drag.lineEnd || _Drag.lineMove:
        if (_dragMoved && _selectedEdge != null) {
          _save(edges: [_selectedEdge!], label: drag == _Drag.lineEnd ? 'Move line end' : 'Move line');
        }
      case _Drag.none:
        break;
    }
  }

  static const _shapeTools = {BoardTool.rect, BoardTool.ellipse, BoardTool.polygon};

  /// Where the line being drawn starts, on screen: the middle of its node,
  /// or its free point.
  Offset? _lineStart() {
    if (_drag != _Drag.line) return null;
    final from = _lineFrom == null ? null : _board?.node(_lineFrom!);
    return from != null ? _screenRect(from).center : _lineFromAt * _zoom + _pan;
  }

  /// The two ends of drawn line [e] on screen (none when it isn't drawn).
  List<Offset> _lineEnds(BoardEdge e, Board board) {
    final route = _screenRoute(e, board);
    return route == null ? const [] : [route.first, route.last];
  }

  /// Adds the line the Line or Arrow tool drew, selected; the Arrow tool's
  /// has an arrowhead at its end. A click (no drag, no target) draws
  /// nothing: the tool stays, and says how it works.
  void _finishLine() {
    final cursor = _lineCursor;
    final from = _lineFrom, to = _lineTarget, fromAt = _lineFromAt;
    setState(() {
      _lineCursor = null;
      _lineTarget = null;
      _lineFrom = null;
    });
    if (cursor == null) return;
    if (to == null && (cursor - (_lineFromAt * _zoom + _pan)).distance < 8) {
      showToast(context, 'Drag to draw the line, from a shape or card to another, or anywhere');
      return;
    }
    final arrow = _tool == BoardTool.arrow;
    tool = BoardTool.select;
    final end = _toWorld(cursor);
    BoardPoint point(Offset o) => (o.dx.roundToDouble(), o.dy.roundToDouble());
    final edge = _ws.mutate(
      label: arrow ? 'Draw arrow' : 'Draw line',
      (p) => p.drawLine(
        widget.boardId,
        from: from,
        fromAt: from == null ? point(fromAt) : null,
        to: to,
        toAt: to == null ? point(end) : null,
        heads: arrow ? 'end' : 'none',
      ),
    );
    if (edge == null) return;
    setState(() {
      _selected.clear();
      _selectedEdge = edge.id;
    });
    widget.onStateChanged?.call();
  }

  /// The rectangle a shape drag from [from] to [to] draws; with Shift, a
  /// square (a circle, an even polygon).
  Rect _shapeRect(Offset from, Offset to) {
    if (!HardwareKeyboard.instance.isShiftPressed) return Rect.fromPoints(from, to);
    final d = to - from;
    final side = math.max(d.dx.abs(), d.dy.abs());
    return Rect.fromPoints(from, from + Offset(d.dx.isNegative ? -side : side, d.dy.isNegative ? -side : side));
  }

  /// Adds the shape the current tool drew over [screen], selected. A click
  /// (no drag) draws nothing: the tool stays, and says how it works.
  void _drawShape(Rect screen) {
    final shape = _tool.name;
    if (screen.width < 6 && screen.height < 6) {
      showToast(context, 'Drag to draw the shape as big as you want it (Shift for even sides)');
      return;
    }
    tool = BoardTool.select;
    final area = Rect.fromPoints(_toWorld(screen.topLeft), _toWorld(screen.bottomRight));
    final node = BoardNode(
      id: '',
      type: BoardNodeType.shape,
      shape: shape,
      sides: _ws.polygonSides,
      w: math.max(24, area.width).roundToDouble(),
      h: math.max(24, area.height).roundToDouble(),
      text: '',
    );
    place([node], world: area.topLeft + Offset(node.w / 2, node.h / 2));
  }

  /// Makes a frame from a rectangle drawn on screen with the frame tool:
  /// around the nodes that lie in it (those not in a frame that does too),
  /// or, around nothing, an empty frame that size (a click: a default one
  /// there). Then its title is edited.
  void _drawFrame(Rect screen) {
    final board = _board;
    if (board == null) return;
    final area = Rect.fromPoints(_toWorld(screen.topLeft), _toWorld(screen.bottomRight));
    final inside = [
      for (final n in board.nodes)
        if (area.contains(Offset(Board.anchorOf(n).$1, Board.anchorOf(n).$2)) &&
            (n.type != BoardNodeType.frame || area.contains(_worldRect(n).bottomRight)))
          n,
    ];
    final ids = {for (final n in inside) n.id};
    final top = [
      for (final n in inside)
        if (!board.framesOf(n).any((f) => ids.contains(f.id))) n.id,
    ];
    BoardNode? frame;
    if (top.isNotEmpty) {
      frame = _ws.mutate(label: 'Frame', (p) => p.frameNodes(widget.boardId, top, title: ''));
    } else {
      final small = screen.width < 12 && screen.height < 12;
      final placed = place([
        BoardNode(
          id: '',
          type: BoardNodeType.frame,
          w: small ? 900 : math.max(200, area.width).roundToDouble(),
          h: small ? 600 : math.max(160, area.height).roundToDouble(),
          text: '',
        ),
      ], world: area.center);
      frame = placed.firstOrNull;
    }
    if (frame == null) return;
    setState(() {
      _selected
        ..clear()
        ..add(frame!.id);
      _editing = frame.id;
    });
    widget.onStateChanged?.call();
  }

  void _onHover(PointerHoverEvent e) {
    _pointer = e.localPosition;
    var cursor = SystemMouseCursors.basic;
    final group = _tool == BoardTool.select ? _groupBox() : null;
    final groupCorner = group == null ? null : OverlayPainter.cornerAt(group, e.localPosition);
    if (_tool != BoardTool.select) {
      cursor = SystemMouseCursors.precise;
    } else if (groupCorner != null) {
      cursor = groupCorner.isEven ? SystemMouseCursors.resizeUpLeftDownRight : SystemMouseCursors.resizeUpRightDownLeft;
    } else if (_selected.length == 1) {
      final n = _board?.node(_selected.first);
      if (n != null && !_fitted(n)) {
        final r = _screenRect(n);
        if (OverlayPainter.cornerAt(r, e.localPosition) case final corner?) {
          cursor = corner.isEven ? SystemMouseCursors.resizeUpLeftDownRight : SystemMouseCursors.resizeUpRightDownLeft;
        } else if ((OverlayPainter.connectHandle(r) - e.localPosition).distance < 10) {
          cursor = SystemMouseCursors.precise;
        }
      }
    }
    if (cursor != _cursor) setState(() => _cursor = cursor);
    final over = _tool == BoardTool.select && _drag == _Drag.none ? _hitNode(_toWorld(e.localPosition)) : null;
    final hovered = over?.type == BoardNodeType.artifact ? over!.id : null;
    if (hovered != _hovered) setState(() => _hovered = hovered);
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    if (_insideInteractiveChild(_toWorld(e.localPosition))) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (event) {
      final scroll = event as PointerScrollEvent;
      zoomBy(math.exp(-scroll.scrollDelta.dy / 500), scroll.localPosition);
    });
  }

  void _onPanZoom(PointerPanZoomUpdateEvent e) {
    setState(() => _pan += e.localPanDelta);
    if (e.scale != 1) zoomBy(1 + (e.scale - 1) * 0.05, e.localPosition);
    _viewChanged();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || _editing != null) return KeyEventResult.ignored;
    // Typing in a field on the board (a comment) is the field's.
    if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
      deleteSelection();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_focusedNested != null) {
        _exitNested();
      } else if (_commentCard != null || _selectedThread != null) {
        setState(() {
          _commentCard = null;
          _selectedThread = null;
        });
      } else if (_tool != BoardTool.select) {
        tool = BoardTool.select;
      } else if (_selected.isNotEmpty || _selectedEdge != null || _selectedLines.isNotEmpty) {
        setState(() {
          _selected.clear();
          _selectedEdge = null;
          _lines.clear();
        });
      } else {
        widget.onExit?.call();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyG && HardwareKeyboard.instance.isControlPressed && widget.interactive) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        ungroupSelection();
      } else {
        groupSelection();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF && HardwareKeyboard.instance.isControlPressed && widget.depth == 0) {
      findCard();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF &&
        !HardwareKeyboard.instance.isControlPressed &&
        followLink(back: HardwareKeyboard.instance.isShiftPressed)) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL && !HardwareKeyboard.instance.isControlPressed) {
      toggleSpotlight();
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isControlPressed && widget.interactive) {
      if (key == LogicalKeyboardKey.keyC && copySelection()) return KeyEventResult.handled;
      if (key == LogicalKeyboardKey.keyX && copySelection()) {
        deleteSelection();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        paste();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD && (_selected.isNotEmpty || _selectedEdge != null || _selectedLines.isNotEmpty)) {
        duplicateSelection();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.keyA && HardwareKeyboard.instance.isControlPressed) {
      setState(() => _selected.addAll(_board?.nodes.map((n) => n.id) ?? const []));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    _reload(ws);
    final board = _board;
    if (board == null) {
      return Center(
        child: Text('Whiteboard unavailable', style: TextStyle(color: scheme.onSurfaceVariant)),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        _initView(ws);
        _handleFocus(ws);
        final visible = (Offset.zero & _size).inflate(200);
        _computeTiles(board);
        final groupBox = _groupBox();
        final single = _selected.length == 1 && groupBox == null ? board.node(_selected.first) : null;
        final ancestors = {...widget.ancestors, widget.boardId};
        final lit = _lit(board);
        // In the spotlight, what the selection isn't connected to recedes.
        Widget dim(String id, Widget child) => AnimatedOpacity(
          opacity: lit == null || lit.contains(id) ? 1 : 0.2,
          duration: const Duration(milliseconds: 160),
          child: child,
        );
        Widget node(BoardNode n) => Positioned.fromRect(
          key: ValueKey(n.id),
          rect: _screenRect(n),
          child: dim(n.id, FittedBox(fit: BoxFit.fill, child: _nodeView(n, single, ws, ancestors))),
        );
        final edges = _edgeGeometry();
        EdgePainter edgePainter({bool over = false}) => EdgePainter(
          edges: edges,
          zoom: _zoom,
          relationColor: scheme.primary,
          drawingColor: scheme.onSurfaceVariant,
          selectedColor: scheme.tertiary,
          labelBackground: scheme.surface,
          labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          over: over,
          fadedAlpha: lit == null ? 0.3 : 0.1,
        );

        final canvas = Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: GridPainter(pan: _pan, zoom: _zoom, color: scheme.outlineVariant),
              ),
            ),
            // Frames under the connectors, cards over them; zoomed out,
            // groups as tiles, their contents hidden.
            for (final n in board.nodes)
              if (n.type == BoardNodeType.frame && !_tileOf.containsKey(n.id) && _screenRect(n).overlaps(visible))
                _tiles.contains(n.id)
                    ? Positioned.fromRect(
                        key: ValueKey('tile-${n.id}'),
                        rect: _screenRect(n),
                        child: IgnorePointer(child: dim(n.id, _tile(board, n, ws, text: false))),
                      )
                    : node(n),
            Positioned.fill(child: CustomPaint(painter: edgePainter())),
            for (final n in board.nodes)
              if (n.type != BoardNodeType.frame && !_tileOf.containsKey(n.id) && _screenRect(n).overlaps(visible))
                node(n),
            for (final n in board.nodes)
              if (n.type == BoardNodeType.frame &&
                  _editing != n.id &&
                  !_tiles.contains(n.id) &&
                  !_tileOf.containsKey(n.id) &&
                  _screenRect(n).overlaps(visible))
                () {
                  final label = _frameLabel(n);
                  return Positioned.fromRect(
                    key: ValueKey('label-${n.id}'),
                    rect: label.rect,
                    child: IgnorePointer(
                      child: dim(n.id, FrameLabel(node: n, size: label.size, tint: _frameTint(board, n))),
                    ),
                  );
                }(),
            for (final id in _tiles)
              if (board.node(id) case final n? when _screenRect(n).overlaps(visible))
                Positioned.fromRect(
                  key: ValueKey('tile-text-$id'),
                  rect: _screenRect(n),
                  child: IgnorePointer(child: dim(id, _tile(board, n, ws, text: true))),
                ),
            ?_hoverTip(board, ws),
            // Cards measured unseen, in full (see fitCards).
            for (final n in _measuring.values)
              Positioned(
                key: ValueKey('measure-${n.id}'),
                left: 0,
                top: 0,
                width: n.w,
                height: n.h,
                child: Offstage(
                  child: BoardNodeView(
                    node: n,
                    detail: CardDetail.full,
                    depth: widget.depth,
                    ancestors: ancestors,
                    editing: false,
                    onCommitText: (_) {},
                    onCancelEdit: () {},
                    nestedFocused: false,
                    onNestedViewChanged: (_) {},
                    onExitNested: () {},
                  ),
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: edgePainter(over: true))),
            ),
            if (_drawnShape case final r?)
              Positioned.fromRect(
                rect: r,
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: ShapePainter(
                      shape: _tool.name,
                      sides: _ws.polygonSides,
                      fill: Colors.transparent,
                      stroke: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: OverlayPainter(
                    selected: [
                      for (final n in board.nodes)
                        if (_selected.contains(n.id) && groupBox == null) _screenRect(n),
                    ],
                    groupBox: groupBox,
                    groupHandles: widget.interactive && _editing == null,
                    handlesFor: single == null || !widget.interactive || _editing != null || _fitted(single)
                        ? null
                        : _screenRect(single),
                    marquee: _marquee,
                    connectFrom:
                        _lineStart() ??
                        (_connectFrom == null || board.node(_connectFrom!) == null
                            ? null
                            : _screenRect(board.node(_connectFrom!)!).center),
                    connectTo: _drag == _Drag.line ? _lineCursor : _connectTo,
                    connectTarget: _drag == _Drag.line
                        ? (_lineTarget == null || board.node(_lineTarget!) == null
                              ? null
                              : _screenRect(board.node(_lineTarget!)!))
                        : _dropFrame != null && board.node(_dropFrame!) != null
                        ? _screenRect(board.node(_dropFrame!)!)
                        : _connectTarget == null || board.node(_connectTarget!) == null
                        ? null
                        : _screenRect(board.node(_connectTarget!)!),
                    color: scheme.primary,
                    surface: scheme.surface,
                    bends: _bendHandles().$1,
                    addBends: _bendHandles().$2,
                    ends: switch (_selectedEdge == null ? null : board.edges.where((e) => e.id == _selectedEdge).firstOrNull) {
                      final e? when e.isLine && widget.interactive => _lineEnds(e, board),
                      _ => const [],
                    },
                  ),
                ),
              ),
            ),
            if (board.nodes.isEmpty && widget.depth == 0)
              Center(
                child: Text(
                  'Empty board. Pick a tool above, drag documents here from the tree,\n'
                  'double-click to drop a sticky note, or right-click for more.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
          ],
        );

        final interactiveCanvas = Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerUp,
            onPointerHover: _onHover,
            onPointerSignal: _onSignal,
            onPointerPanZoomUpdate: _onPanZoom,
            child: MouseRegion(
              onExit: (_) {
                if (_hovered != null) setState(() => _hovered = null);
              },
              cursor: _drag == _Drag.pan ? SystemMouseCursors.grabbing : _cursor,
              child: ColoredBox(color: Colors.transparent, child: canvas),
            ),
          ),
        );

        if (!widget.interactive) {
          return IgnorePointer(child: ClipRect(child: canvas));
        }

        // Files dropped from the desktop, blocks dragged out of document
        // cards, and artifacts from the tree.
        return DropTarget(
          // Not behind a window (a document open over the board).
          enable: widget.depth == 0 && (ModalRoute.isCurrentOf(context) ?? true),
          onDragEntered: (_) => setState(() => _filesOver = true),
          onDragExited: (_) => setState(() => _filesOver = false),
          onDragDone: (d) {
            setState(() => _filesOver = false);
            addMedia([for (final f in d.files) IncomingMedia.file(f.path)], world: _toWorld(d.localPosition));
          },
          child: DragTarget<BlockDrag>(
          onAcceptWithDetails: (d) => _dropBlock(d.data, d.offset),
          builder: (context, _, _) => DragTarget<String>(
            onWillAcceptWithDetails: (d) => d.data != widget.boardId,
            onAcceptWithDetails: (d) {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null) return;
              placeArtifact(d.data, world: _toWorld(box.globalToLocal(d.offset)));
            },
            builder: (context, candidates, _) => Stack(
              children: [
                Positioned.fill(child: ClipRect(child: interactiveCanvas)),
                if (candidates.isNotEmpty || _filesOver)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: scheme.primary, width: 2),
                          color: scheme.primary.withValues(alpha: 0.04),
                        ),
                      ),
                    ),
                  ),
                if (widget.depth == 0) ..._pins(board, scheme),
                _nestedHintView(scheme),
                ?_commentCardView(board),
                ..._selectionBar(scheme),
                ?_inspector(),
                if (widget.depth > 0) Positioned(right: 8, top: 8, child: _NestedBadge(onExit: widget.onExit)),
                if (widget.depth == 0 && widget.interactive && board.hide != null)
                  Positioned(left: 12, bottom: 40, child: _HidingChip(board: board, onTap: _editHide)),
              ],
            ),
          ),
          ),
        );
      },
    );
  }

  /// The views a Kanban card can show (more than one, or none).
  List<KanbanView> _kanbanViews(String kanbanId) {
    try {
      final views = _ws.project.readKanban(kanbanId).views;
      return views.length > 1 ? views : const [];
    } on ProjectException {
      return const [];
    }
  }

  /// Edits which cards the board hides, as rules (or the search syntax),
  /// each change applied at once.
  Future<void> _editHide() async {
    final ws = _ws;
    await showDialog<void>(
      context: context,
      builder: (context) => WorkspaceScope(
        workspace: ws,
        child: ListenableBuilder(
          listenable: ws,
          builder: (context, _) {
            final board = ws.project.readBoard(widget.boardId);
            final scheme = Theme.of(context).colorScheme;
            return AlertDialog(
              title: const Text('Hide cards'),
              content: SizedBox(
                width: 560,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cards whose document matches leave this board, now and whenever a document comes to match, '
                      'and their gaps close. When one no longer matches, its card comes back into its frame. '
                      'The documents stay in the project.',
                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 14),
                    FilterBar(
                      filter: board.hide ?? '',
                      onChange: (q) => ws.mutate(label: 'Hide cards', (p) => p.setBoardHide(widget.boardId, q)),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      board.hidden.isEmpty
                          ? 'No card is hidden.'
                          : '${board.hidden.length} card${board.hidden.length == 1 ? '' : 's'} off the board.',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              actions: [
                if (board.hide != null)
                  TextButton(
                    onPressed: () => ws.mutate(label: 'Show every card', (p) => p.setBoardHide(widget.boardId, null)),
                    child: const Text('Show every card'),
                  ),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The scaled content of node [n]. The same widget is handed back while
  /// nothing it shows has changed, so panning and zooming only move and
  /// scale cards instead of rebuilding them (the card still rebuilds when
  /// the project changes, through the workspace it listens to). Each card
  /// paints into its own layer, so moving one does not repaint the rest.
  Widget _nodeView(BoardNode n, BoardNode? single, Workspace ws, Set<String> ancestors) {
    final handles = _handlesOn(n, single, ws);
    final key0 = CardDetail.of(n.w * _zoom, n.h * _zoom);
    final key = (
      n,
      n.w,
      n.h,
      n.text,
      n.color,
      n.shape,
      (n.stroke, n.fontSize, n.strokeWidth),
      key0,
      _editing == n.id,
      _focusedNested == n.id,
      handles,
      ancestors.length,
      n.type == BoardNodeType.frame || key0 == CardDetail.title ? readableSize(_zoom) : 0.0,
      n.type == BoardNodeType.frame ? _frameTint(_board!, n) : null,
      _pixelsFor(n, ws),
    );
    final cached = _nodeViews[n.id];
    if (cached != null && cached.$1 == key) return cached.$2;
    final view = RepaintBoundary(
      child: SizedBox(
        width: n.w,
        height: n.h,
        child: HoverOnly(
          // A card with block handles takes presses on them; the others
          // only hover (tag descriptions), presses being the canvas's.
          enabled: _editing != n.id && _focusedNested != n.id && !handles,
          child: BoardNodeView(
            node: n,
            detail: key.$8,
            readable: key.$13,
            frameTint: key.$14,
            depth: widget.depth,
            ancestors: ancestors,
            editing: _editing == n.id,
            onCommitText: (text) => _commitText(n, text),
            onCancelEdit: () => setState(() => _editing = null),
            nestedFocused: _focusedNested == n.id,
            onNestedViewChanged: (v) => _nestedViewChanged(n.id, v),
            onExitNested: _exitNested,
            blockHandles: handles,
            onBlockPointerDown: () => _blockPress = true,
            pixels: key.$15,
          ),
        ),
      ),
    );
    _nodeViews[n.id] = (key, view);
    return view;
  }

  final _nodeViews = <String, (Object, Widget)>{};

  /// For a card showing a picture, a PDF page, a page (which may hold
  /// pictures), a Kanban or a board: the screen pixels a board unit takes,
  /// in steps (so the card is drawn again only when that doubles or
  /// halves). 0 for the rest, which draw the same at any zoom.
  double _pixelsFor(BoardNode n, Workspace ws) {
    if (n.type != BoardNodeType.artifact) return 0;
    final kind = ws.project.artifact(n.artifact ?? '')?.kind;
    const sharp = {
      ArtifactKind.image,
      ArtifactKind.pdf,
      ArtifactKind.document,
      ArtifactKind.kanban,
      ArtifactKind.board,
    };
    if (!sharp.contains(kind)) return 0;
    return pixelStep((MediaQuery.maybeDevicePixelRatioOf(context) ?? 1) * _zoom);
  }

  /// Whether node [n] shows drag handles on its blocks: a document card,
  /// selected on its own, on an interactive top-level board.
  bool _handlesOn(BoardNode n, BoardNode? single, Workspace ws) =>
      widget.depth == 0 &&
      widget.interactive &&
      single?.id == n.id &&
      _editing == null &&
      ws.project.artifact(n.artifact ?? '')?.kind == ArtifactKind.document;

  /// The inspector for what is selected, docked under the tool palette.
  Widget? _inspector() {
    final board = _board;
    if (board == null || !widget.interactive || widget.depth > 0 || _editing != null) return null;
    final edge = _selectedEdge == null ? null : board.edges.where((e) => e.id == _selectedEdge).firstOrNull;
    final nodes = [
      for (final n in board.nodes)
        if (_selected.contains(n.id)) n,
    ];
    if (edge == null && nodes.isEmpty) return null;
    return Positioned(
      left: 12,
      top: 62,
      bottom: 48,
      child: Align(
        alignment: Alignment.topLeft,
        child: BoardInspector(
          nodes: nodes,
          edge: edge,
          board: board,
          project: _ws.project,
          open: _ws.inspectorOpen,
          onOpen: (open) => _ws.inspectorOpen = open,
          onChange: (label, change) {
            setState(() {
              change();
              // A text's box follows the size of its words.
              for (final n in nodes) {
                if (n.type == BoardNodeType.text) fitTextNode(n);
              }
            });
            _save(nodes: [for (final n in nodes) n.id], edges: [?edge?.id], label: label);
          },
          onEdgeAction: (action) async {
            if (edge == null) return;
            switch (action) {
              case EdgeAction.label:
                _editEdgeLabel(edge);
              case EdgeAction.makeDrawing:
                _ws.mutate(label: 'Turn into a drawing', (p) => p.connectorToLine(widget.boardId, edge.id));
              case EdgeAction.makeRelation:
                final type = await _pickRelationType();
                if (type == null || !mounted) return;
                _ws.mutate(label: 'Make it a relation', (p) => p.lineToRelation(widget.boardId, edge.id, type: type));
            }
          },
          onRelationType: (t) {
            final r = edge?.relation;
            if (r != null) _ws.mutate(label: 'Change relation', (p) => p.updateRelation(r, type: t));
          },
        ),
      ),
    );
  }

  /// Asks which type of relation a line between two cards should stand for.
  Future<String?> _pickRelationType() => showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Make it a relation'),
      children: [
        for (final t in suggestedRelationTypes)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, t),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: hexColor(relationTypeColor(t)), shape: BoxShape.circle),
                ),
                const SizedBox(width: 10),
                Text(t),
              ],
            ),
          ),
      ],
    ),
  );

  List<Widget> _selectionBar(ColorScheme scheme) {
    final board = _board!;
    final children = <Widget>[];
    Rect? anchor;
    if (_selectedEdge != null && _drag == _Drag.none) {
      final edge = board.edges.where((e) => e.id == _selectedEdge).firstOrNull;
      final g = _edgeGeometry().where((g) => g.id == _selectedEdge).firstOrNull;
      if (edge != null && g != null) {
        anchor = g.bounds;
        // Its look and meaning are in the inspector; here, what to do.
        children.add(
          _BarButton(icon: Icons.label_outline_rounded, tooltip: 'Label (double-click)', onPressed: () => _editEdgeLabel(edge)),
        );
      }
    } else if (_selected.isEmpty && _selectedLines.isNotEmpty && _drag == _Drag.none) {
      anchor = _linesBounds();
    } else if (_selected.isNotEmpty && _drag == _Drag.none && _editing == null) {
      final lines = _linesBounds();
      anchor = _selectionBounds();
      if (anchor != null && lines != null) anchor = anchor.expandToInclude(lines);
      final nodes = board.nodes.where((n) => _selected.contains(n.id)).toList();
      final oneFrame = nodes.length == 1 && nodes.first.type == BoardNodeType.frame;
      if (nodes.length > 1 || oneFrame) {
        children.add(
          _BarButton(
            icon: Icons.grid_view_rounded,
            tooltip: oneFrame ? 'Arrange what it holds in a grid' : 'Arrange in a grid',
            onPressed: arrangeSelection,
          ),
        );
      }
      if (oneFrame && (nodes.first.members?.isNotEmpty ?? false)) {
        children.add(
          _BarButton(
            icon: Icons.hub_outlined,
            tooltip: 'Arrange by connections',
            onPressed: () => arrangeByLinks(nodes.first.id),
          ),
        );
      }
      if (canGroup) {
        children.add(_BarButton(icon: Icons.group_work_outlined, tooltip: 'Group (Ctrl+G)', onPressed: groupSelection));
      }
      if (canUngroup) {
        children.add(
          _BarButton(icon: Icons.layers_clear_outlined, tooltip: 'Ungroup (Ctrl+Shift+G)', onPressed: ungroupSelection),
        );
      }
      if (!oneFrame) {
        children.add(_BarButton(icon: Icons.crop_free_rounded, tooltip: 'Put in a frame', onPressed: frameSelection));
      }
      if (nodes.any((n) => n.type == BoardNodeType.shape && (n.shape ?? 'rect') == 'rect')) {
        children.add(
          _BarButton(icon: Icons.select_all_rounded, tooltip: 'Turn into a frame', onPressed: rectanglesToFrames),
        );
      }
      if (nodes.any(
        (n) => const [ArtifactKind.document, ArtifactKind.kanban].contains(_ws.project.artifact(n.artifact ?? '')?.kind),
      )) {
        children.add(_BarButton(icon: Icons.height_rounded, tooltip: 'Fit to content', onPressed: fitSelection));
      }
      children.add(
        PopupMenuButton<double>(
          tooltip: 'Scale, keeping the layout',
          icon: const Icon(Icons.open_in_full_rounded, size: 18),
          style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
          onSelected: (f) => scaleNodes(_selected.toList(), f),
          itemBuilder: (_) => [
            for (final (f, label) in scaleChoices) PopupMenuItem(value: f, height: 34, child: Text(label)),
          ],
        ),
      );
      if (nodes.length == 1 && nodes.first.type == BoardNodeType.artifact) {
        final a = _ws.project.artifact(nodes.first.artifact ?? '');
        if (a != null && _usableInPlace(a)) {
          children.add(
            _BarButton(
              icon: Icons.zoom_in_map_rounded,
              tooltip: switch (a.kind) {
                ArtifactKind.web => 'Use the page here (double-click)',
                ArtifactKind.kanban => 'Work in the Kanban here (double-click)',
                _ => 'Enter board (double-click)',
              },
              onPressed: () => enterNested(nodes.first.id),
            ),
          );
        }
        if (a != null) {
          children.add(_BarButton(icon: Icons.open_in_new_rounded, tooltip: 'Open', onPressed: () => _ws.open(a.id)));
          children.add(
            _BarButton(
              icon: Icons.help_outline_rounded,
              tooltip: 'Ask a question about it',
              onPressed: () => _askAbout(nodes.first),
            ),
          );
          children.add(
            _BarButton(
              icon: Icons.add_comment_outlined,
              tooltip: 'Comment on it',
              onPressed: () => commentDialog(context, a),
            ),
          );
        }
      }
      if (nodes.length == 1 && nodes.first.type != BoardNodeType.artifact) {
        children.add(
          _BarButton(
            icon: Icons.edit_outlined,
            tooltip: 'Edit text (double-click)',
            onPressed: () => _activate(nodes.first),
          ),
        );
        children.add(
          _BarButton(
            icon: Icons.add_comment_outlined,
            tooltip: 'Comment here',
            onPressed: () => _openComment(BoardPin.node(nodes.first.id)),
          ),
        );
      }
    }
    if (anchor == null) return const [];
    children.addAll([
      _BarButton(icon: Icons.copy_rounded, tooltip: 'Copy, to paste here or on another board (Ctrl+C)', onPressed: () => copySelection()),
      _BarButton(icon: Icons.control_point_duplicate_rounded, tooltip: 'Duplicate (Ctrl+D)', onPressed: duplicateSelection),
      _BarButton(icon: Icons.delete_outline_rounded, tooltip: 'Remove from board (Del)', onPressed: deleteSelection),
    ]);

    const barHeight = 40.0;
    // Above the selection, clear of the tool palette; below it when there
    // is no room above.
    final minTop = widget.depth == 0 ? 60.0 : 4.0;
    final above = anchor.top - barHeight - 12;
    final top = (above >= minTop ? above : anchor.bottom + 12)
        .clamp(minTop, math.max(minTop, _size.height - barHeight - 4))
        .toDouble();
    return [
      Positioned(
        top: top,
        left: 0,
        right: 0,
        child: Center(
          child: Transform.translate(
            offset: Offset(
              (anchor.center.dx - _size.width / 2).clamp(-_size.width / 2 + 160, _size.width / 2 - 160),
              0,
            ),
            child: Material(
              elevation: 3,
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: children),
              ),
            ),
          ),
        ),
      ),
    ];
  }
}

/// The factors offered to scale nodes by, with their labels.
const scaleChoices = [
  (0.75, 'Smaller (×0.75)'),
  (1.25, 'Larger (×1.25)'),
  (1.5, 'Larger (×1.5)'),
  (2.0, 'Twice as large (×2)'),
];

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    iconSize: 18,
    visualDensity: VisualDensity.compact,
    onPressed: onPressed,
    icon: Icon(icon),
  );
}

class _NestedBadge extends StatelessWidget {
  const _NestedBadge({required this.onExit});
  final VoidCallback? onExit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primary,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onExit,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text('Inside board · Esc to leave', style: TextStyle(fontSize: 11, color: scheme.onPrimary)),
        ),
      ),
    );
  }
}

/// [box] after its corner [corner] (top left, top right, bottom right,
/// bottom left: 0 to 3) moved by [delta]: the opposite corner stays, and
/// the box keeps at least [minW]×[minH]. With [keepRatio], it keeps its
/// proportions, following whichever way the drag went further.
@visibleForTesting
Rect resizedBox(Rect box, int corner, Offset delta, {bool keepRatio = false, double minW = 40, double minH = 30}) {
  final left = corner == 0 || corner == 3, top = corner <= 1;
  var w = box.width + (left ? -delta.dx : delta.dx);
  var h = box.height + (top ? -delta.dy : delta.dy);
  if (keepRatio && box.width > 0 && box.height > 0) {
    final scale = math.max(w / box.width, h / box.height);
    w = box.width * scale;
    h = box.height * scale;
  }
  w = math.max(minW, w);
  h = math.max(minH, h);
  return Rect.fromLTWH(left ? box.right - w : box.left, top ? box.bottom - h : box.top, w, h);
}

/// Lays a card out beside [at] (to its right, else its left), kept inside
/// the box.
class _BesideDelegate extends SingleChildLayoutDelegate {
  _BesideDelegate(this.at);
  final Offset at;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    var left = at.dx + 28;
    if (left + child.width > size.width - 8) left = at.dx - child.width - 8;
    return Offset(
      left.clamp(8.0, math.max(8.0, size.width - child.width - 8)),
      // Clear of the hint line along the bottom.
      at.dy.clamp(8.0, math.max(8.0, size.height - child.height - 36)),
    );
  }

  @override
  bool shouldRelayout(_BesideDelegate old) => old.at != at;
}

/// Says what a board hides, and how many cards; a click edits it.
class _HidingChip extends StatelessWidget {
  const _HidingChip({required this.board, required this.onTap});
  final Board board;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = board.hidden.length;
    final project = WorkspaceScope.of(context).project;
    final rules = project.queryRules(board.hide!);
    final what = rules == null || !rules.simple
        ? board.hide!
        : rules.items.whereType<QueryRule>().map((r) => ruleLabel(project, r)).join(' · ');
    return Tooltip(
      message: 'Cards whose document matches "${board.hide}" are off this board. Click to change.',
      child: Material(
        color: scheme.surfaceContainerHigh,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.visibility_off_outlined, size: 15, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Text(
                    'Hiding $what · $n card${n == 1 ? '' : 's'}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
