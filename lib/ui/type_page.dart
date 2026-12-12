import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'fields.dart';
import 'filter_editor.dart' show filterPropertyIcon, showPopover;
import 'style.dart';

/// The icon names a type or status can take (see [iconNamed]).
/// What is selected in the diagram: a status (by value) or a move (by its
/// index in the type's transitions).
typedef StatusSelection = ({String? status, int? move});

/// A type as a page: its name, colour, icon and purpose, then its statuses
/// and the moves between them drawn as a state machine, edited in place.
class TypePage extends StatefulWidget {
  const TypePage({super.key, required this.typeKey});
  final String typeKey;

  @override
  State<TypePage> createState() => _TypePageState();
}

class _TypePageState extends State<TypePage> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _purpose = TextEditingController();
  final _purposeFocus = FocusNode();
  StatusSelection _selection = (status: null, move: null);

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus) _saveName();
    });
    _purposeFocus.addListener(() {
      if (!_purposeFocus.hasFocus) _savePurpose();
    });
  }

  @override
  void didUpdateWidget(TypePage old) {
    super.didUpdateWidget(old);
    if (old.typeKey != widget.typeKey) _selection = (status: null, move: null);
  }

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    _purpose.dispose();
    _purposeFocus.dispose();
    super.dispose();
  }

  Workspace get _ws => WorkspaceScope.read(context);
  TypeDef? get _t => _ws.project.schema.types[widget.typeKey];

  /// Saves the type changed by [change]: one undo step named [label].
  void _save(String label, TypeDef Function(TypeDef t) change) {
    final t = _t;
    if (t == null) return;
    _ws.mutate(label: label, (p) => p.defineType(change(t)));
  }

  void _saveName() {
    final name = _name.text.trim();
    final t = _t;
    if (t == null || name == t.name) return;
    if (name.isEmpty) {
      _name.text = t.name;
      return;
    }
    _save('Rename type', (t) => copyType(t, label: name));
  }

  void _savePurpose() {
    final text = _purpose.text.trim();
    if (text == (_t?.description ?? '')) return;
    _save('Edit type', (t) => copyType(t, description: text));
  }

  void _select(StatusSelection s) => setState(() => _selection = s);

  /// Adds a status named by the user, after the others.
  Future<void> _addStatus() async {
    final name = (await promptText(context, title: 'New status', hint: 'e.g. Playtested', action: 'Add'))?.trim();
    if (name == null || name.isEmpty || _t == null) return;
    final value = freshValue(_t!.statuses.map((s) => s.value), name);
    _save('Add status', (t) => copyType(t, statuses: [...t.statuses, FieldOption(value, label: name)]));
    _select((status: value, move: null));
  }

  /// A move from [from] (null: from any status) to [to].
  void _addMove(String? from, String to) {
    final t = _t;
    if (t == null || from == to) return;
    final explicit = t.transitions ?? _materialized(t);
    final label = 'Mark as ${(t.status(to)?.name ?? to).toLowerCase()}';
    final moves = [...explicit, Transition(from: [?from], to: to, label: label)];
    _save('Add move', (t) => copyType(t, transitions: moves));
    _select((status: null, move: moves.length - 1));
  }

  /// The moves that "any move" allows, drawn: from any status to each.
  static List<Transition> _materialized(TypeDef t) => [
    for (final s in t.statuses) Transition(to: s.value, label: 'Mark as ${s.name.toLowerCase()}'),
  ];

  Future<void> _setExplicit(bool explicit) async {
    final t = _t;
    if (t == null || explicit == (t.transitions != null)) return;
    if (!explicit && (t.transitions?.isNotEmpty ?? false)) {
      final ok = await confirm(
        context,
        title: 'Allow any move?',
        message: 'The ${t.transitions!.length} moves drawn are forgotten: any status can then move to any other.',
        action: 'Allow any move',
      );
      if (!ok) return;
    }
    _save('Edit moves', (t) => copyType(t, transitions: explicit ? _materialized(t) : null, clearTransitions: !explicit));
    _select((status: null, move: null));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final t = ws.project.schema.types[widget.typeKey];
    if (t == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('This type no longer exists.', style: TextStyle(color: scheme.onSurfaceVariant)),
            TextButton(onPressed: ws.closeType, child: const Text('Back')),
          ],
        ),
      );
    }
    if (!_nameFocus.hasFocus && _name.text != t.name) _name.text = t.name;
    if (!_purposeFocus.hasFocus && _purpose.text != (t.description ?? '')) _purpose.text = t.description ?? '';
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final builtIn = ProjectSchema.builtInTypes[t.key];
    final count = ws.project.artifacts.where((a) => a.type == t.key).length;
    // A selection the type no longer has goes.
    var selection = _selection;
    if (selection.status != null && t.status(selection.status) == null) selection = (status: null, move: null);
    if (selection.move != null && selection.move! >= (t.transitions?.length ?? 0)) selection = (status: null, move: null);

    Widget action(IconData icon, String label, VoidCallback onPressed) => TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Padding(
            padding: const EdgeInsets.only(left: 28, top: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.category_outlined, size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text('Type · $count document${count == 1 ? '' : 's'}', style: muted),
                  ],
                ),
                Row(
                  children: [
                    Builder(
                      builder: (button) => IconButton(
                        tooltip: 'Its icon: shown in the tree for its documents whose status has none',
                        onPressed: () async {
                          final name = await pickIconName(button, current: t.icon, color: hexColor(t.color));
                          if (name != null) _save('Edit type', (t) => copyType(t, icon: name));
                        },
                        icon: Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, color: hexColor(t.color), size: 26),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _name,
                        focusNode: _nameFocus,
                        onSubmitted: (_) => _nameFocus.unfocus(),
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          filled: false,
                          hintText: 'Name',
                          contentPadding: EdgeInsets.symmetric(vertical: 6),
                        ),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: _purpose,
                  focusNode: _purposeFocus,
                  maxLines: null,
                  onSubmitted: (_) => _purposeFocus.unfocus(),
                  style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    isDense: true,
                    hintText: 'What documents of this type are',
                    contentPadding: EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
                const SizedBox(height: 4),
                _Swatches(
                  selected: t.color,
                  onPick: (hex) => _save('Edit type', (t) => copyType(t, color: hex, clearColor: hex == null)),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 2,
                  children: [
                    action(Icons.note_add_outlined, 'New ${t.name.toLowerCase()}', () => t.key == ProjectSchema.question ? createFlow(context, idea: t.key) : createFlow(context, type: t.key)),
                    if (builtIn != null)
                      action(Icons.restart_alt_rounded, 'Back to the built-in ${builtIn.name.toLowerCase()}', () async {
                        final ok = await confirm(
                          context,
                          title: 'Put ${t.name} back as it comes?',
                          message: 'Its statuses and moves go back to the built-in ones. Documents keep their status.',
                          action: 'Put back',
                        );
                        if (ok) ws.mutate(label: 'Reset type', (p) => p.removeType(t.key));
                      })
                    else
                      action(Icons.delete_outline_rounded, 'Remove', () async {
                        final ok = await confirm(
                          context,
                          title: 'Remove the type "${t.name}"?',
                          message: count == 0
                              ? 'No document has it.'
                              : 'Its $count document${count == 1 ? '' : 's'} keep it, shown as an unknown type.',
                          action: 'Remove',
                          destructive: true,
                        );
                        if (!ok) return;
                        ws.closeType();
                        ws.mutate(label: 'Remove type', (p) => p.removeType(t.key));
                      }),
                  ],
                ),
                const Divider(height: 24),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    Text('STATUSES AND MOVES', style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                    if (t.statuses.length > 1)
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(visualDensity: VisualDensity.compact),
                        segments: const [
                          ButtonSegment(value: false, label: Text('Any move'), tooltip: 'Any status can move to any other'),
                          ButtonSegment(value: true, label: Text('Only the moves drawn'), tooltip: 'Only the moves drawn here are offered'),
                        ],
                        selected: {t.transitions != null},
                        onSelectionChanged: (s) => _setExplicit(s.first),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (t.statuses.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('No statuses: documents of this type stand nowhere in particular.', style: muted),
                  )
                else ...[
                  StatusMachine(
                    type: t,
                    selection: selection,
                    onSelect: _select,
                    onConnect: _addMove,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t.transitions == null
                        ? 'Any status can move to any other. Drag from one status to another to draw only the moves that make sense.'
                        : 'Drag from one status (or Any) to another to add a move. Click a status or a move to change it.',
                    style: muted,
                  ),
                ],
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: action(Icons.add_rounded, 'Add a status', _addStatus),
                ),
                const SizedBox(height: 8),
                if (selection.status case final value?)
                  _StatusEditor(key: ValueKey('status-$value'), type: t, value: value, onSave: _save, onDeleted: () => _select((status: null, move: null)))
                else if (selection.move case final index?)
                  _MoveEditor(key: ValueKey('move-$index-${t.transitions!.length}'), type: t, index: index, onSave: _save, onDeleted: () => _select((status: null, move: null))),
                const SizedBox(height: 20),
                Text('Templates', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface)),
                const SizedBox(height: 4),
                Text(
                  'What new ${t.name.toLowerCase()}s start from: sections, tags, values. The default is used when none is chosen.',
                  style: muted,
                ),
                const SizedBox(height: 6),
                for (final tpl in templatesOf(ws.project, t.key)) TemplateRow(template: tpl),
                NewTemplateButton(type: t.key),
              ],
            ),
          ),
        ),
      ),
    );
  }

}

