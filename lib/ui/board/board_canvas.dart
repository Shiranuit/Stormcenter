import 'dart:async';
import 'dart:math' as math;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../comments_panel.dart';
import '../dialogs.dart';
import '../style.dart';
import 'board_nodes.dart';
import 'board_painters.dart';

enum BoardTool { select, note, sticky, text, rect, ellipse, diamond }

enum _Drag { none, pan, move, resize, connect, marquee }

const _minZoom = 0.08;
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
  BoardTool _tool = BoardTool.select;

  _Drag _drag = _Drag.none;
  Offset _dragStart = Offset.zero;
  final _origin = <String, Offset>{};
  Size _originSize = Size.zero;
  bool _dragMoved = false;
  String? _connectFrom;
  Offset? _connectTo;
  String? _connectTarget;
  Offset? _marqueeStart;
  Rect? _marquee;

  String? _editing;
  String? _focusedNested;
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
  Workspace get _ws => WorkspaceScope.read(context);

  set tool(BoardTool value) {
    setState(() => _tool = value);
    widget.onStateChanged?.call();
  }

  @override
  void dispose() {
    _nestedViewSave?.cancel();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- geometry

  Offset _toWorld(Offset screen) => (screen - _pan) / _zoom;

  Rect _worldRect(BoardNode n) => Rect.fromLTWH(n.x, n.y, n.w, n.h);

  Rect _screenRect(BoardNode n) =>
      Rect.fromLTWH(n.x * _zoom + _pan.dx, n.y * _zoom + _pan.dy, n.w * _zoom, n.h * _zoom);

  BoardNode? _hitNode(Offset world, {String? except}) {
    final nodes = _board?.nodes ?? const <BoardNode>[];
    for (var i = nodes.length - 1; i >= 0; i--) {
      final n = nodes[i];
      if (n.id != except && _worldRect(n).contains(world)) return n;
    }
    return null;
  }

  List<EdgeGeometry> _edgeGeometry() {
    final board = _board;
    if (board == null) return const [];
    return [
      for (final e in board.edges)
        if (board.node(e.from) case final from?)
          if (board.node(e.to) case final to?)
            EdgeGeometry(
              id: e.id,
              from: _screenRect(from),
              to: _screenRect(to),
              label: e.label ?? (e.relation == null ? null : _ws.project.relation(e.relation!)?.type),
              isRelation: e.relation != null,
              selected: e.id == _selectedEdge,
            ),
    ];
  }

  BoardEdge? _hitEdge(Offset screen) {
    for (final g in _edgeGeometry().reversed) {
      final (a, b) = g.segment;
      if (distanceToSegment(screen, a, b) < 6) {
        return _board!.edges.firstWhere((e) => e.id == g.id);
      }
    }
    return null;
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
    if (_editing != null && !ids.contains(_editing)) _editing = null;
    if (_focusedNested != null && !ids.contains(_focusedNested)) _focusedNested = null;
    if (_selectedEdge != null && !(_board?.edges.any((e) => e.id == _selectedEdge) ?? false)) {
      _selectedEdge = null;
    }
  }

  /// Writes the given nodes' and edges' in-memory edits onto the board as
  /// it is on disk, so changes made meanwhile by Claude (another process)
  /// are kept instead of being overwritten by a stale copy.
  void _save({Iterable<String> nodes = const [], Iterable<String> edges = const [], String label = 'Board change'}) {
    final local = _board;
    if (local == null) return;
    final ws = _ws;
    ws.mutate(label: label, (p) {
      final disk = p.readBoard(widget.boardId);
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
          ..shape = from.shape
          ..view = _pendingViews.remove(id) ?? to.view;
      }
      for (final id in edges) {
        final from = local.edges.where((e) => e.id == id).firstOrNull;
        final to = disk.edges.where((e) => e.id == id).firstOrNull;
        if (from != null && to != null) to.label = from.label;
      }
      p.writeBoard(widget.boardId, disk);
    });
  }

  /// Nested-board viewports waiting to be saved (kept apart from [_board],
  /// which a reload may replace before the save fires).
  final _pendingViews = <String, BoardViewport>{};

  /// Places nodes centred on [world] (or the view centre) and selects them.
  List<BoardNode> place(List<BoardNode> nodes, {Offset? world}) {
    final at = world ?? _toWorld(Offset(_size.width / 2, _size.height / 2));
    var dx = 0.0;
    for (final n in nodes) {
      n
        ..x = at.dx - n.w / 2 + dx
        ..y = at.dy - n.h / 2;
      dx += n.w + 30;
    }
    final placed = _ws.mutate(label: 'Add to board', (p) => p.placeOnBoard(widget.boardId, nodes)) ?? const [];
    setState(() {
      _selected
        ..clear()
        ..addAll(placed.map((n) => n.id));
      _selectedEdge = null;
    });
    widget.onStateChanged?.call();
    return placed;
  }

  void placeArtifact(String artifactId, {Offset? world}) {
    final a = _ws.project.artifact(artifactId);
    if (a == null) return;
    final (w, h) = switch (a.kind) {
      ArtifactKind.board => (420.0, 300.0),
      ArtifactKind.image => (320.0, 260.0),
      _ => (300.0, 220.0),
    };
    place([BoardNode(id: '', type: BoardNodeType.artifact, artifact: artifactId, w: w, h: h)], world: world);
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
      BoardTool.rect || BoardTool.ellipse || BoardTool.diamond => BoardNode(
        id: '',
        type: BoardNodeType.shape,
        shape: tool.name,
        w: tool == BoardTool.diamond ? 180 : 170,
        h: tool == BoardTool.diamond ? 130 : 100,
        text: '',
      ),
      _ => null,
    };
    if (node == null) return;
    final placed = place([node], world: world);
    if (placed.isNotEmpty) setState(() => _editing = placed.first.id);
  }

  void deleteSelection() {
    final ids = [..._selected, ?_selectedEdge];
    if (ids.isEmpty) return;
    _ws.mutate(label: 'Remove from board', (p) => p.removeFromBoard(widget.boardId, ids));
    setState(() {
      _selected.clear();
      _selectedEdge = null;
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
    _save(nodes: [live.id], label: 'Edit text');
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
    if (a.kind == ArtifactKind.board && widget.depth < 3 && !widget.ancestors.contains(a.id)) {
      setState(() {
        _focusedNested = node.id;
        _selected.clear();
      });
    } else {
      _ws.open(a.id);
    }
  }

  void enterNested(String nodeId) => setState(() {
    _focusedNested = nodeId;
    _selected.clear();
  });

  void _exitNested() {
    setState(() => _focusedNested = null);
    _focus.requestFocus();
  }

  void _nestedViewChanged(String nodeId, BoardViewport view) {
    _pendingViews[nodeId] = view;
    _board?.node(nodeId)?.view = view;
    _nestedViewSave?.cancel();
    _nestedViewSave = Timer(
      const Duration(milliseconds: 600),
      () => _saveView(nodeId),
    );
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
    if (node != null) {
      setState(() {
        _selected
          ..clear()
          ..add(node.id);
        _selectedEdge = null;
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
          item('ask', Icons.help_outline_rounded, 'Ask a question about it'),
          item('comment', Icons.add_comment_outlined, 'Comment on it…'),
          if (threads > 0) item('comments', Icons.mode_comment_outlined, 'Show its comments ($threads)'),
          const PopupMenuDivider(),
          item('tag', Icons.sell_outlined, 'Add a tag…'),
          for (final t in const [BuiltInTag.question, BuiltInTag.parked, BuiltInTag.decided, BuiltInTag.dropped])
            item(
              'toggle:$t',
              builtInTagIcon(t)!,
              a.hasTag(t) ? 'Remove #$t' : 'Tag #$t',
              color: builtInTagColors[t],
            ),
          const PopupMenuDivider(),
          item('remove', Icons.delete_outline_rounded, 'Remove from board'),
        ] else if (node != null) ...[
          item('pin', Icons.add_comment_outlined, 'Comment here'),
          item('edit', Icons.edit_outlined, 'Edit text'),
          const PopupMenuDivider(),
          item('remove', Icons.delete_outline_rounded, 'Remove from board'),
        ] else ...[
          item('pinPoint', Icons.add_comment_outlined, 'Comment here'),
          item('document', Icons.note_add_outlined, 'New document here'),
          item('sticky', Icons.sticky_note_2_outlined, 'Sticky note here'),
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
      case final String c when c.startsWith('toggle:'):
        final tag = c.substring(7);
        _ws.mutate(
          label: 'Tag',
          (p) => p.updateArtifact(a!.id, tags: a.hasTag(tag) ? ([...a.tags]..remove(tag)) : [...a.tags, tag]),
        );
      case 'remove':
        deleteSelection();
      case 'pin':
        _ws.showComments(pin: BoardPin.node(node!.id));
      case 'edit':
        _activate(node!);
      case 'pinPoint':
        _ws.showComments(pin: BoardPin.at(world.dx.roundToDouble(), world.dy.roundToDouble()));
      case 'document':
        _tool = BoardTool.note;
        await _createWithTool(world);
      case 'sticky':
        _tool = BoardTool.sticky;
        await _createWithTool(world);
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
      idea: BuiltInTag.question,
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

  /// Bubbles for the open threads pinned on this board, in screen space.
  List<Widget> _pins(Board board, ColorScheme scheme) {
    final out = <Widget>[];
    final view = Offset.zero & _size;
    for (final t in _ws.project.threadsFor(widget.boardId)) {
      final pin = t.pin;
      if (pin == null) continue;
      final Offset at;
      if (pin.node case final id?) {
        final n = board.node(id);
        if (n == null) continue;
        at = _screenRect(n).topRight + const Offset(-12, -14);
      } else {
        at = Offset(pin.x! * _zoom + _pan.dx, pin.y! * _zoom + _pan.dy) + const Offset(-2, -26);
      }
      if (!view.inflate(20).contains(at)) continue;
      final first = t.comments.isEmpty ? '' : t.comments.first.body;
      out.add(
        Positioned(
          left: at.dx,
          top: at.dy,
          child: Tooltip(
            message: first.length > 160 ? '${first.substring(0, 159)}…' : first,
            child: Material(
              color: _ws.focusedThread == t.id ? scheme.primary : scheme.tertiary,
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
                onTap: () => _ws.showComments(thread: t.id),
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
    _focus.requestFocus();
    if (_editing != null) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _editing = null);
    }
    if (_focusedNested != null) _exitNested();

    final isDouble = _lastDownTime != null &&
        e.timeStamp - _lastDownTime! < const Duration(milliseconds: 380) &&
        (local - _lastDownPos!).distance < 6;
    _lastDownTime = isDouble ? null : e.timeStamp;
    _lastDownPos = local;
    _dragMoved = false;

    _secondary = e.buttons & kSecondaryMouseButton != 0;
    if (e.buttons & (kMiddleMouseButton | kSecondaryMouseButton) != 0) {
      _drag = _Drag.pan;
      return;
    }
    if (_tool != BoardTool.select) {
      _createWithTool(world);
      return;
    }

    if (_selected.length == 1) {
      final n = board.node(_selected.first);
      if (n != null) {
        final r = _screenRect(n);
        if (OverlayPainter.resizeHandle(r).contains(local)) {
          _drag = _Drag.resize;
          _dragStart = world;
          _originSize = Size(n.w, n.h);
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
        _activate(node);
        return;
      }
      setState(() {
        _selectedEdge = null;
        if (HardwareKeyboard.instance.isShiftPressed) {
          if (!_selected.remove(node.id)) _selected.add(node.id);
        } else if (!_selected.contains(node.id)) {
          _selected
            ..clear()
            ..add(node.id);
        }
      });
      _drag = _Drag.move;
      _dragStart = world;
      _origin
        ..clear()
        ..addAll({
          for (final n in board.nodes)
            if (_selected.contains(n.id)) n.id: Offset(n.x, n.y),
        });
      widget.onStateChanged?.call();
      return;
    }

    final edge = _hitEdge(local);
    if (edge != null) {
      setState(() {
        _selected.clear();
        _selectedEdge = edge.id;
      });
      if (isDouble) _editEdgeLabel(edge);
      widget.onStateChanged?.call();
      return;
    }

    if (isDouble) {
      _tool = BoardTool.sticky;
      _createWithTool(world);
      return;
    }
    setState(() {
      _selected.clear();
      _selectedEdge = null;
    });
    widget.onStateChanged?.call();
    if (HardwareKeyboard.instance.isShiftPressed) {
      _drag = _Drag.marquee;
      _marqueeStart = local;
      _marquee = Rect.fromPoints(local, local);
    } else {
      _drag = _Drag.pan;
    }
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
        });
      case _Drag.resize:
        final n = board.node(_selected.first);
        if (n == null) return;
        final delta = world - _dragStart;
        _dragMoved = true;
        setState(() {
          n
            ..w = math.max(40, (_originSize.width + delta.dx).roundToDouble())
            ..h = math.max(30, (_originSize.height + delta.dy).roundToDouble());
        });
      case _Drag.connect:
        setState(() {
          _connectTo = e.localPosition;
          _connectTarget = _hitNode(world, except: _connectFrom)?.id;
        });
      case _Drag.marquee:
        final rect = Rect.fromPoints(_marqueeStart!, e.localPosition);
        setState(() {
          _marquee = rect;
          _selected
            ..clear()
            ..addAll([
              for (final n in board.nodes)
                if (rect.overlaps(_screenRect(n))) n.id,
            ]);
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
        if (_dragMoved) _save(nodes: _origin.keys.toList(), label: 'Move on board');
      case _Drag.resize:
        if (_dragMoved) _save(nodes: _selected.toList(), label: 'Resize');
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
      case _Drag.none:
        break;
    }
  }

  void _onHover(PointerHoverEvent e) {
    var cursor = SystemMouseCursors.basic;
    if (_tool != BoardTool.select) {
      cursor = SystemMouseCursors.precise;
    } else if (_selected.length == 1) {
      final n = _board?.node(_selected.first);
      if (n != null) {
        final r = _screenRect(n);
        if (OverlayPainter.resizeHandle(r).contains(e.localPosition)) {
          cursor = SystemMouseCursors.resizeDownRight;
        } else if ((OverlayPainter.connectHandle(r) - e.localPosition).distance < 10) {
          cursor = SystemMouseCursors.precise;
        }
      }
    }
    if (cursor != _cursor) setState(() => _cursor = cursor);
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
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
      deleteSelection();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_tool != BoardTool.select) {
        tool = BoardTool.select;
      } else if (_selected.isNotEmpty || _selectedEdge != null) {
        setState(() {
          _selected.clear();
          _selectedEdge = null;
        });
      } else {
        widget.onExit?.call();
      }
      return KeyEventResult.handled;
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
      return Center(child: Text('Whiteboard unavailable', style: TextStyle(color: scheme.onSurfaceVariant)));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        _initView(ws);
        final visible = (Offset.zero & _size).inflate(200);
        final single = _selected.length == 1 ? board.node(_selected.first) : null;

        final canvas = Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: GridPainter(pan: _pan, zoom: _zoom, color: scheme.outlineVariant),
              ),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: EdgePainter(
                  edges: _edgeGeometry(),
                  zoom: _zoom,
                  relationColor: scheme.primary,
                  drawingColor: scheme.onSurfaceVariant,
                  selectedColor: scheme.tertiary,
                  labelBackground: scheme.surface,
                  labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ),
            ),
            for (final n in board.nodes)
              if (_screenRect(n).overlaps(visible))
                Positioned.fromRect(
                  key: ValueKey(n.id),
                  rect: _screenRect(n),
                  child: FittedBox(
                    fit: BoxFit.fill,
                    child: SizedBox(
                      width: n.w,
                      height: n.h,
                      child: IgnorePointer(
                        // A card with block handles takes presses on them.
                        ignoring: _editing != n.id && _focusedNested != n.id && !_handlesOn(n, single, ws),
                        child: BoardNodeView(
                          node: n,
                          zoom: _zoom,
                          depth: widget.depth,
                          ancestors: {...widget.ancestors, widget.boardId},
                          editing: _editing == n.id,
                          onCommitText: (text) => _commitText(n, text),
                          onCancelEdit: () => setState(() => _editing = null),
                          nestedFocused: _focusedNested == n.id,
                          onNestedViewChanged: (v) => _nestedViewChanged(n.id, v),
                          onExitNested: _exitNested,
                          blockHandles: _handlesOn(n, single, ws),
                          onBlockPointerDown: () => _blockPress = true,
                        ),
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
                        if (_selected.contains(n.id)) _screenRect(n),
                    ],
                    handlesFor: single == null || !widget.interactive || _editing != null
                        ? null
                        : _screenRect(single),
                    marquee: _marquee,
                    connectFrom: _connectFrom == null || board.node(_connectFrom!) == null
                        ? null
                        : _screenRect(board.node(_connectFrom!)!).center,
                    connectTo: _connectTo,
                    connectTarget: _connectTarget == null || board.node(_connectTarget!) == null
                        ? null
                        : _screenRect(board.node(_connectTarget!)!),
                    color: scheme.primary,
                    surface: scheme.surface,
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
              cursor: _drag == _Drag.pan ? SystemMouseCursors.grabbing : _cursor,
              child: ColoredBox(color: Colors.transparent, child: canvas),
            ),
          ),
        );

        if (!widget.interactive) {
          return IgnorePointer(child: ClipRect(child: canvas));
        }

        // Blocks dragged out of document cards, and artifacts from the tree.
        return DragTarget<BlockDrag>(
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
                if (candidates.isNotEmpty)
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
                ..._selectionBar(scheme),
                if (widget.depth > 0)
                  Positioned(
                    right: 8,
                    top: 8,
                    child: _NestedBadge(onExit: widget.onExit),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Whether node [n] shows drag handles on its blocks: a document card,
  /// selected on its own, on an interactive top-level board.
  bool _handlesOn(BoardNode n, BoardNode? single, Workspace ws) =>
      widget.depth == 0 &&
      widget.interactive &&
      single?.id == n.id &&
      _editing == null &&
      ws.project.artifact(n.artifact ?? '')?.kind == ArtifactKind.document;

  List<Widget> _selectionBar(ColorScheme scheme) {
    final board = _board!;
    final children = <Widget>[];
    Rect? anchor;
    if (_selectedEdge != null && _drag == _Drag.none) {
      final edge = board.edges.where((e) => e.id == _selectedEdge).firstOrNull;
      final g = _edgeGeometry().where((g) => g.id == _selectedEdge).firstOrNull;
      if (edge != null && g != null) {
        final (a, b) = g.segment;
        anchor = Rect.fromPoints(a, b);
        final relation = edge.relation == null ? null : _ws.project.relation(edge.relation!);
        if (relation != null) {
          children.add(
            PopupMenuButton<String>(
              tooltip: 'Relation type',
              onSelected: (t) => _ws.mutate(label: 'Change relation', (p) => p.updateRelation(relation.id, type: t)),
              itemBuilder: (_) => [
                for (final t in {...suggestedRelationTypes, relation.type})
                  PopupMenuItem(value: t, height: 32, child: Text(t)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link_rounded, size: 16, color: scheme.primary),
                    const SizedBox(width: 4),
                    Text(relation.type, style: const TextStyle(fontSize: 13)),
                    const Icon(Icons.arrow_drop_down_rounded, size: 18),
                  ],
                ),
              ),
            ),
          );
        }
        children.add(_BarButton(icon: Icons.label_outline_rounded, tooltip: 'Label', onPressed: () => _editEdgeLabel(edge)));
      }
    } else if (_selected.isNotEmpty && _drag == _Drag.none && _editing == null) {
      anchor = _selectionBounds();
      final nodes = board.nodes.where((n) => _selected.contains(n.id)).toList();
      final cards = nodes.every((n) => n.type == BoardNodeType.artifact);
      final colorable = cards || nodes.every((n) => n.type == BoardNodeType.sticky || n.type == BoardNodeType.shape);
      if (cards) {
        children.add(
          _BarButton(
            icon: Icons.format_color_reset_outlined,
            tooltip: 'Colour from the first tag',
            selected: nodes.every((n) => n.color == null),
            onPressed: () {
              for (final n in nodes) {
                n.color = null;
              }
              setState(() {});
              _save(nodes: nodes.map((n) => n.id), label: 'Colour');
            },
          ),
        );
      }
      if (colorable) {
        for (final entry in stickyColors.entries) {
          children.add(
            InkWell(
              onTap: () {
                for (final n in nodes) {
                  n.color = entry.key;
                }
                setState(() {});
                _save(nodes: nodes.map((n) => n.id), label: 'Colour');
              },
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: entry.value,
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.outline, width: nodes.every((n) => n.color == entry.key) ? 2 : 0.5),
                  ),
                ),
              ),
            ),
          );
        }
      }
      if (nodes.length == 1 && nodes.first.type == BoardNodeType.shape) {
        for (final (shape, icon) in [
          ('rect', Icons.crop_square_rounded),
          ('ellipse', Icons.circle_outlined),
          ('diamond', Icons.change_history_rounded),
        ]) {
          children.add(
            _BarButton(
              icon: icon,
              tooltip: shape,
              selected: nodes.first.shape == shape,
              onPressed: () {
                nodes.first.shape = shape;
                setState(() {});
                _save(nodes: [nodes.first.id], label: 'Shape');
              },
            ),
          );
        }
      }
      if (nodes.length == 1 && nodes.first.type == BoardNodeType.artifact) {
        final a = _ws.project.artifact(nodes.first.artifact ?? '');
        if (a != null && a.kind == ArtifactKind.board && widget.depth < 3) {
          children.add(_BarButton(icon: Icons.zoom_in_map_rounded, tooltip: 'Enter board (double-click)', onPressed: () => enterNested(nodes.first.id)));
        }
        if (a != null) {
          children.add(_BarButton(icon: Icons.open_in_new_rounded, tooltip: 'Open', onPressed: () => _ws.open(a.id)));
          children.add(_BarButton(icon: Icons.help_outline_rounded, tooltip: 'Ask a question about it', onPressed: () => _askAbout(nodes.first)));
          children.add(_BarButton(icon: Icons.add_comment_outlined, tooltip: 'Comment on it', onPressed: () => commentDialog(context, a)));
        }
      }
      if (nodes.length == 1 && nodes.first.type != BoardNodeType.artifact) {
        children.add(_BarButton(icon: Icons.edit_outlined, tooltip: 'Edit text (double-click)', onPressed: () => _activate(nodes.first)));
        children.add(
          _BarButton(
            icon: Icons.add_comment_outlined,
            tooltip: 'Comment here',
            onPressed: () => _ws.showComments(pin: BoardPin.node(nodes.first.id)),
          ),
        );
      }
    }
    if (anchor == null) return const [];
    children.add(_BarButton(icon: Icons.delete_outline_rounded, tooltip: 'Remove from board (Del)', onPressed: deleteSelection));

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
            offset: Offset((anchor.center.dx - _size.width / 2).clamp(-_size.width / 2 + 160, _size.width / 2 - 160), 0),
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

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.tooltip, required this.onPressed, this.selected = false});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    iconSize: 18,
    isSelected: selected,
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