/// Picks an icon (its name, from [typeIconNames]) in a grid under
/// [anchor], [current] marked.
Future<String?> pickIconName(BuildContext anchor, {String? current, Color? color}) => showPopover<String>(
  anchor,
  width: 340,
  (context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text('Icon', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
          ),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final n in typeIconNames)
                Tooltip(
                  message: n[0].toUpperCase() + n.substring(1),
                  waitDuration: const Duration(milliseconds: 300),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => Navigator.pop(context, n),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: n == current ? scheme.primary.withValues(alpha: 0.15) : null,
                        border: n == current ? Border.all(color: scheme.primary) : null,
                      ),
                      child: Icon(iconNamed(n), size: 19, color: color ?? scheme.onSurface),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  },
);

/// A row of colours to pick from, and none.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.selected, required this.onPick});
  final String? selected;
  final void Function(String? hex) onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget dot(Color? c, String tip) {
      final hex = c == null ? null : colorHex(c);
      final on = hex == selected?.toLowerCase();
      return Tooltip(
        message: tip,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onPick(hex),
          child: Container(
            width: 22,
            height: 22,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: on ? scheme.onSurface : scheme.outlineVariant, width: on ? 2 : 1),
            ),
            child: c == null ? Icon(Icons.block_rounded, size: 13, color: scheme.outline) : null,
          ),
        ),
      );
    }

    return Wrap(
      children: [
        dot(null, 'No colour'),
        for (final c in tagPalette) dot(c, colorHex(c)),
      ],
    );
  }
}

// ------------------------------------------------------------------ diagram

/// A type's statuses in a row, in their order, and the moves between them
/// as arcs: forward above, backward below, each with its label. Moves
/// from any status start at "Any" on the left. Dragging from one status
/// to another calls [onConnect]; a click selects.
class StatusMachine extends StatefulWidget {
  const StatusMachine({super.key, required this.type, required this.selection, required this.onSelect, required this.onConnect});
  final TypeDef type;
  final StatusSelection selection;
  final void Function(StatusSelection) onSelect;

  /// A drag from status `from` (null: Any) to status `to`.
  final void Function(String? from, String to) onConnect;

  /// Where status [value] (or "Any", for null) is drawn in a diagram
  /// [width] wide.
  @visibleForTesting
  static Rect? statusRect(TypeDef type, double width, String? value) {
    final layout = _Layout(type, width);
    final r = layout.nodes[value ?? _Layout.any];
    final scale = math.min(1.0, width / layout.width);
    return r == null ? null : Rect.fromLTRB(r.left * scale, r.top * scale, r.right * scale, r.bottom * scale);
  }

  @override
  State<StatusMachine> createState() => _StatusMachineState();
}

class _StatusMachineState extends State<StatusMachine> {
  String? _dragFrom;
  bool _dragFromAny = false;
  Offset? _dragAt;
  Offset? _downAt;

  _Layout _layout(double width) => _Layout(widget.type, width);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = _layout(constraints.maxWidth);
        final canvas = SizedBox(
          width: layout.width,
          height: layout.height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanDown: (d) => _downAt = d.localPosition,
            onPanStart: (d) {
              final at = _downAt ?? d.localPosition;
              final hit = layout.nodeAt(at);
              if (hit == null) return;
              setState(() {
                _dragFromAny = hit == _Layout.any;
                _dragFrom = _dragFromAny ? null : hit;
                _dragAt = d.localPosition;
              });
            },
            onPanUpdate: (d) {
              if (_dragFrom != null || _dragFromAny) setState(() => _dragAt = d.localPosition);
            },
            onPanEnd: (_) {
              final at = _dragAt;
              final from = _dragFrom;
              final any = _dragFromAny;
              setState(() {
                _dragFrom = null;
                _dragFromAny = false;
                _dragAt = null;
              });
              if (at == null || (from == null && !any)) return;
              final to = layout.nodeAt(at);
              if (to != null && to != _Layout.any && to != from) widget.onConnect(from, to);
            },
            onTapUp: (d) {
              final node = layout.nodeAt(d.localPosition);
              if (node != null && node != _Layout.any) return widget.onSelect((status: node, move: null));
              final move = layout.moveAt(d.localPosition);
              widget.onSelect((status: null, move: move));
            },
            child: CustomPaint(
              painter: _MachinePainter(
                layout: layout,
                selection: widget.selection,
                scheme: scheme,
                drag: _dragAt == null ? null : (layout.nodeCenter(_dragFromAny ? _Layout.any : _dragFrom!), _dragAt!),
              ),
            ),
          ),
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: scheme.outlineVariant),
          ),
          // Too wide for the page (many statuses), it shrinks to fit:
          // scrolling would take the drags that draw moves.
          child: layout.width > constraints.maxWidth
              ? SizedBox(
                  width: constraints.maxWidth,
                  height: layout.height * constraints.maxWidth / layout.width,
                  child: FittedBox(alignment: Alignment.topLeft, child: canvas),
                )
              : canvas,
        );
      },
    );
  }
}

/// One arc of the diagram: move [move] from node [from] to node [to].
typedef _Arc = ({int move, String from, String to, Offset p0, Offset c, Offset p2, Offset label});

/// Where the diagram puts its statuses and arcs.
class _Layout {
  _Layout(this.type, double available) {
    final moves = type.transitions ?? const <Transition>[];
    hasAny = moves.any((m) => m.from.isEmpty);
    final n = type.statuses.length + (hasAny ? 1 : 0);
    // Spread over the room there is, never tighter than readable.
    gap = n <= 1 ? 0 : math.max(minGap, (available - 2 * pad - n * nodeW) / (n - 1)).clamp(minGap, 160.0);
    width = math.max(available, 2 * pad + n * nodeW + (n - 1) * gap);
    var x = pad + (width - (2 * pad + n * nodeW + (n - 1) * gap)) / 2;
    final order = [if (hasAny) any, for (final s in type.statuses) s.value];
    for (final key in order) {
      nodes[key] = Rect.fromLTWH(x, 0, key == any ? anyW : nodeW, nodeH);
      x += (key == any ? anyW : nodeW) + gap;
    }
    // Arcs; repeated pairs nest outward.
    final seen = <String, int>{};
    var up = 0.0, down = 0.0;
    final raw = <({int move, String from, String to, bool above, double h})>[];
    for (final (i, m) in moves.indexed) {
      for (final f in m.from.isEmpty ? [any] : m.from) {
        if (f == m.to || !nodes.containsKey(f) || !nodes.containsKey(m.to)) continue;
        final a = nodes[f]!, b = nodes[m.to]!;
        final above = b.center.dx > a.center.dx;
        final k = seen.update('$f>${m.to}', (v) => v + 1, ifAbsent: () => 0);
        final span = (b.center.dx - a.center.dx).abs();
        final h = 34 + span * 0.18 + k * 26;
        above ? up = math.max(up, h) : down = math.max(down, h);
        raw.add((move: i, from: f, to: m.to, above: above, h: h));
      }
    }
    top = math.max(up * 0.55 + 26, 30);
    height = top + nodeH + math.max(down * 0.55 + 26, 30);
    nodes.updateAll((_, r) => r.translate(0, top));
    for (final r in raw) {
      final a = nodes[r.from]!, b = nodes[r.to]!;
      final dir = r.above ? -1.0 : 1.0;
      final y = r.above ? top : top + nodeH;
      // Ends off centre, towards the other status, so moves both ways
      // don't meet; the longer the move, the further out it leaves and
      // lands, so nested arcs don't cross.
      final toward = b.center.dx > a.center.dx ? 1.0 : -1.0;
      final span = (b.center.dx - a.center.dx).abs();
      final inset = (nodeW / 2 - 12) - math.min(span / 18, nodeW / 2 - 18);
      final out = r.from == any ? 0.0 : inset;
      final p0 = Offset(a.center.dx + toward * out, y);
      final p2 = Offset(b.center.dx - toward * inset, y);
      final c = Offset((p0.dx + p2.dx) / 2, y + dir * r.h * 1.1);
      final label = p0 * 0.25 + c * 0.5 + p2 * 0.25;
      arcs.add((move: r.move, from: r.from, to: r.to, p0: p0, c: c, p2: p2, label: label));
    }
  }

  static const any = '\u0000any';
  static const nodeW = 124.0, nodeH = 40.0, anyW = 52.0, pad = 20.0, minGap = 48.0;

  final TypeDef type;
  late final bool hasAny;
  late final double gap, width;
  late final double top, height;
  final nodes = <String, Rect>{};
  final arcs = <_Arc>[];

  Offset nodeCenter(String key) => nodes[key]!.center;

  String? nodeAt(Offset p) {
    for (final e in nodes.entries) {
      if (e.value.inflate(4).contains(p)) return e.key;
    }
    return null;
  }

  /// The move whose arc or label is at [p].
  int? moveAt(Offset p) {
    int? best;
    var bestD = 9.0;
    for (final a in arcs) {
      if ((a.label - p).distance < 16) return a.move;
      for (var i = 0; i <= 30; i++) {
        final t = i / 30;
        final q = a.p0 * ((1 - t) * (1 - t)) + a.c * (2 * t * (1 - t)) + a.p2 * (t * t);
        final d = (q - p).distance;
        if (d < bestD) {
          bestD = d;
          best = a.move;
        }
      }
    }
    return best;
  }
}

class _MachinePainter extends CustomPainter {
  _MachinePainter({required this.layout, required this.selection, required this.scheme, this.drag});
  final _Layout layout;
  final StatusSelection selection;
  final ColorScheme scheme;
  final (Offset, Offset)? drag;

  @override
  void paint(Canvas canvas, Size size) {
    final type = layout.type;
    final moves = type.transitions ?? const <Transition>[];
    // Arcs under the nodes.
    for (final a in layout.arcs) {
      final on = selection.move == a.move;
      final color = on ? scheme.primary : scheme.onSurfaceVariant.withValues(alpha: 0.75);
      final paint = Paint()
        ..color = color
        ..strokeWidth = on ? 2.4 : 1.4
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(a.p0.dx, a.p0.dy)
        ..quadraticBezierTo(a.c.dx, a.c.dy, a.p2.dx, a.p2.dy);
      canvas.drawPath(path, paint);
      // Arrowhead along the curve's last tangent.
      final dir = (a.p2 - a.c) / (a.p2 - a.c).distance;
      final normal = Offset(-dir.dy, dir.dx);
      final tip = a.p2;
      final head = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo((tip - dir * 9 + normal * 4.5).dx, (tip - dir * 9 + normal * 4.5).dy)
        ..lineTo((tip - dir * 9 - normal * 4.5).dx, (tip - dir * 9 - normal * 4.5).dy)
        ..close();
      canvas.drawPath(head, Paint()..color = color);
      final m = moves[a.move];
      _label(canvas, a.label, m.requires == null ? m.label : '${m.label} ⚑', on);
    }
    // Statuses.
    for (final e in layout.nodes.entries) {
      final r = RRect.fromRectAndRadius(e.value, const Radius.circular(10));
      if (e.key == _Layout.any) {
        canvas.drawRRect(
          r,
          Paint()
            ..color = scheme.outline
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
        _text(canvas, e.value, 'Any', scheme.onSurfaceVariant, italic: true);
        continue;
      }
      final s = type.status(e.key)!;
      final c = hexColor(s.color) ?? scheme.outline;
      final on = selection.status == e.key;
      canvas.drawRRect(r, Paint()..color = Color.alphaBlend(c.withValues(alpha: 0.18), scheme.surface));
      canvas.drawRRect(
        r,
        Paint()
          ..color = on ? scheme.primary : c
          ..style = PaintingStyle.stroke
          ..strokeWidth = on ? 2.6 : 1.4,
      );
      _text(canvas, e.value, s.name, scheme.onSurface, strike: s.strike);
      if (type.start == e.key) {
        // The status new documents start in: a dot on its left edge.
        canvas.drawCircle(Offset(e.value.left, e.value.center.dy), 4.5, Paint()..color = scheme.primary);
      }
    }
    if (drag case (final from, final to)) {
      canvas.drawLine(
        from,
        to,
        Paint()
          ..color = scheme.primary
          ..strokeWidth = 2,
      );
      canvas.drawCircle(to, 4, Paint()..color = scheme.primary);
    }
  }

  void _text(Canvas canvas, Rect r, String text, Color color, {bool strike = false, bool italic = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: color,
          fontStyle: italic ? FontStyle.italic : null,
          decoration: strike ? TextDecoration.lineThrough : null,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: r.width - 14);
    tp.paint(canvas, r.center - Offset(tp.width / 2, tp.height / 2));
  }

  void _label(Canvas canvas, Offset at, String text, bool on) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: 11.5, color: on ? scheme.primary : scheme.onSurfaceVariant)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 150);
    final box = Rect.fromCenter(center: at, width: tp.width + 10, height: tp.height + 4);
    canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(5)), Paint()..color = scheme.surfaceContainerLow);
    tp.paint(canvas, box.topLeft + const Offset(5, 2));
  }

  @override
  bool shouldRepaint(_MachinePainter old) => true;
}

// ------------------------------------------------------------------ editors

typedef _Saver = void Function(String label, TypeDef Function(TypeDef t) change);

/// The selected status: its name, colour, meaning, whether it is struck
/// through, where new documents start, its place in the order.
class _StatusEditor extends StatefulWidget {
  const _StatusEditor({
    super.key,
    required this.type,
    required this.value,
    required this.onSave,
    required this.onDeleted,
    this.fieldKey,
  });
  final TypeDef type;
  final String value;

  /// Set when [type] stands for this choice field: a value is edited, not
  /// a status (no start, no strike-through).
  final String? fieldKey;
  final _Saver onSave;
  final VoidCallback onDeleted;

  @override
  State<_StatusEditor> createState() => _StatusEditorState();
}

class _StatusEditorState extends State<_StatusEditor> {
  late final _name = TextEditingController(text: widget.type.status(widget.value)?.name);
  late final _meaning = TextEditingController(text: widget.type.status(widget.value)?.description);

  @override
  void dispose() {
    _name.dispose();
    _meaning.dispose();
    super.dispose();
  }

  void _edit(String label, FieldOption Function(FieldOption s) change) => widget.onSave(
    label,
    (t) => copyType(t, statuses: [for (final s in t.statuses) s.value == widget.value ? change(s) : s]),
  );

  void _move(int by) => widget.onSave('Reorder statuses', (t) {
    final list = [...t.statuses];
    final i = list.indexWhere((s) => s.value == widget.value);
    final j = (i + by).clamp(0, list.length - 1);
    list.insert(j, list.removeAt(i));
    return copyType(t, statuses: list);
  });

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = widget.type;
    final s = t.status(widget.value)!;
    final scheme = Theme.of(context).colorScheme;
    final index = t.statuses.indexOf(s);
    final field = widget.fieldKey;
    final noun = field == null ? 'status' : 'value';
    final inIt = field == null
        ? ws.project.artifacts.where((a) => a.type == t.key && a.status == s.value).length
        : ws.project.artifacts.where((a) => switch (a.fields[field]) {
            final List<Object?> l => l.contains(s.value),
            final v => v == s.value,
          }).length;
    return _Panel(
      title: '${field == null ? 'Status' : 'Value'}: ${s.name}',
      children: [
        PropertyRow(
          label: 'Name',
          child: SizedBox(
            width: 320,
            child: TextField(
              controller: _name,
              decoration: const InputDecoration(isDense: true),
              onSubmitted: (v) => v.trim().isEmpty ? null : _edit('Rename $noun', (s) => copyOption(s, label: v.trim())),
              onTapOutside: (_) {
                final v = _name.text.trim();
                if (v.isNotEmpty && v != s.name) _edit('Rename $noun', (s) => copyOption(s, label: v));
              },
            ),
          ),
        ),
        PropertyRow(
          label: 'Means',
          child: SizedBox(
            width: 480,
            child: TextField(
              controller: _meaning,
              maxLines: null,
              decoration: InputDecoration(
                isDense: true,
                hintText: field == null ? 'What a document in it is at' : 'What a document with it is',
              ),
              onTapOutside: (_) {
                final v = _meaning.text.trim();
                if (v != (s.description ?? '')) _edit('Edit $noun', (s) => copyOption(s, description: v));
              },
            ),
          ),
        ),
        PropertyRow(
          label: 'Colour',
          child: _Swatches(selected: s.color, onPick: (hex) => _edit('Edit $noun', (s) => copyOption(s, color: hex, clearColor: hex == null))),
        ),
        if (field == null) ...[
        PropertyRow(
          label: 'Looks done',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(value: s.strike, onChanged: (v) => _edit('Edit status', (s) => copyOption(s, strike: v ?? false))),
              Text('Titles struck through, like a dropped idea', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        PropertyRow(
          label: 'Start',
          child: t.start == s.value
              ? Text('New documents start here', style: TextStyle(fontSize: 13, color: scheme.primary))
              : TextButton(
                  onPressed: () => widget.onSave('Edit type', (t) => copyType(t, initial: s.value)),
                  child: const Text('Make new documents start here'),
                ),
        ),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: index == 0 ? null : () => _move(-1),
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('Earlier'),
            ),
            TextButton.icon(
              onPressed: index == t.statuses.length - 1 ? null : () => _move(1),
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: const Text('Later'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              icon: const Icon(Icons.delete_outline_rounded, size: 16),
              label: Text('Remove $noun'),
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: 'Remove the $noun "${s.name}"?',
                  message: [
                    if (inIt > 0)
                      field == null
                          ? '$inIt document${inIt == 1 ? ' is' : 's are'} in it and keep it, shown as unknown.'
                          : '$inIt document${inIt == 1 ? ' has' : 's have'} it and keep it, unknown to the field.',
                    'Moves to it go; moves from it leave from the other ${noun == 'status' ? 'statuses' : 'values'} only.',
                  ].join(' '),
                  action: 'Remove',
                  destructive: true,
                );
                if (!ok) return;
                widget.onDeleted();
                widget.onSave('Remove $noun', (t) => withoutStatus(t, s.value));
              },
            ),
          ],
        ),
      ],
    );
  }
}

/// The selected move: its label, the statuses it leaves, where it goes,
/// whether it needs an answer first.
class _MoveEditor extends StatefulWidget {
  const _MoveEditor({
    super.key,
    required this.type,
    required this.index,
    required this.onSave,
    required this.onDeleted,
    this.noun = 'status',
  });
  final TypeDef type;
  final int index;
  final _Saver onSave;
  final VoidCallback onDeleted;

  /// What the states are called: a type's statuses, a field's values.
  final String noun;

  @override
  State<_MoveEditor> createState() => _MoveEditorState();
}

class _MoveEditorState extends State<_MoveEditor> {
  late final _label = TextEditingController(text: widget.type.transitions![widget.index].label);

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _edit(String label, Transition Function(Transition m) change) => widget.onSave(
    label,
    (t) => copyType(t, transitions: [for (final (i, m) in t.transitions!.indexed) i == widget.index ? change(m) : m]),
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.type;
    final m = t.transitions![widget.index];
    final scheme = Theme.of(context).colorScheme;
    final others = [for (final s in t.statuses) if (s.value != m.to) s];
    return _Panel(
      title: 'Move: ${m.label}',
      children: [
        PropertyRow(
          label: 'Its button',
          tooltip: 'What the move is called in a ${widget.noun} menu',
          child: SizedBox(
            width: 320,
            child: TextField(
              controller: _label,
              decoration: const InputDecoration(isDense: true),
              onSubmitted: (v) => v.trim().isEmpty ? null : _edit('Rename move', (m) => copyMove(m, label: v.trim())),
              onTapOutside: (_) {
                final v = _label.text.trim();
                if (v.isNotEmpty && v != m.label) _edit('Rename move', (m) => copyMove(m, label: v));
              },
            ),
          ),
        ),
        PropertyRow(
          label: 'From',
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilterChip(
                label: Text('Any other ${widget.noun}'),
                visualDensity: VisualDensity.compact,
                selected: m.from.isEmpty,
                onSelected: (_) => _edit('Edit move', (m) => copyMove(m, from: const [])),
              ),
              for (final s in others)
                FilterChip(
                  label: Text(s.name),
                  visualDensity: VisualDensity.compact,
                  selected: m.from.contains(s.value),
                  onSelected: (on) => _edit(
                    'Edit move',
                    (m) => copyMove(m, from: on ? [...m.from, s.value] : [for (final f in m.from) if (f != s.value) f]),
                  ),
                ),
            ],
          ),
        ),
        PropertyRow(
          label: 'To',
          child: DropdownButton<String>(
            value: m.to,
            isDense: true,
            items: [for (final s in t.statuses) DropdownMenuItem(value: s.value, child: Text(s.name))],
            onChanged: (v) => v == null
                ? null
                : _edit('Edit move', (m) => copyMove(m, to: v, from: [for (final f in m.from) if (f != v) f])),
          ),
        ),
        PropertyRow(
          label: 'Needs',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: m.requires == 'answer',
                onChanged: (v) => _edit('Edit move', (m) => copyMove(m, requires: v == true ? 'answer' : null, clearRequires: v != true)),
              ),
              Text('An answer first (an ## Answer section with text) ⚑', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: const Text('Remove move'),
            onPressed: () {
              widget.onDeleted();
              widget.onSave('Remove move', (t) => copyType(t, transitions: [...t.transitions!]..removeAt(widget.index)));
            },
          ),
        ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );
  }
}

// ----------------------------------------------------------- field moves

/// Opens field [key]'s page, where its values and moves are drawn; any
/// dialog open over the workspace closes.
Future<void> editFieldMoves(BuildContext context, String key) async {
  final ws = WorkspaceScope.read(context);
  Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  ws.openField(key);
}

/// [f] with moves [moves] (null: any).
FieldDef fieldWithMoves(FieldDef f, List<Transition>? moves) =>
    f.copyWith(transitions: moves, clearTransitions: moves == null);

/// A field's page, in the middle as a type's is: its name and meaning,
/// who has it, its values and the moves between them (a choice field),
/// and its rules. Every change is saved at once, one undo step each.
class FieldPage extends StatefulWidget {
  const FieldPage({super.key, required this.fieldKey});
  final String fieldKey;

  @override
  State<FieldPage> createState() => _FieldPageState();
}

class _FieldPageState extends State<FieldPage> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _meaning = TextEditingController();
  final _meaningFocus = FocusNode();
  final _min = TextEditingController();
  final _minFocus = FocusNode();
  final _max = TextEditingController();
  final _maxFocus = FocusNode();
  StatusSelection _selection = (status: null, move: null);

  Workspace get _ws => WorkspaceScope.read(context);
  FieldDef? get _f => _ws.project.schema.fields[widget.fieldKey];

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      final f = _f;
      final v = _name.text.trim();
      if (!_nameFocus.hasFocus && f != null && v.isNotEmpty && v != f.name) _define('Rename field', f.copyWith(label: v));
    });
    _meaningFocus.addListener(() {
      final f = _f;
      final v = _meaning.text.trim();
      if (!_meaningFocus.hasFocus && f != null && v != (f.description ?? '')) {
        // An empty meaning removes it.
        _define('Edit field', FieldDef.fromJson(f.key, {...f.toJson(), 'description': v.isEmpty ? null : v}));
      }
    });
    _minFocus.addListener(() => _minFocus.hasFocus ? null : _saveRange());
    _maxFocus.addListener(() => _maxFocus.hasFocus ? null : _saveRange());
  }

  @override
  void dispose() {
    for (final c in [_name, _meaning, _min, _max]) {
      c.dispose();
    }
    for (final n in [_nameFocus, _meaningFocus, _minFocus, _maxFocus]) {
      n.dispose();
    }
    super.dispose();
  }

  void _define(String label, FieldDef f) => _ws.mutate(label: label, (p) => p.defineField(f));

  static String _number(num? n) => n == null ? '' : (n == n.roundToDouble() ? '${n.round()}' : '$n');

  void _saveRange() {
    final f = _f;
    if (f == null) return;
    num? read(TextEditingController c, num? was) {
      final text = c.text.trim();
      if (text.isEmpty) return null;
      final n = num.tryParse(text);
      if (n == null) c.text = _number(was);
      return n ?? was;
    }

    final min = read(_min, f.min);
    final max = read(_max, f.max);
    if (min == f.min && max == f.max) return;
    _define('Field range', f.copyWith(min: min, clearMin: min == null, max: max, clearMax: max == null));
  }

  /// The types that have it: every type when it is for every document.
  List<TypeDef> _holders(FieldDef f) => [
    for (final t in _ws.project.schema.types.values)
      if (f.appliesTo(t.key)) t,
  ];

  /// [f] for [types] (empty: every document), needed only in statuses
  /// those types still have.
  FieldDef _forTypes(FieldDef f, List<String> types) {
    final statuses = {
      for (final t in _ws.project.schema.types.values)
        if (types.isEmpty || types.contains(t.key)) ...t.statuses.map((x) => x.value),
    };
    return f.copyWith(types: types, requiredIn: [for (final v in f.requiredIn) if (statuses.contains(v)) v]);
  }

  Future<void> _addValue(FieldDef f) async {
    final name = (await promptText(context, title: 'New value', hint: 'e.g. In progress', action: 'Add'))?.trim();
    if (name == null || name.isEmpty || !mounted) return;
    final value = freshValue(f.options.map((o) => o.value), name);
    final color = colorHex(tagPalette[(f.options.length * 5) % tagPalette.length]);
    _define('Add value', f.copyWith(options: [...f.options, FieldOption(value, label: name, color: color)]));
    setState(() => _selection = (status: value, move: null));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final f = ws.project.schema.fields[widget.fieldKey];
    if (f == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('This field no longer exists.', style: TextStyle(color: scheme.onSurfaceVariant)),
            TextButton(onPressed: ws.closeField, child: const Text('Back')),
          ],
        ),
      );
    }
    if (!_nameFocus.hasFocus && _name.text != f.name) _name.text = f.name;
    if (!_meaningFocus.hasFocus && _meaning.text != (f.description ?? '')) _meaning.text = f.description ?? '';
    if (!_minFocus.hasFocus && _min.text != _number(f.min)) _min.text = _number(f.min);
    if (!_maxFocus.hasFocus && _max.text != _number(f.max)) _max.text = _number(f.max);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final count = ws.project.artifacts.where((a) => a.fields[f.key] != null).length;
    final choice = f.isChoice;
    final types = ws.project.schema.types.values.toList();
    final holders = _holders(f);

    // The values stand for statuses, so the type page's drawing serves.
    final proxy = TypeDef(key: f.key, label: f.label, statuses: f.options, transitions: f.transitions);
    void save(String label, TypeDef Function(TypeDef t) change) {
      final t = change(proxy);
      _define(label, f.copyWith(options: t.statuses, transitions: t.transitions, clearTransitions: t.transitions == null));
    }

    List<Transition> any() => [for (final o in f.options) Transition(to: o.value, label: 'Set to ${o.name.toLowerCase()}')];
    var selection = _selection;
    if (selection.status != null && f.option(selection.status!) == null) selection = (status: null, move: null);
    if (selection.move != null && selection.move! >= (f.transitions?.length ?? 0)) selection = (status: null, move: null);

    Widget section(String title, String help, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 6,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 4),
          Text(help, style: muted),
        ],
      ),
    );

    Widget toggle(String label, String help, bool value, ValueChanged<bool> onChanged) => PropertyRow(
      label: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(value: value, onChanged: onChanged),
          const SizedBox(width: 8),
          Flexible(child: Text(help, style: muted)),
        ],
      ),
    );

    Widget numberBox(TextEditingController c, FocusNode focus, String hint) => SizedBox(
      width: 130,
      child: TextField(
        controller: c,
        focusNode: focus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
        onSubmitted: (_) => focus.unfocus(),
        decoration: InputDecoration(isDense: true, hintText: hint),
      ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Padding(
            padding: const EdgeInsets.only(left: 28, top: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(filterPropertyIcon(ws.project, f.key), size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(
                      'Field · ${fieldKindLabel(f.kind).toLowerCase()} · $count document${count == 1 ? '' : 's'} with a value',
                      style: muted,
                    ),
                  ],
                ),
                TextField(
                  controller: _name,
                  focusNode: _nameFocus,
                  onSubmitted: (_) => _nameFocus.unfocus(),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    hintText: 'Name',
                    contentPadding: EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
                TextField(
                  controller: _meaning,
                  focusNode: _meaningFocus,
                  maxLines: null,
                  onSubmitted: (_) => _meaningFocus.unfocus(),
                  style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    isDense: true,
                    hintText: 'What it records',
                    contentPadding: EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    label: const Text('Remove'),
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        title: 'Remove the field "${f.name}"?',
                        message: count == 0
                            ? 'No document has a value in it.'
                            : 'Its $count document${count == 1 ? '' : 's'} keep their value, no longer shown.',
                        action: 'Remove',
                        destructive: true,
                      );
                      if (!ok) return;
                      ws.closeField();
                      ws.mutate(label: 'Remove field', (p) => p.removeField(f.key));
                    },
                  ),
                ),
                const Divider(height: 24),

                // Who has it.
                section('WHO HAS IT', 'Documents of these types show it among their properties.'),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FilterChip(
                      label: const Text('Every document'),
                      selected: f.types.isEmpty,
                      onSelected: (_) => _define('Field types', _forTypes(f, const [])),
                    ),
                    for (final t in types)
                      FilterChip(
                        avatar: Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, size: 16, color: hexColor(t.color)),
                        // Its icon stays; the fill says it is chosen.
                        showCheckmark: false,
                        label: Text(t.name),
                        selected: f.types.contains(t.key),
                        onSelected: (on) => _define(
                          'Field types',
                          _forTypes(f, on ? [...f.types, t.key] : [for (final x in f.types) if (x != t.key) x]),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                toggle('On cards', 'Shown on whiteboard and Kanban cards', f.onCards, (v) => _define('Edit field', f.copyWith(onCards: v))),
                if (choice)
                  toggle('Other values', 'A value outside the list is accepted too', f.open, (v) => _define('Edit field', f.copyWith(open: v))),
                const Divider(height: 28),

                // Its values, and the moves between them.
                if (choice) ...[
                  section(
                    f.kind == FieldKind.choice ? 'VALUES AND MOVES' : 'VALUES',
                    f.kind == FieldKind.choice
                        ? 'What it can be set to. Click a value to rename, describe, colour or reorder it. '
                              'For a value that advances in steps (a stage), draw which value can become which: '
                              'a document then goes through the values between in one go. A first value, or none, is always allowed.'
                        : 'What it can hold, several at once. Click a value to rename, describe, colour or reorder it.',
                    trailing: f.kind == FieldKind.choice && f.options.length > 1
                        ? SegmentedButton<bool>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(visualDensity: VisualDensity.compact),
                            segments: const [
                              ButtonSegment(value: false, label: Text('Any move'), tooltip: 'Any value can become any other'),
                              ButtonSegment(value: true, label: Text('Only the moves drawn'), tooltip: 'Only the moves drawn here'),
                            ],
                            selected: {f.transitions != null},
                            onSelectionChanged: (s) {
                              setState(() => _selection = (status: null, move: null));
                              _define('Edit moves', fieldWithMoves(f, s.first ? any() : null));
                            },
                          )
                        : null,
                  ),
                  if (f.options.isNotEmpty)
                    StatusMachine(
                      type: f.kind == FieldKind.choice ? proxy : copyType(proxy, transitions: const <Transition>[]),
                      selection: selection,
                      onSelect: (s) => setState(() => _selection = s),
                      onConnect: (from, to) {
                        if (from == to || f.kind != FieldKind.choice) return;
                        final moves = [
                          ...(f.transitions ?? any()),
                          Transition(from: [?from], to: to, label: 'Set to ${(f.option(to)?.name ?? to).toLowerCase()}'),
                        ];
                        save('Add move', (t) => copyType(t, transitions: moves));
                        setState(() => _selection = (status: null, move: moves.length - 1));
                      },
                    ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
                      onPressed: () => _addValue(f),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('Add a value'),
                    ),
                  ),
                  if (selection.status case final value?)
                    _StatusEditor(
                      key: ValueKey('value-$value'),
                      type: proxy,
                      value: value,
                      fieldKey: f.key,
                      onSave: save,
                      onDeleted: () => setState(() => _selection = (status: null, move: null)),
                    )
                  else if (selection.move case final index?)
                    _MoveEditor(
                      key: ValueKey('field-move-$index-${f.transitions!.length}'),
                      type: proxy,
                      index: index,
                      noun: 'value',
                      onSave: save,
                      onDeleted: () => setState(() => _selection = (status: null, move: null)),
                    ),
                  const Divider(height: 28),
                ],

                // Its rules.
                section(
                  'RULES',
                  'Checked whenever a value is set, by you or by Claude: a change that breaks one is refused, with the reason.',
                ),
                if (f.kind == FieldKind.number) ...[
                  PropertyRow(
                    label: 'Range',
                    child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('from', style: muted),
                        numberBox(_min, _minFocus, 'no lowest'),
                        Text('to', style: muted),
                        numberBox(_max, _maxFocus, 'no highest'),
                      ],
                    ),
                  ),
                  toggle('Whole numbers', 'No fractions, like 2.5', f.whole, (v) => _define('Edit field', f.copyWith(whole: v))),
                ],
                if (holders.any((t) => t.statuses.isNotEmpty)) ...[
                  const SizedBox(height: 6),
                  Text('Needed when a document is…', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text("A document can't reach these statuses, or stay in them, with this field empty.", style: muted),
                  const SizedBox(height: 8),
                  for (final t in holders)
                    if (t.statuses.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 130,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 7),
                                child: Row(
                                  children: [
                                    Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, size: 15, color: hexColor(t.color) ?? scheme.onSurfaceVariant),
                                    const SizedBox(width: 6),
                                    Flexible(child: Text(t.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                                  ],
                                ),
                              ),
                            ),
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final st in t.statuses)
                                    FilterChip(
                                      label: Text(st.name),
                                      selected: f.requiredIn.contains(st.value),
                                      onSelected: (on) => _define(
                                        'Field rule',
                                        f.copyWith(
                                          requiredIn: on ? [...f.requiredIn, st.value] : [for (final v in f.requiredIn) if (v != st.value) v],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                ] else if (f.kind != FieldKind.number)
                  Text('None for this kind of field yet.', style: muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ copies

const _keep = Object();

/// [t] with what is given changed.
TypeDef copyType(
  TypeDef t, {
  String? label,
  String? description,
  String? icon,
  String? color,
  bool clearColor = false,
  List<FieldOption>? statuses,
  String? initial,
  Object? transitions = _keep,
  bool clearTransitions = false,
}) => TypeDef(
  key: t.key,
  label: label ?? t.label,
  description: description == null ? t.description : (description.isEmpty ? null : description),
  icon: icon ?? t.icon,
  color: clearColor ? null : color ?? t.color,
  statuses: statuses ?? t.statuses,
  initial: initial ?? (statuses == null || statuses.any((s) => s.value == t.initial) ? t.initial : null),
  transitions: clearTransitions ? null : (transitions == _keep ? t.transitions : transitions as List<Transition>?),
);

FieldOption copyOption(FieldOption s, {String? label, String? description, String? color, bool clearColor = false, bool? strike}) =>
    FieldOption(
      s.value,
      label: label ?? s.label,
      color: clearColor ? null : color ?? s.color,
      description: description == null ? s.description : (description.isEmpty ? null : description),
      icon: s.icon,
      strike: strike ?? s.strike,
    );

Transition copyMove(Transition m, {List<String>? from, String? to, String? label, String? requires, bool clearRequires = false}) =>
    Transition(
      from: from ?? m.from,
      to: to ?? m.to,
      label: label ?? m.label,
      requires: clearRequires ? null : requires ?? m.requires,
    );

/// [t] without status [value]: moves to it go, and it leaves the moves
/// from it (a move left leaving nothing goes too).
TypeDef withoutStatus(TypeDef t, String value) => copyType(
  t,
  statuses: [for (final s in t.statuses) if (s.value != value) s],
  transitions: t.transitions == null
      ? null
      : [
          for (final m in t.transitions!)
            if (m.to != value && !(m.from.length == 1 && m.from.single == value))
              copyMove(m, from: [for (final f in m.from) if (f != value) f]),
        ],
);

/// A status value for [name] not among [taken].
String freshValue(Iterable<String> taken, String name) {
  var base = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (base.isEmpty || !RegExp('^[a-z]').hasMatch(base)) base = 's-$base';
  final used = taken.toSet();
  var v = base;
  for (var i = 2; used.contains(v); i++) {
    v = '$base-$i';
  }
  return v;
}
